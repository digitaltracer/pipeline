import Foundation
import SwiftData

public struct WatchedBoard: Hashable, Sendable {
    public let reference: JobBoardReference
    public let companyID: UUID?
    /// The watched company's name, used to match the same job from other sources.
    public let companyName: String?

    public init(reference: JobBoardReference, companyID: UUID? = nil, companyName: String? = nil) {
        self.reference = reference
        self.companyID = companyID
        self.companyName = companyName
    }
}

public struct DiscoveryRunSummary: Equatable, Sendable {
    public var newCount = 0
    public var updatedCount = 0
    public var closedCount = 0
    public var succeededBoardCount = 0
    /// Board key → error message for boards whose fetch failed this run.
    public var boardErrors: [String: String] = [:]
    public var incompleteBoardKeys: Set<String> = []
    /// Boards that returned not-found on enough consecutive runs to treat as gone; they stay watched.
    public var invalidBoardKeys: Set<String> = []
    /// Search sources fetched successfully this run; the caller records these as their last fetch.
    public var fetchedSearchSourceIDs: Set<String> = []
    /// Search sources skipped because their minimum interval hadn't passed.
    public var throttledSearchSourceIDs: Set<String> = []
    /// Source id → "<source name>: <error>" for search sources that failed this run.
    public var searchSourceErrors: [String: String] = [:]
    /// Source id → entries it passed over, such as deleted or unparseable comments.
    public var searchSourceSkippedCounts: [String: Int] = [:]
    /// Source id → "<source name>: <hint>" for sources skipped until the user sets them up, such as a missing key.
    public var searchSourceNotices: [String: String] = [:]
    public var saveErrorMessage: String?

    public init() {}
}

public enum DiscoveryService {
    public static let maxConcurrentFetches = 4
    public static let missesBeforeClosing = 2
    public static let notFoundRunsBeforeInvalid = 3
    /// Search postings close after this long unseen; alert postings this long after first seen.
    public static let nonBoardLifetime: TimeInterval = 21 * 86_400

    struct EvaluatedPosting: Sendable {
        let payload: DiscoveredPostingPayload
        let entersInbox: Bool
        let eligibility: DiscoveryEligibility
        let score: Int
    }

    struct BoardFetchOutcome: Sendable {
        let index: Int
        let board: WatchedBoard
        let postings: [EvaluatedPosting]
        let isComplete: Bool
        let failureMessage: String?
        let isNotFound: Bool
    }

