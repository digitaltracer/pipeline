import Foundation
import SwiftData
import Testing
@testable import PipelineKit

private final class RecordingTransport: @unchecked Sendable {
    private let lock = NSLock()
    private let status: Int
    private let body: String
    private var requested: [URL] = []

    init(status: Int = 200, body: String) {
        self.status = status
        self.body = body
    }

    var requestedURLs: [URL] {
        lock.withLock { requested }
    }

    var transport: JobBoardTransport {
        { [self] request in
            let url = try #require(request.url)
            lock.withLock { requested.append(url) }
            let response = try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
            return (Data(body.utf8), response)
        }
    }
}

private final class StubSearchSource: DiscoverySearchSource, @unchecked Sendable {
    let id: String
    let displayName: String
    let attributionURL = URL(string: "https://example.com")!
    let minimumInterval: TimeInterval
    private let lock = NSLock()
    private var result: Result<DiscoverySearchResult, Error> = .success(DiscoverySearchResult(postings: [], isComplete: true))
    private var calls = 0

    init(id: String, minimumInterval: TimeInterval = 6 * 60 * 60) {
        self.id = id
        self.displayName = id.capitalized
        self.minimumInterval = minimumInterval
    }

    var fetchCount: Int {
        lock.withLock { calls }
    }

    func respond(_ postings: [DiscoveredPostingPayload]) {
        lock.withLock { result = .success(DiscoverySearchResult(postings: postings, isComplete: true)) }
    }

    func fail(_ error: Error) {
        lock.withLock { result = .failure(error) }
    }

    func fetch(
        profile: DiscoverySearchProfile,
        preferences: JobMatchPreferences,
        transport: @escaping JobBoardTransport
    ) async throws -> DiscoverySearchResult {
        let result = lock.withLock {
            calls += 1
            return self.result
        }
        return try result.get()
    }

    func posting(_ id: String, company: String? = "Acme", title: String = "iOS Engineer", postedAt: Date? = nil) -> DiscoveredPostingPayload {
        DiscoveredPostingPayload(
            provider: nil,
            origin: .search,
            sourceName: displayName,
            attributionURL: "https://\(self.id).example.com/jobs/\(id)",
            boardKey: boardKey,
            postingID: id,
            url: "https://\(self.id).example.com/jobs/\(id)",
            title: title,
            companyName: company,
            locationText: "Remote",
            descriptionText: "Build apps.",
            postedAt: postedAt
        )
    }
}

private final class FixedBoardClient: JobBoardClient, @unchecked Sendable {
    private let lock = NSLock()
    private var postings: [DiscoveredPostingPayload] = []

    func respond(_ postings: [DiscoveredPostingPayload]) {
        lock.withLock { self.postings = postings }
    }

    func fetchPostings(for reference: JobBoardReference) async throws -> JobBoardFetchResult {
        JobBoardFetchResult(postings: lock.withLock { postings }, isComplete: true)
    }
}

private let acmeBoard = JobBoardReference(provider: .lever, slug: "acme")
private let acmeCompanyID = UUID()

private func boardPosting(_ id: String, title: String = "iOS Engineer") -> DiscoveredPostingPayload {
    DiscoveredPostingPayload(
        provider: .lever,
        boardKey: acmeBoard.key,
        postingID: id,
        url: "https://jobs.lever.co/acme/\(id)",
        title: title,
        locationText: "Remote",
        descriptionText: "Build apps."
    )
}

private func alertPayload(_ id: String) -> DiscoveredPostingPayload {
    DiscoveredPostingPayload(
        provider: nil,
        origin: .alert,
        sourceName: "LinkedIn alert",
        boardKey: "alert:linkedin",
        postingID: id,
        url: "https://www.linkedin.com/jobs/view/\(id)",
        title: "iOS Engineer",
        companyName: "Globex",
        descriptionText: ""
    )
}

@MainActor
private final class SearchHarness {
    let container: ModelContainer
    let boardClient = FixedBoardClient()
    var profile = DiscoverySearchProfile(targetTitles: ["iOS Engineer"])
    var now = Date(timeIntervalSince1970: 1_790_000_000)

    init() throws {
        container = try DiscoveryContainer.makeModelContainer(inMemory: true)
    }

    var context: ModelContext { container.mainContext }

