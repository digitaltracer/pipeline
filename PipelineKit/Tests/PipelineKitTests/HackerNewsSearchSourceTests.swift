import Foundation
import SwiftData
import Testing
@testable import PipelineKit

private final class AlgoliaStub: @unchecked Sendable {
    private let lock = NSLock()
    private let bodiesByPath: [String: String]
    private var requested: [URL] = []

    init(_ bodiesByPath: [String: String]) {
        self.bodiesByPath = bodiesByPath
    }

    var requestedPaths: [String] {
        lock.withLock { requested.map(\.path) }
    }

    var requestedURLs: [URL] {
        lock.withLock { requested }
    }

    var transport: JobBoardTransport {
        { [self] request in
            let url = try #require(request.url)
            lock.withLock { requested.append(url) }
            let body = bodiesByPath[url.path]
            let response = try #require(HTTPURLResponse(url: url, statusCode: body == nil ? 404 : 200, httpVersion: nil, headerFields: nil))
            return (Data((body ?? "").utf8), response)
        }
    }
}

private let september = Date(timeIntervalSince1970: 1_790_000_000)

private let searchFixture = """
{
  "hits": [
    {"objectID": "49522900", "title": "Ask HN: Freelancer? Seeking freelancer? (September 2026)", "author": "whoishiring", "created_at_i": 1788274990, "story_id": 49522900},
    {"objectID": "49522896", "title": "Ask HN: Who wants to be hired? (September 2026)", "author": "whoishiring", "created_at_i": 1788274950, "story_id": 49522896},
    {"objectID": "49522897", "title": "Ask HN: Who is hiring? (September 2026)", "author": "whoishiring", "created_at_i": 1788274877, "story_id": 49522897},
    {"objectID": "49156683", "title": "Ask HN: Who is hiring? (August 2026)", "author": "whoishiring", "created_at_i": 1785769254, "story_id": 49156683}
  ],
  "nbHits": 4,
  "page": 0,
  "hitsPerPage": 20
}
"""

private let storyFixture = """
{
  "author": "whoishiring",
  "children": [
    {
      "author": "thelastofthelas",
      "children": [
        {"author": "curious", "children": [], "created_at": "2026-09-01T16:00:00.000Z", "id": 201, "parent_id": 101, "story_id": 49522897, "text": "Reply | not a posting | Remote", "type": "comment"}
      ],
      "created_at": "2026-09-01T15:01:54.000Z",
      "id": 101,
      "parent_id": 49522897,
      "story_id": 49522897,
      "text": "Modash.io | Senior Product Engineer | Remote (Europe) | Full-time | €75k–110k | <a href=\\"https:&#x2F;&#x2F;modash.io\\" rel=\\"nofollow\\">https:&#x2F;&#x2F;modash.io</a><p>Modash helps brands find creators.<p>We&#x27;re hiring.",
      "type": "comment"
    },
    {
      "author": "R_R",
      "children": [],
      "created_at": "2026-09-01T15:02:11.000Z",
      "id": 102,
      "parent_id": 49522897,
      "story_id": 49522897,
      "text": "Quill (YC W22) | Full-time | Remote, PT&#x2F;ET hours preferred | $150 - 210K USD + equity | Fullstack SWE<p>I&#x27;m a co-founder of Quill.",
      "type": "comment"
    },
    {
      "author": "eterps",
      "children": [],
      "created_at": "2026-09-01T15:03:02.000Z",
      "id": 103,
      "parent_id": 49522897,
      "story_id": 49522897,
      "text": "Open Education &#x2F; Neon | Utrecht, The Netherlands | HYBRID | Senior&#x2F;Lead Platform &amp; DevOps Engineer, Senior Frontend Engineer<p>Dutch is required.",
      "type": "comment"
    },
    {"author": null, "children": [], "created_at": "2026-09-01T15:04:00.000Z", "id": 104, "parent_id": 49522897, "story_id": 49522897, "text": null, "type": "comment"},
    {"author": "flagged", "children": [], "created_at": "2026-09-01T15:05:00.000Z", "id": 105, "parent_id": 49522897, "story_id": 49522897, "text": "[dead]", "type": "comment"},
    {"author": "chatty", "children": [], "created_at": "2026-09-01T15:06:00.000Z", "id": 106, "parent_id": 49522897, "story_id": 49522897, "text": "We are hiring iOS engineers in Berlin.<p>Email me.", "type": "comment"},
    {"author": "acme", "children": [], "created_at": "2026-09-01T15:07:00.000Z", "id": 107, "parent_id": 49522897, "story_id": 49522897, "text": "Acme Corp | Rust Wizard | Berlin | ONSITE", "type": "comment"}
  ],
  "created_at": "2026-09-01T15:01:17.000Z",
  "created_at_i": 1788274877,
  "id": 49522897,
  "options": [],
  "parent_id": null,
  "points": 420,
  "story_id": 49522897,
  "text": "Please state the location and include REMOTE for remote work.",
  "title": "Ask HN: Who is hiring? (September 2026)",
  "type": "story",
  "url": null
}
"""

