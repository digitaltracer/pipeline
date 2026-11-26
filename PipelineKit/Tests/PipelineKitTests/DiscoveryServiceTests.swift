import Foundation
import SwiftData
import Testing
@testable import PipelineKit

private final class ScriptedBoardClient: JobBoardClient, @unchecked Sendable {
    private let lock = NSLock()
    private var responses: [String: Result<JobBoardFetchResult, Error>] = [:]
    private var inFlight = 0
    private(set) var maxInFlight = 0
    var delay: Duration?

    func respond(_ boardKey: String, with result: Result<JobBoardFetchResult, Error>) {
        lock.lock()
        responses[boardKey] = result
        lock.unlock()
    }

    func fetchPostings(for reference: JobBoardReference) async throws -> JobBoardFetchResult {
        let response = lock.withLock {
            inFlight += 1
            maxInFlight = max(maxInFlight, inFlight)
            return responses[reference.key]
        }

        if let delay {
            try? await Task.sleep(for: delay)
        }

        lock.withLock { inFlight -= 1 }

        guard let response else { throw JobBoardFetchError.notFound }
        return try response.get()
    }
}

private let acme = JobBoardReference(provider: .lever, slug: "acme")
private let companyID = UUID()

private func posting(_ id: String, title: String = "iOS Engineer", description: String = "Build apps.") -> DiscoveredPostingPayload {
    DiscoveredPostingPayload(
        provider: .lever,
        boardKey: acme.key,
        postingID: id,
        url: "https://jobs.lever.co/acme/\(id)",
        title: title,
        locationText: "Remote",
        descriptionText: description
    )
}

private func complete(_ postings: [DiscoveredPostingPayload]) -> Result<JobBoardFetchResult, Error> {
    .success(JobBoardFetchResult(postings: postings, isComplete: true))
}

@MainActor
private final class DiscoveryHarness {
    let container: ModelContainer
    let client = ScriptedBoardClient()
    var profile = DiscoverySearchProfile()
    var savedSourceKeys: Set<String> = []
    var now = Date(timeIntervalSince1970: 1_790_000_000)

    init() throws {
        container = try DiscoveryContainer.makeModelContainer(inMemory: true)
    }

    var context: ModelContext { container.mainContext }

    @discardableResult
    func run(_ result: Result<JobBoardFetchResult, Error>, boards: [WatchedBoard]? = nil) async -> DiscoveryRunSummary {
        client.respond(acme.key, with: result)
        now = now.addingTimeInterval(3_600)
        return await DiscoveryService.run(
            boards: boards ?? [WatchedBoard(reference: acme, companyID: companyID)],
            profile: profile,
            preferences: JobMatchPreferences(),
            savedSourceKeys: savedSourceKeys,
            discoveryContext: context,
            now: now,
            clients: JobBoardClients(greenhouse: client, lever: client, ashby: client)
        )
    }

    func jobs() throws -> [DiscoveredJob] {
        try context.fetch(FetchDescriptor<DiscoveredJob>(sortBy: [SortDescriptor(\.postingID)]))
    }

    func job(_ id: String) throws -> DiscoveredJob {
        try #require(try jobs().first { $0.postingID == id })
    }
}

// MARK: - Upsert

@MainActor
@Test func discoveryRunTwiceCreatesNoDuplicates() async throws {
    let harness = try DiscoveryHarness()

    let first = await harness.run(complete([posting("a"), posting("b")]))
    let second = await harness.run(complete([posting("a"), posting("b")]))

    #expect(first.newCount == 2)
    #expect(second.newCount == 0)
    #expect(second.updatedCount == 0)
    #expect(try harness.jobs().count == 2)
    #expect(try harness.jobs().allSatisfy { $0.state == .new && $0.watchedCompanyID == companyID })
}

@MainActor
@Test func discoveryRunDedupesRepeatedPostingIDsWithinOneFetch() async throws {
    let harness = try DiscoveryHarness()

    await harness.run(complete([posting("a"), posting("a", title: "Duplicate"), posting("b")]))

    #expect(try harness.jobs().map(\.postingID) == ["a", "b"])
    #expect(try harness.job("a").title == "iOS Engineer")
}

@MainActor
@Test func discoveryRunUpdatesChangedContentAndKeepsState() async throws {
    let harness = try DiscoveryHarness()
    await harness.run(complete([posting("a")]))

    let job = try harness.job("a")
    let firstSeenAt = job.firstSeenAt
    let originalHash = job.contentHash
    let applicationID = UUID()
    job.state = .dismissed
    job.savedApplicationID = applicationID

    let summary = await harness.run(complete([posting("a", description: "Build great apps.")]))

    let updated = try harness.job("a")
    #expect(summary.updatedCount == 1)
    #expect(updated.contentHash != originalHash)
    #expect(updated.descriptionText == "Build great apps.")
    #expect(updated.state == .dismissed)
    #expect(updated.firstSeenAt == firstSeenAt)
    #expect(updated.savedApplicationID == applicationID)
    #expect(try harness.jobs().count == 1)
}

// MARK: - Closure