    @discardableResult
    func run(
        sources: [any DiscoverySearchSource],
        boards: [WatchedBoard] = [],
        lastFetchedAt: [String: Date] = [:],
        advancingBy interval: TimeInterval = 3_600
    ) async -> DiscoveryRunSummary {
        now = now.addingTimeInterval(interval)
        return await DiscoveryService.run(
            boards: boards,
            profile: profile,
            preferences: JobMatchPreferences(),
            savedSourceKeys: [],
            discoveryContext: context,
            now: now,
            clients: JobBoardClients(greenhouse: boardClient, lever: boardClient, ashby: boardClient),
            searchSources: sources,
            searchLastFetchedAt: lastFetchedAt,
            searchTransport: { _ in throw JobBoardFetchError.invalidResponse }
        )
    }

    func jobs() throws -> [DiscoveredJob] {
        try context.fetch(FetchDescriptor<DiscoveredJob>(sortBy: [SortDescriptor(\.sourceKey)]))
    }

    func job(_ sourceKey: String) throws -> DiscoveredJob {
        try #require(try jobs().first { $0.sourceKey == sourceKey })
    }
}

// MARK: - Remotive

private let remotiveFixture = """
{
  "00-warning": "This API is rate limited.",
  "0-legal-notice": "Please link back to the URL found on Remotive AND mention Remotive as a source.",
  "job-count": 3,
  "jobs": [
    {
      "id": 2091144,
      "url": "https://remotive.com/remote-jobs/software-dev/senior-ios-engineer-2091144",
      "title": " Senior iOS Engineer ",
      "company_name": "Globex",
      "company_logo": "https://remotive.com/job/2091144/logo",
      "category": "Software Development",
      "job_type": "full_time",
      "publication_date": "2026-09-21T12:55:11",
      "candidate_required_location": "USA",
      "salary": "$150k - $180k",
      "description": "<p>We build <strong>apps</strong>.</p><ul><li>Swift</li><li>SwiftUI</li></ul>"
    },
    {
      "id": 2091150,
      "url": "https://remotive.com/remote-jobs/software-dev/ios-developer-2091150",
      "title": "iOS Developer",
      "company_name": "Initech",
      "publication_date": "2026-09-20T08:00:00",
      "candidate_required_location": "",
      "salary": "",
      "description": ""
    },
    {
      "id": 2091151,
      "url": "https://remotive.com/remote-jobs/software-dev/broken-2091151"
    }
  ]
}
"""

@Test func remotiveParsesFixtureAndSearchesByFirstTargetTitle() async throws {
    let recorder = RecordingTransport(body: remotiveFixture)
    let profile = DiscoverySearchProfile(targetTitles: ["iOS Engineer", "Mobile Developer"])

    let result = try await RemotiveSearchSource().fetch(profile: profile, preferences: JobMatchPreferences(), transport: recorder.transport)

    let url = try #require(recorder.requestedURLs.first)
    #expect(url.host == "remotive.com")
    #expect(url.path == "/api/remote-jobs")
    #expect(url.query == "search=iOS%20Engineer")
    #expect(recorder.requestedURLs.count == 1)

    #expect(!result.isComplete)
    #expect(result.postings.count == 2)
    let first = try #require(result.postings.first)
    #expect(first.origin == .search)
    #expect(first.provider == nil)
    #expect(first.sourceName == "Remotive")
    #expect(first.boardKey == "search:remotive")
    #expect(first.sourceKey == "search:remotive:2091144")
    #expect(first.title == "Senior iOS Engineer")
    #expect(first.companyName == "Globex")
    #expect(first.locationText == "USA")
    #expect(first.url == "https://remotive.com/remote-jobs/software-dev/senior-ios-engineer-2091144")
    #expect(first.attributionURL == first.url)
    #expect(first.descriptionText == "We build apps.\n\n• Swift\n• SwiftUI")
    #expect(first.compensationText == "$150k - $180k")
    #expect(first.postedAt == Date(timeIntervalSince1970: 1_789_995_311))

    let second = try #require(result.postings.last)
    #expect(second.locationText == nil)
    #expect(second.compensationText == nil)
    #expect(second.descriptionText.isEmpty)
}

@Test func remotiveWithoutTargetTitleFailsWithoutFetching() async throws {
    let recorder = RecordingTransport(body: remotiveFixture)

    await #expect(throws: DiscoverySearchSourceError.missingTargetTitle) {
        try await RemotiveSearchSource().fetch(profile: DiscoverySearchProfile(), preferences: JobMatchPreferences(), transport: recorder.transport)
    }
    #expect(recorder.requestedURLs.isEmpty)
}