private func makeDefaults() throws -> (UserDefaults, String) {
    let suiteName = "HackerNewsSearchSourceTests-\(UUID().uuidString)"
    return (try #require(UserDefaults(suiteName: suiteName)), suiteName)
}

private func source(_ defaults: UserDefaults, now: Date = september) -> HackerNewsSearchSource {
    HackerNewsSearchSource(defaults: defaults, now: { now })
}

private let profile = DiscoverySearchProfile(targetTitles: ["Frontend Engineer"])

// MARK: - Thread lookup

@Test func hackerNewsFindsLatestWhoIsHiringThreadAndParsesTopLevelComments() async throws {
    let (defaults, suite) = try makeDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let stub = AlgoliaStub([
        "/api/v1/search_by_date": searchFixture,
        "/api/v1/items/49522897": storyFixture
    ])

    let result = try await source(defaults).fetch(profile: profile, preferences: JobMatchPreferences(), transport: stub.transport)

    let searchURL = try #require(stub.requestedURLs.first)
    #expect(searchURL.host == "hn.algolia.com")
    #expect(searchURL.query == "tags=story,author_whoishiring&hitsPerPage=20")
    #expect(stub.requestedPaths == ["/api/v1/search_by_date", "/api/v1/items/49522897"])

    #expect(result.isComplete)
    #expect(result.skippedCount == 3)
    #expect(result.postings.map(\.postingID) == ["101", "102", "103", "107"])

    let modash = try #require(result.postings.first)
    #expect(modash.origin == .search)
    #expect(modash.sourceName == "Hacker News")
    #expect(modash.sourceKey == "search:hn:101")
    #expect(modash.url == "https://news.ycombinator.com/item?id=101")
    #expect(modash.attributionURL == modash.url)
    #expect(modash.companyName == "Modash.io")
    #expect(modash.title == "Senior Product Engineer")
    #expect(modash.locationText == "Remote (Europe)")
    #expect(modash.compensationText == "€75k–110k")
    #expect(modash.postedAt == Date(timeIntervalSince1970: 1_788_274_914))
    #expect(modash.descriptionText.hasPrefix("Modash.io | Senior Product Engineer"))
    #expect(modash.descriptionText.contains("https://modash.io\n\nModash helps brands find creators.\n\nWe're hiring."))

    #expect(defaults.data(forKey: Constants.UserDefaultsKeys.discoveryHackerNewsStory) != nil)
}

@Test func hackerNewsParsesVariedFirstLineFormats() async throws {
    let (defaults, suite) = try makeDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let stub = AlgoliaStub(["/api/v1/search_by_date": searchFixture, "/api/v1/items/49522897": storyFixture])

    let postings = try await source(defaults).fetch(profile: profile, preferences: JobMatchPreferences(), transport: stub.transport).postings
    let byID = Dictionary(uniqueKeysWithValues: postings.map { ($0.postingID, $0) })

    let quill = try #require(byID["102"])
    #expect(quill.companyName == "Quill")
    #expect(quill.title == "Fullstack SWE")
    #expect(quill.locationText == "Remote, PT/ET hours preferred")
    #expect(quill.compensationText == "$150 - 210K USD + equity")

    let neon = try #require(byID["103"])
    #expect(neon.companyName == "Open Education / Neon")
    #expect(neon.title == "Senior/Lead Platform & DevOps Engineer, Senior Frontend Engineer")
    #expect(neon.locationText == "Utrecht, The Netherlands, HYBRID")

    // No role words: still kept, with the first unclassified segment as the title.
    let acme = try #require(byID["107"])
    #expect(acme.title == "Rust Wizard")
    #expect(acme.locationText == "Berlin, ONSITE")
}

@Test func hackerNewsPrefersSegmentMatchingTargetTitles() throws {
    let html = "Acme | Staff Wizard | Rust Engineer | Remote"

    let neutral = try #require(HackerNewsPostingParser.posting(commentID: 1, html: html, postedAt: nil, profile: DiscoverySearchProfile(), sourceName: "Hacker News", boardKey: "search:hn"))
    let hinted = try #require(HackerNewsPostingParser.posting(commentID: 1, html: html, postedAt: nil, profile: DiscoverySearchProfile(targetTitles: ["Rust Engineer"]), sourceName: "Hacker News", boardKey: "search:hn"))

    #expect(neutral.title == "Staff Wizard")
    #expect(hinted.title == "Rust Engineer")
}

@Test func hackerNewsKeepsPostingWhenNoSegmentLooksLikeARole() throws {
    let posting = try #require(HackerNewsPostingParser.posting(
        commentID: 9, html: "Globex | Berlin | ONSITE | https://globex.com", postedAt: nil,
        profile: DiscoverySearchProfile(), sourceName: "Hacker News", boardKey: "search:hn"
    ))
    #expect(posting.title == HackerNewsPostingParser.fallbackTitle)
    #expect(posting.companyName == "Globex")
    #expect(HackerNewsPostingParser.posting(commentID: 10, html: "No separators here<p>Acme | later line", postedAt: nil, profile: DiscoverySearchProfile(), sourceName: "Hacker News", boardKey: "search:hn") == nil)
}