    /// Fetches and scores off the main actor, then applies every store change on the main actor that owns `discoveryContext`.
    @MainActor
    public static func run(
        boards: [WatchedBoard],
        profile: DiscoverySearchProfile,
        preferences: JobMatchPreferences,
        savedSourceKeys: Set<String>,
        discoveryContext: ModelContext,
        now: Date,
        clients: JobBoardClients,
        searchSources: [any DiscoverySearchSource] = [],
        searchLastFetchedAt: [String: Date] = [:],
        searchTransport: @escaping JobBoardTransport = JobBoardHTTPClient.urlSessionTransport(
            maxResponseBytes: DiscoverySearchSources.transportMaxResponseBytes
        ),
        alertPostings: [DiscoveredPostingPayload] = []
    ) async -> DiscoveryRunSummary {
        var seenBoardKeys = Set<String>()
        let uniqueBoards = boards.filter { seenBoardKeys.insert($0.reference.key).inserted }

        var jobsBySourceKey: [String: DiscoveredJob] = [:]
        var existingJobsByBoardKey: [String: [DiscoveredJob]] = [:]
        for job in (try? discoveryContext.fetch(FetchDescriptor<DiscoveredJob>())) ?? [] where jobsBySourceKey[job.sourceKey] == nil {
            jobsBySourceKey[job.sourceKey] = job
            existingJobsByBoardKey[job.boardKey, default: []].append(job)
        }
        // Lets clients with per-posting detail calls skip postings that haven't changed.
        var knownPostingsByBoardKey: [String: [String: DiscoveredPostingPayload]] = [:]
        for boardKey in seenBoardKeys {
            for job in existingJobsByBoardKey[boardKey] ?? [] where job.origin == .board {
                if let payload = job.payload {
                    knownPostingsByBoardKey[boardKey, default: [:]][job.postingID] = payload
                }
            }
        }

        let outcomes = await fetchAll(
            boards: uniqueBoards,
            knownPostingsByBoardKey: knownPostingsByBoardKey,
            profile: profile,
            preferences: preferences,
            now: now,
            clients: clients
        )

        var summary = DiscoveryRunSummary()
        let searchOutcomes = await fetchSearchSources(
            searchSources,
            lastFetchedAt: searchLastFetchedAt,
            profile: profile,
            preferences: preferences,
            now: now,
            transport: searchTransport,
            summary: &summary
        )
        var insertedJobs: [DiscoveredJob] = []
        var scanStatesByBoardKey: [String: DiscoveryBoardScanState] = [:]
        for state in (try? discoveryContext.fetch(FetchDescriptor<DiscoveryBoardScanState>())) ?? [] {
            scanStatesByBoardKey[state.boardKey] = state
        }

        var refreshedSourceKeys = Set<String>()

        for outcome in outcomes {
            let boardKey = outcome.board.reference.key
            let scanState: DiscoveryBoardScanState
            if let existing = scanStatesByBoardKey[boardKey] {
                scanState = existing
            } else {
                scanState = DiscoveryBoardScanState(boardKey: boardKey)
                discoveryContext.insert(scanState)
                scanStatesByBoardKey[boardKey] = scanState
            }
            scanState.lastAttemptAt = now

            if let failureMessage = outcome.failureMessage {
                summary.boardErrors[boardKey] = failureMessage
                scanState.lastErrorMessage = failureMessage
                // Other errors neither prove nor disprove the board exists, so they leave the streak alone.
                if outcome.isNotFound {
                    scanState.consecutiveNotFound += 1
                    if scanState.consecutiveNotFound >= notFoundRunsBeforeInvalid {
                        summary.invalidBoardKeys.insert(boardKey)
                    }
                }
                continue
            }

            summary.succeededBoardCount += 1
            scanState.lastErrorMessage = nil
            scanState.consecutiveNotFound = 0
            if outcome.isComplete {
                scanState.lastCompleteScanAt = now
            } else {
                summary.incompleteBoardKeys.insert(boardKey)
            }

            for evaluated in outcome.postings {
                let sourceKey = evaluated.payload.sourceKey
                refreshedSourceKeys.insert(sourceKey)

                if let job = jobsBySourceKey[sourceKey] {
                    if job.updateContent(from: evaluated.payload) {
                        summary.updatedCount += 1
                    }
                    // Being seen, even in a partial scan, proves the posting is still live.
                    job.lastSeenAt = now
                    job.consecutiveMisses = 0
                    job.closedAt = nil
                    job.watchedCompanyID = outcome.board.companyID
                    job.companyName = evaluated.payload.companyName ?? outcome.board.companyName
                    apply(evaluated, to: job, isSaved: savedSourceKeys.contains(sourceKey))
                } else {
                    let job = DiscoveredJob(payload: evaluated.payload, watchedCompanyID: outcome.board.companyID, seenAt: now)
                    // Lever and Ashby don't name the company; dedupe needs it even on runs that skip this board.
                    job.companyName = evaluated.payload.companyName ?? outcome.board.companyName
                    apply(evaluated, to: job, isSaved: savedSourceKeys.contains(sourceKey))
                    discoveryContext.insert(job)
                    jobsBySourceKey[sourceKey] = job
                    insertedJobs.append(job)
                }
            }

            // Misses count only on complete scans; a partial result can't prove a posting is gone.
            guard outcome.isComplete else { continue }
            let returnedKeys = Set(outcome.postings.map(\.payload.sourceKey))
            for job in existingJobsByBoardKey[boardKey] ?? [] where job.isOpen && !returnedKeys.contains(job.sourceKey) {
                job.consecutiveMisses += 1
                if job.consecutiveMisses >= missesBeforeClosing {
                    job.closedAt = now
                    summary.closedCount += 1
                }
            }
        }

        // Search results legitimately vary between queries, and alerts arrive once, so neither counts misses.
        let alertOutcomes = alertPostings.map { evaluate($0, profile: profile, preferences: preferences, now: now) }
        for evaluated in searchOutcomes + alertOutcomes {
            let sourceKey = evaluated.payload.sourceKey
            guard refreshedSourceKeys.insert(sourceKey).inserted else { continue }

            if let job = jobsBySourceKey[sourceKey] {
                if job.updateContent(from: evaluated.payload) {
                    summary.updatedCount += 1
                }
                job.lastSeenAt = now
                if !isExpired(job, profile: profile, now: now) {
                    job.closedAt = nil
                }
                apply(evaluated, to: job, isSaved: savedSourceKeys.contains(sourceKey))
            } else {
                let job = DiscoveredJob(payload: evaluated.payload, seenAt: now)
                apply(evaluated, to: job, isSaved: savedSourceKeys.contains(sourceKey))
                discoveryContext.insert(job)
                jobsBySourceKey[sourceKey] = job
                insertedJobs.append(job)
            }
        }

        for job in jobsBySourceKey.values where job.origin != .board && job.isOpen && isExpired(job, profile: profile, now: now) {
            job.closedAt = now
            summary.closedCount += 1
        }

        // Postings not refetched this run are still rescored, since the profile may have changed.
        for job in jobsBySourceKey.values where !refreshedSourceKeys.contains(job.sourceKey) {
            let isSaved = savedSourceKeys.contains(job.sourceKey)
            if job.isOpen, let payload = job.payload {
                apply(evaluate(payload, profile: profile, preferences: preferences, now: now), to: job, isSaved: isSaved)
            } else if isSaved {
                job.state = .saved
            }
        }

        DiscoveryDedupe.apply(to: Array(jobsBySourceKey.values))
        summary.newCount = insertedJobs.filter { $0.state == .new }.count

        do {
            try discoveryContext.save()
        } catch {
            summary.saveErrorMessage = error.localizedDescription
        }
        return summary
    }