// MARK: - Remote OK

private let remoteOKFixture = """
[
  {"last_updated": 1790438426, "legal": "API Terms of Service: Please link back (with follow, and without nofollow!) to the URL on Remote OK and mention Remote OK as a source."},
  {
    "slug": "remote-senior-ios-engineer-globex-1137434",
    "id": "1137434",
    "epoch": 1790438426,
    "date": "2026-09-26T16:00:26+00:00",
    "company": "Globex",
    "company_logo": "",
    "position": "Senior iOS Engineer",
    "tags": ["ios", "swift"],
    "description": "<p>Ship <b>SwiftUI</b> apps.<\\/p><p>Remote &amp; async.<\\/p>",
    "location": "",
    "salary_min": 120000,
    "salary_max": 160000,
    "logo": "",
    "apply_url": "https://remoteOK.com/remote-jobs/remote-senior-ios-engineer-globex-1137434",
    "url": "https://remoteOK.com/remote-jobs/remote-senior-ios-engineer-globex-1137434"
  },
  {
    "id": "1137435",
    "epoch": 1790400000,
    "date": "2026-09-26T05:20:00+00:00",
    "company": "Initech",
    "position": "Director Payment Integrity",
    "description": "<p>Lead audits.</p>",
    "location": "Columbus, IN",
    "salary_min": 0,
    "salary_max": 0,
    "url": "https://remoteOK.com/remote-jobs/remote-director-1137435"
  },
  {
    "id": 1137436,
    "epoch": 1790300000,
    "company": "Hooli",
    "position": "iOS Engineer",
    "location": "Worldwide",
    "salary_min": 0,
    "salary_max": 90000,
    "url": "https://remoteOK.com/remote-jobs/remote-ios-engineer-1137436"
  }
]
"""

@Test func remoteOKSkipsLegalNoticeAndFiltersByProfile() async throws {
    let recorder = RecordingTransport(body: remoteOKFixture)
    let profile = DiscoverySearchProfile(targetTitles: ["iOS Engineer"])

    let result = try await RemoteOKSearchSource().fetch(profile: profile, preferences: JobMatchPreferences(), transport: recorder.transport)

    let url = try #require(recorder.requestedURLs.first)
    #expect(url.absoluteString == "https://remoteok.com/api")
    #expect(result.isComplete)
    #expect(result.postings.map(\.postingID) == ["1137434", "1137436"])

    let first = try #require(result.postings.first)
    #expect(first.origin == .search)
    #expect(first.sourceName == "Remote OK")
    #expect(first.sourceKey == "search:remoteok:1137434")
    #expect(first.title == "Senior iOS Engineer")
    #expect(first.companyName == "Globex")
    #expect(first.locationText == nil)
    #expect(first.descriptionText == "Ship SwiftUI apps.\n\nRemote & async.")
    #expect(first.url == "https://remoteOK.com/remote-jobs/remote-senior-ios-engineer-globex-1137434")
    #expect(first.attributionURL == first.url)
    #expect(first.postedAt == Date(timeIntervalSince1970: 1_790_438_426))
    #expect(first.compensationText == "$120,000–$160,000")

    let last = try #require(result.postings.last)
    #expect(last.postedAt == Date(timeIntervalSince1970: 1_790_300_000))
    #expect(last.compensationText == "Up to $90,000")
}

@Test func remoteOKCountsMalformedJobsButNotTheNotice() async throws {
    let body = """
    [{"legal": "notice"}, {"id": "1", "position": "iOS Engineer", "url": "https://remoteok.com/remote-jobs/1"}, {"id": "2"}]
    """
    let result = try await RemoteOKSearchSource().fetch(
        profile: DiscoverySearchProfile(targetTitles: ["iOS Engineer"]),
        preferences: JobMatchPreferences(),
        transport: RecordingTransport(body: body).transport
    )

    #expect(result.postings.map(\.postingID) == ["1"])
    #expect(!result.isComplete)
}

// MARK: - Prune exemption