@MainActor
@Test func discoveryRunKeepsPostingOpenAfterOneMiss() async throws {
    let harness = try DiscoveryHarness()
    await harness.run(complete([posting("a"), posting("b")]))

    await harness.run(complete([posting("b")]))

    let job = try harness.job("a")
    #expect(job.isOpen)
    #expect(job.consecutiveMisses == 1)
}

@MainActor
@Test func discoveryRunClosesPostingAfterTwoConsecutiveCompleteMisses() async throws {
    let harness = try DiscoveryHarness()
    await harness.run(complete([posting("a"), posting("b")]))
    await harness.run(complete([posting("b")]))

    let summary = await harness.run(complete([posting("b")]))

    let job = try harness.job("a")
    #expect(!job.isOpen)
    #expect(job.closedAt == harness.now)
    #expect(summary.closedCount == 1)
    #expect(try harness.job("b").isOpen)
}

@MainActor
@Test func discoveryRunClosesStaggeredDisappearancesIndependently() async throws {
    let harness = try DiscoveryHarness()
    await harness.run(complete([posting("a"), posting("b"), posting("c")]))

    await harness.run(complete([posting("b"), posting("c")]))
    #expect(try harness.job("a").consecutiveMisses == 1)
    #expect(try harness.job("b").consecutiveMisses == 0)

    await harness.run(complete([posting("c")]))
    #expect(try !harness.job("a").isOpen)
    #expect(try harness.job("b").isOpen)
    #expect(try harness.job("b").consecutiveMisses == 1)

    await harness.run(complete([posting("c")]))
    #expect(try !harness.job("b").isOpen)
    #expect(try harness.job("c").isOpen)
}

@MainActor
@Test func discoveryRunReopensReappearingPostingAndResetsMisses() async throws {
    let harness = try DiscoveryHarness()
    await harness.run(complete([posting("a"), posting("b")]))
    try harness.job("a").state = .dismissed
    await harness.run(complete([posting("b")]))
    await harness.run(complete([posting("b")]))
    #expect(try !harness.job("a").isOpen)

    await harness.run(complete([posting("a"), posting("b")]))

    let job = try harness.job("a")
    #expect(job.isOpen)
    #expect(job.consecutiveMisses == 0)
    #expect(job.state == .dismissed)
}

@MainActor
@Test func discoveryRunFailedOrIncompleteScanLeavesMissesUnchanged() async throws {
    let harness = try DiscoveryHarness()
    await harness.run(complete([posting("a"), posting("b")]))
    await harness.run(complete([posting("b")]))
    #expect(try harness.job("a").consecutiveMisses == 1)

    let failed = await harness.run(.failure(JobBoardFetchError.server(status: 503)))
    #expect(failed.boardErrors[acme.key] != nil)
    #expect(try harness.job("a").consecutiveMisses == 1)
    #expect(try harness.job("b").consecutiveMisses == 0)
    #expect(try harness.job("a").isOpen)

    let partial = await harness.run(.success(JobBoardFetchResult(postings: [posting("b")], isComplete: false)))
    #expect(partial.incompleteBoardKeys == [acme.key])
    #expect(try harness.job("a").consecutiveMisses == 1)
    #expect(try harness.job("a").isOpen)
}

// MARK: - Filtering and saved keys

@MainActor
@Test func discoveryRunFilteredPostingNeverBecomesNewUntilProfileAllowsIt() async throws {
    let harness = try DiscoveryHarness()
    harness.profile = DiscoverySearchProfile(targetTitles: ["iOS Engineer"])

    let first = await harness.run(complete([posting("a"), posting("d", title: "Product Designer")]))
    #expect(first.newCount == 1)
    #expect(try harness.job("d").state == .filtered)

    await harness.run(complete([posting("a"), posting("d", title: "Product Designer")]))
    #expect(try harness.job("d").state == .filtered)

    try harness.job("a").state = .dismissed
    harness.profile = DiscoverySearchProfile(targetTitles: ["Designer"])
    await harness.run(complete([posting("a"), posting("d", title: "Product Designer")]))

    #expect(try harness.job("d").state == .new)
    #expect(try harness.job("a").state == .dismissed)
}

@MainActor
@Test func discoveryRunRescoresPostingsOfBoardsThatFailedThisRun() async throws {
    let harness = try DiscoveryHarness()
    await harness.run(complete([posting("d", title: "Product Designer")]))
    #expect(try harness.job("d").state == .new)

    harness.profile = DiscoverySearchProfile(targetTitles: ["iOS Engineer"])
    await harness.run(.failure(JobBoardFetchError.server(status: 500)))

    #expect(try harness.job("d").state == .filtered)
}

@MainActor
@Test func discoveryRunMarksSavedSourceKeysAsSaved() async throws {
    let harness = try DiscoveryHarness()
    await harness.run(complete([posting("a"), posting("b")]))

    harness.savedSourceKeys = [posting("a").sourceKey]
    await harness.run(complete([posting("a"), posting("b")]))

    #expect(try harness.job("a").state == .saved)
    #expect(try harness.job("b").state == .new)

    harness.savedSourceKeys = [posting("b").sourceKey]
    await harness.run(.failure(JobBoardFetchError.server(status: 500)))
    #expect(try harness.job("b").state == .saved)
    #expect(try harness.job("a").state == .saved)
}