@Test func hackerNewsReusesCachedStoryWithinTheMonthAndLooksUpAgainOnRollover() async throws {
    let (defaults, suite) = try makeDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let august = HackerNewsSearchSource.CachedStory(storyID: 49156683, postedAt: Date(timeIntervalSince1970: 1_785_769_254))
    defaults.set(try JSONEncoder().encode(august), forKey: Constants.UserDefaultsKeys.discoveryHackerNewsStory)
    let stub = AlgoliaStub([
        "/api/v1/search_by_date": searchFixture,
        "/api/v1/items/49156683": #"{"children": [], "id": 49156683, "type": "story"}"#,
        "/api/v1/items/49522897": storyFixture
    ])

    // Within August the cached story is used without a search.
    _ = try await source(defaults, now: Date(timeIntervalSince1970: 1_786_000_000)).fetch(profile: profile, preferences: JobMatchPreferences(), transport: stub.transport)
    #expect(stub.requestedPaths == ["/api/v1/items/49156683"])

    // In September the new thread is looked up and cached.
    _ = try await source(defaults).fetch(profile: profile, preferences: JobMatchPreferences(), transport: stub.transport)
    #expect(Array(stub.requestedPaths.suffix(2)) == ["/api/v1/search_by_date", "/api/v1/items/49522897"])
    #expect(source(defaults).cachedStory()?.storyID == 49522897)

    _ = try await source(defaults).fetch(profile: profile, preferences: JobMatchPreferences(), transport: stub.transport)
    #expect(stub.requestedPaths.last == "/api/v1/items/49522897")
    #expect(stub.requestedPaths.filter { $0 == "/api/v1/search_by_date" }.count == 1)
}

@Test func hackerNewsIgnoresOtherWhoIsHiringAccountThreads() async throws {
    let (defaults, suite) = try makeDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let onlyOthers = """
    {"hits": [
      {"objectID": "49522896", "title": "Ask HN: Who wants to be hired? (September 2026)", "created_at_i": 1788274950},
      {"objectID": "49522900", "title": "Ask HN: Freelancer? Seeking freelancer? (September 2026)", "created_at_i": 1788274990}
    ]}
    """
    let stub = AlgoliaStub(["/api/v1/search_by_date": onlyOthers])

    await #expect(throws: DiscoverySearchSourceError.noHiringThread) {
        try await source(defaults).fetch(profile: profile, preferences: JobMatchPreferences(), transport: stub.transport)
    }
    #expect(source(defaults).cachedStory() == nil)
}

@Test func hackerNewsWithoutTargetTitleFailsWithoutFetching() async throws {
    let (defaults, suite) = try makeDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let stub = AlgoliaStub(["/api/v1/search_by_date": searchFixture])

    await #expect(throws: DiscoverySearchSourceError.missingTargetTitle) {
        try await source(defaults).fetch(profile: DiscoverySearchProfile(), preferences: JobMatchPreferences(), transport: stub.transport)
    }
    #expect(stub.requestedURLs.isEmpty)
}