@MainActor
@Test func discoveryPruneNeverDeletesSearchOrAlertPostings() throws {
    for (watched, allowEmpty) in [(Set<String>(), true), (Set<String>(), false), (Set(["ashby:other"]), false)] {
        let container = try DiscoveryContainer.makeModelContainer(inMemory: true)
        let context = container.mainContext
        let search = StubSearchSource(id: "remotive")
        context.insert(DiscoveredJob(payload: boardPosting("b1")))
        context.insert(DiscoveredJob(payload: search.posting("s1")))
        context.insert(DiscoveredJob(payload: alertPayload("4011")))
        try context.save()

        try DiscoveryService.pruneUnwatchedBoards(keeping: watched, in: context, allowingEmptyWatchlist: allowEmpty)

        let remaining = try context.fetch(FetchDescriptor<DiscoveredJob>()).map(\.sourceKey).sorted()
        if watched.isEmpty && !allowEmpty {
            #expect(remaining == ["alert:linkedin:4011", "lever:acme:b1", "search:remotive:s1"])
        } else {
            #expect(remaining == ["alert:linkedin:4011", "search:remotive:s1"])
        }
    }
}

// MARK: - Closure

@MainActor
@Test func discoverySearchPostingClosesAfterTwentyOneDaysUnseen() async throws {
    let harness = try SearchHarness()
    let source = StubSearchSource(id: "remotive")
    source.respond([source.posting("s1")])
    await harness.run(sources: [source])

    source.respond([])
    await harness.run(sources: [source], advancingBy: 20 * 86_400)
    await harness.run(sources: [source], advancingBy: 3_600)
    let stillOpen = try harness.job("search:remotive:s1")
    #expect(stillOpen.isOpen)
    #expect(stillOpen.consecutiveMisses == 0)

    let summary = await harness.run(sources: [source], advancingBy: 86_400)

    let job = try harness.job("search:remotive:s1")
    #expect(!job.isOpen)
    #expect(job.closedAt == harness.now)
    #expect(summary.closedCount == 1)
}

@MainActor
@Test func discoverySearchPostingClosesPastMaximumAgeAndStaysClosedWhenSeenAgain() async throws {
    let harness = try SearchHarness()
    harness.profile.maxPostingAgeDays = 14
    let source = StubSearchSource(id: "remotive")
    let postedAt = harness.now.addingTimeInterval(-10 * 86_400)
    source.respond([source.posting("s1", postedAt: postedAt)])
    await harness.run(sources: [source])
    #expect(try harness.job("search:remotive:s1").isOpen)

    let summary = await harness.run(sources: [source], advancingBy: 5 * 86_400)
    #expect(summary.closedCount == 1)
    #expect(try !harness.job("search:remotive:s1").isOpen)

    let again = await harness.run(sources: [source], advancingBy: 7 * 3_600)
    #expect(again.closedCount == 0)
    #expect(try !harness.job("search:remotive:s1").isOpen)
}

@MainActor
@Test func discoveryAlertPostingClosesTwentyOneDaysAfterFirstSeen() async throws {
    let harness = try SearchHarness()
    let alert = DiscoveredJob(payload: alertPayload("4011"), seenAt: harness.now)
    harness.context.insert(alert)
    try harness.context.save()

    await harness.run(sources: [], advancingBy: 20 * 86_400)
    #expect(alert.isOpen)

    await harness.run(sources: [], advancingBy: 2 * 86_400)
    #expect(!alert.isOpen)
}

// MARK: - Dedupe

@MainActor
@Test func discoveryDedupeFiltersSearchPostingThatRepeatsABoardPosting() async throws {
    let harness = try SearchHarness()
    let source = StubSearchSource(id: "remotive")
    source.respond([source.posting("s1", company: "Acme, Inc.", title: "iOS Engineer!")])
    harness.boardClient.respond([boardPosting("b1")])

    let summary = await harness.run(
        sources: [source],
        boards: [WatchedBoard(reference: acmeBoard, companyID: acmeCompanyID, companyName: "Acme")]
    )

    let board = try harness.job("lever:acme:b1")
    let search = try harness.job("search:remotive:s1")
    #expect(board.state == .new)
    #expect(board.duplicateOfSourceKey == nil)
    #expect(board.companyName == "Acme")
    #expect(search.state == .filtered)
    #expect(search.duplicateOfSourceKey == "lever:acme:b1")
    #expect(summary.newCount == 1)

    // A run that skips the board still recognises the repeat.
    await harness.run(sources: [source], lastFetchedAt: [:])
    #expect(try harness.job("search:remotive:s1").state == .filtered)
}