    /// Deletes board postings and scan state of unwatched boards; an empty watchlist is ignored unless allowed, since sync lag looks empty too.
    /// Search and alert postings are never pruned: they have no board to watch.
    @MainActor
    @discardableResult
    public static func pruneUnwatchedBoards(
        keeping watchedBoardKeys: Set<String>,
        in discoveryContext: ModelContext,
        allowingEmptyWatchlist: Bool = false
    ) throws -> Int {
        guard !watchedBoardKeys.isEmpty || allowingEmptyWatchlist else { return 0 }

        let jobs = try discoveryContext.fetch(FetchDescriptor<DiscoveredJob>())
        let staleJobs = jobs.filter { $0.origin == .board && !watchedBoardKeys.contains($0.boardKey) }
        staleJobs.forEach(discoveryContext.delete)

        let scanStates = try discoveryContext.fetch(FetchDescriptor<DiscoveryBoardScanState>())
        scanStates.filter { !watchedBoardKeys.contains($0.boardKey) }.forEach(discoveryContext.delete)

        if discoveryContext.hasChanges {
            try discoveryContext.save()
        }
        return staleJobs.count
    }

    /// Closure for non-board postings: search after 21 days unseen or past the profile's maximum age, alerts 21 days after first seen.
    static func isExpired(_ job: DiscoveredJob, profile: DiscoverySearchProfile, now: Date) -> Bool {
        switch job.origin {
        case .board:
            return false
        case .alert:
            return now.timeIntervalSince(job.firstSeenAt) > nonBoardLifetime
        case .search:
            if now.timeIntervalSince(job.lastSeenAt) > nonBoardLifetime {
                return true
            }
            guard let maxDays = profile.maxPostingAgeDays, maxDays > 0 else { return false }
            return now.timeIntervalSince(job.postedAt ?? job.firstSeenAt) > TimeInterval(maxDays) * 86_400
        }
    }

    static func resolvedState(current: DiscoveredJobState?, entersInbox: Bool, isSaved: Bool) -> DiscoveredJobState {
        if isSaved {
            return .saved
        }
        switch current {
        case .saved?:
            return .saved
        case .dismissed?:
            return .dismissed
        case .new?, .filtered?, nil:
            return entersInbox ? .new : .filtered
        }
    }

    private static func apply(_ evaluated: EvaluatedPosting, to job: DiscoveredJob, isSaved: Bool) {
        job.state = resolvedState(current: job.state, entersInbox: evaluated.entersInbox, isSaved: isSaved)
        job.eligibility = evaluated.eligibility
        job.localScore = evaluated.score
    }