@Test func hackerNewsClientAcceptsResponsesAboveTheDefaultCap() async throws {
    let (defaults, suite) = try makeDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let filler = String(repeating: "a", count: JobBoardHTTPClient.defaultMaxResponseBytes + 1_000_000)
    let bigStory = """
    {"children": [
      {"author": "acme", "id": 1, "type": "comment", "created_at": "2026-09-01T15:00:00.000Z", "text": "Acme | Frontend Engineer | Remote", "children": [
        {"author": "chatty", "id": 2, "type": "comment", "text": "\(filler)", "children": []}
      ]}
    ], "id": 49522897, "type": "story"}
    """
    let stub = AlgoliaStub(["/api/v1/search_by_date": searchFixture, "/api/v1/items/49522897": bigStory])

    let result = try await source(defaults).fetch(profile: profile, preferences: JobMatchPreferences(), transport: stub.transport)

    #expect(HackerNewsSearchSource.maxResponseBytes == 24 * 1024 * 1024)
    #expect(DiscoverySearchSources.transportMaxResponseBytes >= HackerNewsSearchSource.maxResponseBytes)
    #expect(result.postings.map(\.postingID) == ["1"])

    // Other sources keep the default cap.
    let remotiveBody = #"{"jobs": [], "filler": ""# + filler + #""}"#
    let remotiveError = await #expect(throws: JobBoardFetchError.self) {
        try await RemotiveSearchSource().fetch(profile: profile, preferences: JobMatchPreferences(), transport: { request in
            (Data(remotiveBody.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        })
    }
    guard case .responseTooLarge? = remotiveError else {
        Issue.record("Expected responseTooLarge, got \(String(describing: remotiveError))")
        return
    }
}

@Test func hackerNewsSameMonthUsesUTC() {
    let lastSecondOfAugust = Date(timeIntervalSince1970: 1_788_220_799)
    #expect(HackerNewsSearchSource.isSameMonth(lastSecondOfAugust, Date(timeIntervalSince1970: 1_785_769_254)))
    #expect(!HackerNewsSearchSource.isSameMonth(lastSecondOfAugust, lastSecondOfAugust.addingTimeInterval(1)))
}

// MARK: - In a discovery run

@MainActor
@Test func hackerNewsRunReportsSkipsAndHonoursDailyCadence() async throws {
    let (defaults, suite) = try makeDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let stub = AlgoliaStub(["/api/v1/search_by_date": searchFixture, "/api/v1/items/49522897": storyFixture])
    let container = try DiscoveryContainer.makeModelContainer(inMemory: true)
    let hn = source(defaults)
    let clients = JobBoardClients(http: JobBoardHTTPClient(transport: stub.transport))

    func run(lastFetchedAt: [String: Date]) async -> DiscoveryRunSummary {
        await DiscoveryService.run(
            boards: [],
            profile: profile,
            preferences: JobMatchPreferences(),
            savedSourceKeys: [],
            discoveryContext: container.mainContext,
            now: september,
            clients: clients,
            searchSources: [hn],
            searchLastFetchedAt: lastFetchedAt,
            searchTransport: stub.transport
        )
    }

    let summary = await run(lastFetchedAt: [:])
    #expect(summary.fetchedSearchSourceIDs == ["hn"])
    #expect(summary.searchSourceSkippedCounts == ["hn": 3])
    let jobs = try container.mainContext.fetch(FetchDescriptor<DiscoveredJob>(sortBy: [SortDescriptor(\.sourceKey)]))
    #expect(jobs.map(\.sourceKey) == ["search:hn:101", "search:hn:102", "search:hn:103", "search:hn:107"])
    #expect(jobs.allSatisfy { $0.origin == .search && $0.sourceName == "Hacker News" })
    #expect(jobs.first { $0.postingID == "103" }?.state == .new)
    #expect(jobs.first { $0.postingID == "107" }?.state == .filtered)

    let requestsBefore = stub.requestedURLs.count
    let throttled = await run(lastFetchedAt: ["hn": september.addingTimeInterval(-23 * 3_600)])
    #expect(throttled.throttledSearchSourceIDs == ["hn"])
    #expect(stub.requestedURLs.count == requestsBefore)
}

@Test func hackerNewsToggleSyncsButStoryCacheStaysOnDevice() {
    let syncable = Constants.Sync.syncableUserDefaultsKeys
    #expect(syncable.contains(Constants.UserDefaultsKeys.discoveryHackerNewsEnabled))
    #expect(!syncable.contains(Constants.UserDefaultsKeys.discoveryHackerNewsStory))
}