@MainActor
@Test func discoveryDedupeKeepsTheOlderOfTwoSearchPostings() async throws {
    let harness = try SearchHarness()
    let remotive = StubSearchSource(id: "remotive")
    let remoteOK = StubSearchSource(id: "remoteok")
    remotive.respond([remotive.posting("r1")])
    await harness.run(sources: [remotive])

    remoteOK.respond([remoteOK.posting("k1", company: "ACME")])
    await harness.run(sources: [remotive, remoteOK], lastFetchedAt: [remotive.id: harness.now])

    #expect(try harness.job("search:remotive:r1").state == .new)
    #expect(try harness.job("search:remotive:r1").duplicateOfSourceKey == nil)
    #expect(try harness.job("search:remoteok:k1").state == .filtered)
    #expect(try harness.job("search:remoteok:k1").duplicateOfSourceKey == "search:remotive:r1")
}

@MainActor
@Test func discoveryDedupeNeverHidesABoardPosting() async throws {
    let harness = try SearchHarness()
    let source = StubSearchSource(id: "remotive")
    source.respond([source.posting("s1")])
    await harness.run(sources: [source])
    #expect(try harness.job("search:remotive:s1").state == .new)

    harness.boardClient.respond([boardPosting("b1"), boardPosting("b2")])
    await harness.run(
        sources: [source],
        boards: [WatchedBoard(reference: acmeBoard, companyID: acmeCompanyID, companyName: "Acme")]
    )

    #expect(try harness.job("lever:acme:b1").state == .new)
    #expect(try harness.job("lever:acme:b2").state == .new)
    #expect(try harness.job("lever:acme:b1").duplicateOfSourceKey == nil)
    #expect(try harness.job("lever:acme:b2").duplicateOfSourceKey == nil)
    #expect(try harness.job("search:remotive:s1").state == .filtered)
    #expect(try harness.job("search:remotive:s1").duplicateOfSourceKey == "lever:acme:b1")
}

@Test func discoveryDedupeKeyNormalizesCompanyAndTitle() {
    #expect(DiscoveryDedupe.key(companyName: "Acme Technologies, Inc.", title: "Senior iOS Engineer (Remote)")
        == DiscoveryDedupe.key(companyName: "acme", title: "senior ios engineer remote"))
    #expect(DiscoveryDedupe.key(companyName: nil, title: "iOS Engineer") == nil)
    #expect(DiscoveryDedupe.key(companyName: "Inc.", title: "iOS Engineer") == nil)
}

// MARK: - Sources in a run

@MainActor
@Test func discoverySearchSourceRespectsItsMinimumInterval() async throws {
    let harness = try SearchHarness()
    let source = StubSearchSource(id: "remotive", minimumInterval: 6 * 3_600)
    source.respond([source.posting("s1")])

    let throttled = await harness.run(sources: [source], lastFetchedAt: [source.id: harness.now.addingTimeInterval(-3_600)], advancingBy: 0)
    #expect(source.fetchCount == 0)
    #expect(throttled.throttledSearchSourceIDs == [source.id])
    #expect(throttled.fetchedSearchSourceIDs.isEmpty)
    #expect(try harness.jobs().isEmpty)

    let due = await harness.run(sources: [source], lastFetchedAt: [source.id: harness.now.addingTimeInterval(-6 * 3_600)], advancingBy: 0)
    #expect(source.fetchCount == 1)
    #expect(due.fetchedSearchSourceIDs == [source.id])
    #expect(due.throttledSearchSourceIDs.isEmpty)
    #expect(due.newCount == 1)
}

@Test func discoverySearchSourcesRecordsLastFetchPerSource() throws {
    let suiteName = "DiscoverySearchSourcesTests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let first = Date(timeIntervalSince1970: 1_790_000_000)

    DiscoverySearchSources.recordFetches(["remotive"], at: first, in: defaults)
    DiscoverySearchSources.recordFetches(["remoteok"], at: first.addingTimeInterval(60), in: defaults)

    #expect(DiscoverySearchSources.lastFetchDates(in: defaults) == ["remotive": first, "remoteok": first.addingTimeInterval(60)])
}

@Test func discoverySourceTogglesSyncButLastFetchStaysOnDevice() {
    let syncable = Constants.Sync.syncableUserDefaultsKeys
    #expect(syncable.contains(Constants.UserDefaultsKeys.discoveryRemotiveEnabled))
    #expect(syncable.contains(Constants.UserDefaultsKeys.discoveryRemoteOKEnabled))
    #expect(!syncable.contains(Constants.UserDefaultsKeys.discoverySearchSourceLastFetchAt))
}