    static func evaluate(
        _ payload: DiscoveredPostingPayload,
        profile: DiscoverySearchProfile,
        preferences: JobMatchPreferences,
        now: Date
    ) -> EvaluatedPosting {
        let evaluation = DiscoveryFilter.evaluate(payload, profile: profile, preferences: preferences, now: now)
        return EvaluatedPosting(
            payload: payload,
            entersInbox: evaluation.entersInbox,
            eligibility: evaluation.eligibility,
            score: DiscoveryLocalScorer.score(payload, profile: profile, now: now)
        )
    }

    // MARK: - Fetching

    static func fetchAll(
        boards: [WatchedBoard],
        knownPostingsByBoardKey: [String: [String: DiscoveredPostingPayload]] = [:],
        profile: DiscoverySearchProfile,
        preferences: JobMatchPreferences,
        now: Date,
        clients: JobBoardClients
    ) async -> [BoardFetchOutcome] {
        await withTaskGroup(of: BoardFetchOutcome.self) { group in
            var pending = boards.enumerated().makeIterator()

            for _ in 0..<maxConcurrentFetches {
                guard let (index, board) = pending.next() else { break }
                let known = knownPostingsByBoardKey[board.reference.key] ?? [:]
                group.addTask {
                    await fetch(board, index: index, known: known, profile: profile, preferences: preferences, now: now, clients: clients)
                }
            }

            var outcomes: [BoardFetchOutcome] = []
            while let outcome = await group.next() {
                outcomes.append(outcome)
                if let (index, board) = pending.next() {
                    let known = knownPostingsByBoardKey[board.reference.key] ?? [:]
                    group.addTask {
                        await fetch(board, index: index, known: known, profile: profile, preferences: preferences, now: now, clients: clients)
                    }
                }
            }
            return outcomes.sorted { $0.index < $1.index }
        }
    }

    /// Runs each due source in turn; one source's failure is recorded and never affects the others.
    private static func fetchSearchSources(
        _ sources: [any DiscoverySearchSource],
        lastFetchedAt: [String: Date],
        profile: DiscoverySearchProfile,
        preferences: JobMatchPreferences,
        now: Date,
        transport: @escaping JobBoardTransport,
        summary: inout DiscoveryRunSummary
    ) async -> [EvaluatedPosting] {
        var evaluated: [EvaluatedPosting] = []
        var seenSourceIDs = Set<String>()
        for source in sources where seenSourceIDs.insert(source.id).inserted {
            guard DiscoverySearchSources.isDue(source, lastFetchedAt: lastFetchedAt[source.id], now: now) else {
                summary.throttledSearchSourceIDs.insert(source.id)
                continue
            }
            do {
                let result = try await source.fetch(profile: profile, preferences: preferences, transport: transport)
                summary.fetchedSearchSourceIDs.insert(source.id)
                if result.skippedCount > 0 {
                    summary.searchSourceSkippedCounts[source.id] = result.skippedCount
                }
                evaluated += result.postings.map { evaluate($0, profile: profile, preferences: preferences, now: now) }
            } catch DiscoverySearchSourceError.missingCredentials {
                summary.searchSourceNotices[source.id] = "\(source.displayName): \(DiscoverySearchSourceError.missingCredentials.localizedDescription)"
            } catch {
                summary.searchSourceErrors[source.id] = "\(source.displayName): \(error.localizedDescription)"
            }
        }
        return evaluated
    }

    private static func fetch(
        _ board: WatchedBoard,
        index: Int,
        known: [String: DiscoveredPostingPayload],
        profile: DiscoverySearchProfile,
        preferences: JobMatchPreferences,
        now: Date,
        clients: JobBoardClients
    ) async -> BoardFetchOutcome {
        do {
            let result = try await clients.client(for: board.reference.provider).fetchPostings(for: board.reference, known: known)
            var seenKeys = Set<String>()
            let postings = result.postings
                .filter { seenKeys.insert($0.sourceKey).inserted }
                .map { evaluate($0, profile: profile, preferences: preferences, now: now) }
            return BoardFetchOutcome(
                index: index,
                board: board,
                postings: postings,
                isComplete: result.isComplete,
                failureMessage: nil,
                isNotFound: false
            )
        } catch {
            let isNotFound: Bool
            if case JobBoardFetchError.notFound = error {
                isNotFound = true
            } else {
                isNotFound = false
            }
            return BoardFetchOutcome(
                index: index,
                board: board,
                postings: [],
                isComplete: false,
                failureMessage: error.localizedDescription,
                isNotFound: isNotFound
            )
        }
    }
}
