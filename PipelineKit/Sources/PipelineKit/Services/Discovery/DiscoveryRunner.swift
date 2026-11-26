import Foundation
import SwiftData

public enum DiscoveryRunOutcome {
    /// No full run is due and no alert hints are waiting.
    case notDue
    /// Nothing is watched, no source is on and no hints are waiting.
    case nothingToCheck
    /// Another process holds the run lock; this run is skipped, not queued.
    case locked
    case failed(String)
    case completed(DiscoveryRunSummary, isFullRun: Bool)
}

/// Discovery orchestration that works from any process: it takes every input explicitly, never calls AI and never reads the Keychain.
@MainActor
public enum DiscoveryRunner {
    public static let refreshInterval: TimeInterval = 12 * 60 * 60

    public static func isDue(now: Date, defaults: UserDefaults = DiscoverySharedState.defaults) -> Bool {
        guard let lastRunAt = DiscoverySharedState.lastRunAt(in: defaults) else { return true }
        return now.timeIntervalSince(lastRunAt) >= refreshInterval
    }

    /// Drains alert hints, prunes unwatched board postings, runs boards plus enabled sources, and saves, all under the cross-process lock.
    /// `onlyBoardKeys` limits a forced run to newly watched boards without starting the throttle.
    /// `additionalSearchSources` is only evaluated for a full run, so the app's Keychain-backed sources are built only when needed.
    public static func run(
        sharedContext: ModelContext,
        discoveryContext: ModelContext,
        settings: DiscoverySettingsSnapshot,
        force: Bool = false,
        onlyBoardKeys: Set<String>? = nil,
        additionalSearchSources: () -> [any DiscoverySearchSource] = { [] },
        now: Date = Date(),
        clients: JobBoardClients = JobBoardClients(),
        searchTransport: JobBoardTransport? = nil,
        defaults: UserDefaults = DiscoverySharedState.defaults,
        lockURL: URL = DiscoveryRunLock.defaultURL,
        onStart: () -> Void = {}
    ) async -> DiscoveryRunOutcome {
        let hints = PendingDiscoveryHintService.loadAll(in: defaults)
        let isFullRun = force || isDue(now: now, defaults: defaults)
        guard isFullRun || !hints.isEmpty else { return .notDue }

        let watched: [WatchedBoard]
        do {
            watched = try watchedBoards(in: sharedContext)
        } catch {
            return .failed(error.localizedDescription)
        }
        let searchSources = isFullRun && onlyBoardKeys == nil
            ? settings.keylessSearchSources(defaults: defaults) + additionalSearchSources()
            : []
        guard !watched.isEmpty || !searchSources.isEmpty || !hints.isEmpty else { return .nothingToCheck }

        guard let lock = DiscoveryRunLock.acquire(at: lockURL) else { return .locked }
        defer { lock.release() }
        onStart()

        // An empty watchlist may just be sync lag, so pruning skips it rather than delete every board posting.
        do {
            try DiscoveryService.pruneUnwatchedBoards(keeping: Set(watched.map(\.reference.key)), in: discoveryContext)
        } catch {
            print("Discovery prune failed: \(error)")
        }

        let boards = isFullRun
            ? onlyBoardKeys.map { keys in watched.filter { keys.contains($0.reference.key) } } ?? watched
            : []
        let summary = await DiscoveryService.run(
            boards: boards,
            profile: settings.profile,
            preferences: settings.preferences,
            savedSourceKeys: savedSourceKeys(in: sharedContext),
            discoveryContext: discoveryContext,
            now: now,
            clients: clients,
            searchSources: searchSources,
            searchLastFetchedAt: DiscoverySearchSources.lastFetchDates(in: defaults),
            searchTransport: searchTransport
                ?? JobBoardHTTPClient.urlSessionTransport(maxResponseBytes: DiscoverySearchSources.transportMaxResponseBytes),
            alertPostings: hints.map(\.discoveryPayload)
        )
        DiscoverySearchSources.recordFetches(summary.fetchedSearchSourceIDs, at: now, in: defaults)
        DiscoverySharedState.markStoreWritten(in: defaults)
        // Hints leave the queue only once they're safely in the discovery store.
        if summary.saveErrorMessage == nil {
            PendingDiscoveryHintService.remove(sourceKeys: Set(hints.map(\.sourceKey)), in: defaults)
        }

        // A run where every fetch failed (e.g. offline) doesn't start the throttle, so the next attempt retries.
        if isFullRun, onlyBoardKeys == nil, summary.succeededBoardCount > 0 || !summary.fetchedSearchSourceIDs.isEmpty {
            DiscoverySharedState.recordRun(at: now, in: defaults)
        }
        return .completed(summary, isFullRun: isFullRun)
    }

    /// For a process other than the app: opens the shared store without CloudKit and the discovery store, and reads settings from the app's snapshot.
    public static func runHeadless(now: Date = Date()) async -> DiscoveryRunOutcome {
        guard let settings = DiscoverySettingsSnapshot.load() else {
            return .failed("No discovery settings yet. Open Pipeline once so it can share them.")
        }
        do {
            let sharedContainer = try SharedContainer.makeModelContainer(cloudKitDatabase: .none)
            let discoveryContainer = try DiscoveryContainer.makeModelContainer()
            return await run(
                sharedContext: ModelContext(sharedContainer),
                discoveryContext: ModelContext(discoveryContainer),
                settings: settings,
                now: now
            )
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    // MARK: - Shared store lookups

    public static func watchedBoards(in context: ModelContext) throws -> [WatchedBoard] {
        let descriptor = FetchDescriptor<CompanyProfile>(predicate: #Predicate { $0.isWatched == true })
        return try context.fetch(descriptor).compactMap { company in
            company.jobBoardReference.map { WatchedBoard(reference: $0, companyID: company.id, companyName: company.name) }
        }
    }

    public static func savedSourceKeys(in context: ModelContext) -> Set<String> {
        let descriptor = FetchDescriptor<JobApplication>(predicate: #Predicate { $0.discoverySourceKey != nil })
        let applications = (try? context.fetch(descriptor)) ?? []
        return Set(applications.compactMap(\.discoverySourceKey))
    }

    /// Catches postings saved another way, such as through the browser extension.
    public static func savedCanonicalURLs(in context: ModelContext) -> Set<String> {
        let descriptor = FetchDescriptor<JobApplication>(predicate: #Predicate { $0.jobURL != nil })
        let applications = (try? context.fetch(descriptor)) ?? []
        return Set(applications.compactMap { DiscoveryURLCanonicalizer.canonical($0.jobURL) })
    }
}