@MainActor
@Test func discoverySearchSourceFailureDoesNotAffectOtherSourcesOrBoards() async throws {
    let harness = try SearchHarness()
    let failing = StubSearchSource(id: "remotive")
    failing.fail(JobBoardFetchError.server(status: 503))
    let working = StubSearchSource(id: "remoteok")
    working.respond([working.posting("k1", company: "Globex")])
    harness.boardClient.respond([boardPosting("b1")])

    let summary = await harness.run(
        sources: [failing, working],
        boards: [WatchedBoard(reference: acmeBoard, companyID: acmeCompanyID, companyName: "Acme")]
    )

    #expect(summary.searchSourceErrors == ["remotive": "Remotive: The job board returned HTTP 503."])
    #expect(summary.fetchedSearchSourceIDs == ["remoteok"])
    #expect(summary.succeededBoardCount == 1)
    #expect(try harness.jobs().map(\.sourceKey) == ["lever:acme:b1", "search:remoteok:k1"])
    let search = try harness.job("search:remoteok:k1")
    #expect(search.origin == .search)
    #expect(search.sourceName == "Remoteok")
    #expect(search.state == .new)
    #expect(search.payload?.origin == .search)
}

// MARK: - Saved detection

@Test func discoveryURLCanonicalizationTable() {
    let cases: [(String, String?)] = [
        ("https://www.linkedin.com/jobs/view/4011223344/?trackingId=abc&refId=xyz", "https://linkedin.com/jobs/view/4011223344"),
        ("https://www.linkedin.com/comm/jobs/view/4011223344?utm_source=alert", "https://linkedin.com/jobs/view/4011223344"),
        ("https://in.linkedin.com/jobs/view/senior-ios-engineer-at-acme-4011223344", "https://linkedin.com/jobs/view/4011223344"),
        ("https://www.linkedin.com/jobs/collections/recommended/?currentJobId=4011223344", "https://linkedin.com/jobs/view/4011223344"),
        ("https://in.indeed.com/rc/clk?jk=a1b2c3d4&from=alert&tk=1h", "https://indeed.com/viewjob?jk=a1b2c3d4"),
        ("https://www.indeed.com/viewjob?jk=a1b2c3d4", "https://indeed.com/viewjob?jk=a1b2c3d4"),
        ("https://www.naukri.com/job-listings-ios-developer-acme-bengaluru-3-to-5-years-250926001234?src=jobsearchDesk&sid=1", "https://naukri.com/job-listings-ios-developer-acme-bengaluru-3-to-5-years-250926001234"),
        ("https://jobs.lever.co/acme/abc-123/?lever-source=LinkedIn&utm_medium=social", "https://jobs.lever.co/acme/abc-123"),
        ("https://boards.greenhouse.io/acme/jobs/42?gh_src=abc&gh_jid=42#app", "https://boards.greenhouse.io/acme/jobs/42?gh_jid=42"),
        ("HTTP://RemoteOK.com/remote-jobs/remote-ios-1137434", "https://remoteok.com/remote-jobs/remote-ios-1137434"),
        ("mailto:jobs@acme.com", nil),
        ("not a url", nil),
        ("", nil)
    ]
    for (input, expected) in cases {
        #expect(DiscoveryURLCanonicalizer.canonical(input) == expected, "\(input)")
    }
}

@Test func discoveryInboxHidesPostingsSavedByCanonicalURLAndKeepsUnwatchedSearchPostings() {
    let source = StubSearchSource(id: "remotive")
    let captured = DiscoveredJob(payload: alertPayload("4011223344"))
    let search = DiscoveredJob(payload: source.posting("s1"))
    let board = DiscoveredJob(payload: boardPosting("b1"))
    let saved = Set(["https://www.linkedin.com/comm/jobs/view/4011223344/?trk=eml"].compactMap(DiscoveryURLCanonicalizer.canonical))

    let visible = DiscoveryInbox.visibleJobs(
        [captured, search, board],
        savedSourceKeys: [],
        savedCanonicalURLs: saved,
        watchedBoardKeys: []
    )

    #expect(visible.map(\.sourceKey) == ["search:remotive:s1"])
}