// MARK: - Scan state

@MainActor
@Test func discoveryRunReportsBoardInvalidAfterThreeNotFoundRuns() async throws {
    let harness = try DiscoveryHarness()

    let first = await harness.run(.failure(JobBoardFetchError.notFound))
    let second = await harness.run(.failure(JobBoardFetchError.notFound))
    let third = await harness.run(.failure(JobBoardFetchError.notFound))

    #expect(first.invalidBoardKeys.isEmpty)
    #expect(second.invalidBoardKeys.isEmpty)
    #expect(third.invalidBoardKeys == [acme.key])

    let state = try #require(try harness.context.fetch(FetchDescriptor<DiscoveryBoardScanState>()).first)
    #expect(state.consecutiveNotFound == 3)
    #expect(state.lastErrorMessage != nil)
    #expect(state.lastCompleteScanAt == nil)

    await harness.run(complete([posting("a")]))
    #expect(state.consecutiveNotFound == 0)
    #expect(state.lastErrorMessage == nil)
    #expect(state.lastCompleteScanAt == harness.now)
}

@MainActor
@Test func discoveryRunFetchesAtMostFourBoardsAtOnce() async throws {
    let harness = try DiscoveryHarness()
    harness.client.delay = .milliseconds(20)
    let boards = (1...10).map { WatchedBoard(reference: JobBoardReference(provider: .ashby, slug: "board\($0)")) }
    for board in boards {
        harness.client.respond(board.reference.key, with: complete([]))
    }

    let summary = await DiscoveryService.run(
        boards: boards,
        profile: DiscoverySearchProfile(),
        preferences: JobMatchPreferences(),
        savedSourceKeys: [],
        discoveryContext: harness.context,
        now: harness.now,
        clients: JobBoardClients(greenhouse: harness.client, lever: harness.client, ashby: harness.client)
    )

    #expect(summary.succeededBoardCount == 10)
    #expect(harness.client.maxInFlight <= DiscoveryService.maxConcurrentFetches)
    #expect(harness.client.maxInFlight > 1)
}

@MainActor
@Test func discoveryPruneDeletesPostingsOfUnwatchedBoards() async throws {
    let harness = try DiscoveryHarness()
    let other = JobBoardReference(provider: .ashby, slug: "other")
    harness.client.respond(other.key, with: complete([
        DiscoveredPostingPayload(provider: .ashby, boardKey: other.key, postingID: "x", url: "https://jobs.ashbyhq.com/other/x", title: "iOS Engineer", descriptionText: "")
    ]))
    await harness.run(complete([posting("a")]), boards: [WatchedBoard(reference: acme), WatchedBoard(reference: other)])
    #expect(try harness.jobs().count == 2)

    let removed = try DiscoveryService.pruneUnwatchedBoards(keeping: [acme.key], in: harness.context)

    #expect(removed == 1)
    #expect(try harness.jobs().map(\.boardKey) == [acme.key])
    #expect(try harness.context.fetch(FetchDescriptor<DiscoveryBoardScanState>()).map(\.boardKey) == [acme.key])
}

@MainActor
@Test func discoveryPruneWithEmptyWatchlistLeavesPostingsUntouched() async throws {
    let harness = try DiscoveryHarness()
    await harness.run(complete([posting("a"), posting("b")]))
    try harness.job("a").state = .dismissed
    try harness.context.save()

    let removed = try DiscoveryService.pruneUnwatchedBoards(keeping: [], in: harness.context)

    #expect(removed == 0)
    #expect(try harness.jobs().count == 2)
    #expect(try harness.job("a").state == .dismissed)
    #expect(try harness.context.fetchCount(FetchDescriptor<DiscoveryBoardScanState>()) == 1)

    let explicit = try DiscoveryService.pruneUnwatchedBoards(keeping: [], in: harness.context, allowingEmptyWatchlist: true)
    #expect(explicit == 2)
    #expect(try harness.jobs().isEmpty)
}

@Test func discoveryResolvedStateKeepsUserChoices() {
    #expect(DiscoveryService.resolvedState(current: nil, entersInbox: true, isSaved: false) == .new)
    #expect(DiscoveryService.resolvedState(current: nil, entersInbox: false, isSaved: false) == .filtered)
    #expect(DiscoveryService.resolvedState(current: .filtered, entersInbox: true, isSaved: false) == .new)
    #expect(DiscoveryService.resolvedState(current: .new, entersInbox: false, isSaved: false) == .filtered)
    #expect(DiscoveryService.resolvedState(current: .dismissed, entersInbox: true, isSaved: false) == .dismissed)
    #expect(DiscoveryService.resolvedState(current: .saved, entersInbox: false, isSaved: false) == .saved)
    #expect(DiscoveryService.resolvedState(current: .dismissed, entersInbox: false, isSaved: true) == .saved)
}
