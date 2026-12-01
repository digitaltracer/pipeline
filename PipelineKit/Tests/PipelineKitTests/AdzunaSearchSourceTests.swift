import Foundation
import SwiftData
import Testing
@testable import PipelineKit

private final class AdzunaStub: @unchecked Sendable {
    typealias Responder = (URLComponents) -> (status: Int, body: String)

    private let lock = NSLock()
    private let responder: Responder
    private var requested: [URLComponents] = []

    init(_ responder: @escaping Responder) {
        self.responder = responder
    }

    var requests: [URLComponents] {
        lock.withLock { requested }
    }

    var transport: JobBoardTransport {
        { [self] request in
            let url = try #require(request.url)
            let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
            lock.withLock { requested.append(components) }
            let (status, body) = responder(components)
            let response = try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
            return (Data(body.utf8), response)
        }
    }
}

private extension URLComponents {
    func value(_ name: String) -> String? {
        queryItems?.first { $0.name == name }?.value
    }
}

private let credentials = AdzunaCredentials(appID: "app-123", appKey: "key-456")

private let adzunaFixture = """
{
  "__CLASS__": "Adzuna::API::Response::JobSearchResults",
  "count": 3,
  "mean": 1500000,
  "results": [
    {
      "__CLASS__": "Adzuna::API::Response::Job",
      "id": "4012345678",
      "title": "Senior <strong>iOS</strong> Engineer",
      "description": "We are looking for a <strong>Swift</strong> developer to build our banking app &amp; more…",
      "created": "2026-09-20T10:15:42Z",
      "redirect_url": "https://www.adzuna.in/land/ad/4012345678?se=abc&v=def",
      "company": {"__CLASS__": "Adzuna::API::Response::Company", "display_name": "Globex Payments"},
      "location": {"__CLASS__": "Adzuna::API::Response::Location", "display_name": "Bengaluru, Karnataka", "area": ["India", "Karnataka", "Bengaluru"]},
      "salary_min": 1200000,
      "salary_max": 1800000,
      "salary_is_predicted": "0",
      "contract_time": "full_time",
      "category": {"__CLASS__": "Adzuna::API::Response::Category", "label": "IT Jobs", "tag": "it-jobs"}
    },
    {
      "id": 4012345679,
      "title": "iOS Developer",
      "description": "Join our mobile team.",
      "created": "2026-09-19T08:00:00Z",
      "redirect_url": "https://www.adzuna.in/land/ad/4012345679",
      "company": {"display_name": "Initech"},
      "location": {"display_name": "India"},
      "salary_min": 900000,
      "salary_max": 900000,
      "salary_is_predicted": "1"
    },
    {
      "id": "4012345680",
      "description": "Missing title and link."
    }
  ]
}
"""

private func fullPage(for components: URLComponents) -> String {
    let what = components.value("what") ?? ""
    let page = components.path.split(separator: "/").last.map(String.init) ?? "1"
    let jobs = (0..<AdzunaSearchSource.resultsPerPage).map { index in
        #"{"id": "\#(what)-\#(page)-\#(index)", "title": "\#(what)", "redirect_url": "https://www.adzuna.co.uk/land/ad/\#(index)"}"#
    }
    return #"{"results": [\#(jobs.joined(separator: ","))]}"#
}

// MARK: - Parsing

@Test func adzunaParsesFixtureAndBuildsRequest() async throws {
    let stub = AdzunaStub { _ in (200, adzunaFixture) }
    let source = AdzunaSearchSource(credentials: credentials, countryCode: "IN")
    let profile = DiscoverySearchProfile(targetTitles: ["iOS Engineer"])
    let preferences = JobMatchPreferences(preferredLocations: ["Remote", "Bengaluru"])

    let result = try await source.fetch(profile: profile, preferences: preferences, transport: stub.transport)

    let request = try #require(stub.requests.first)
    #expect(stub.requests.count == 1)
    #expect(request.host == "api.adzuna.com")
    #expect(request.path == "/v1/api/jobs/in/search/1")
    #expect(request.value("app_id") == "app-123")
    #expect(request.value("app_key") == "key-456")
    #expect(request.value("results_per_page") == "50")
    #expect(request.value("what") == "iOS Engineer")
    #expect(request.value("where") == "Bengaluru")
    #expect(request.value("content-type") == "application/json")

    #expect(!result.isComplete)
    #expect(result.postings.map(\.postingID) == ["4012345678", "4012345679"])

    let first = try #require(result.postings.first)
    #expect(first.origin == .search)
    #expect(first.sourceName == "Adzuna")
    #expect(first.boardKey == AdzunaSearchSource.pseudoBoardKey)
    #expect(first.sourceKey == "search:adzuna:4012345678")
    #expect(first.title == "Senior iOS Engineer")
    #expect(first.companyName == "Globex Payments")
    #expect(first.locationText == "Bengaluru, Karnataka")
    #expect(first.descriptionText == "We are looking for a Swift developer to build our banking app & more…")
    #expect(first.descriptionIsSnippet)
    #expect(first.url == "https://www.adzuna.in/land/ad/4012345678?se=abc&v=def")
    #expect(first.attributionURL == "https://www.adzuna.co.uk")
    #expect(first.postedAt == Date(timeIntervalSince1970: 1_789_899_342))
    #expect(first.compensationText == "₹1,200,000–₹1,800,000")

    // Predicted salaries are Jobsworth estimates and are left out.
    #expect(result.postings.last?.compensationText == nil)
}

@Test func adzunaUnknownCountryFallsBackToUnitedStates() async throws {
    let stub = AdzunaStub { _ in (200, #"{"results": []}"#) }
    _ = try await AdzunaSearchSource(credentials: credentials, countryCode: "xx")
        .fetch(profile: DiscoverySearchProfile(targetTitles: ["iOS Engineer"]), preferences: JobMatchPreferences(), transport: stub.transport)
    #expect(stub.requests.first?.path == "/v1/api/jobs/us/search/1")
}

// MARK: - Queries and call cap

@Test func adzunaBuildsOneQueryPerTitleForFirstPreferredPlace() {
    let profile = DiscoverySearchProfile(targetTitles: ["iOS Engineer", "ios engineer", "Mobile Developer", "Swift Developer", "Staff Engineer"])

    let queries = AdzunaSearchSource.queries(profile: profile, preferences: JobMatchPreferences(preferredLocations: ["Remote", "Pune", "Mumbai"]))
    #expect(queries == [
        .init(what: "iOS Engineer", location: "Pune"),
        .init(what: "Mobile Developer", location: "Pune"),
        .init(what: "Swift Developer", location: "Pune")
    ])

    let remoteOnly = AdzunaSearchSource.queries(profile: profile, preferences: JobMatchPreferences(allowedWorkModes: [.remote], preferredLocations: ["Pune"]))
    #expect(remoteOnly.allSatisfy { $0.location == nil })

    let noPlace = AdzunaSearchSource.queries(profile: profile, preferences: JobMatchPreferences())
    #expect(noPlace.allSatisfy { $0.location == nil })
}

@Test func adzunaNeverExceedsSixCallsAndPagesOnlyFullResults() async throws {
    let profile = DiscoverySearchProfile(targetTitles: ["iOS Engineer", "Mobile Developer", "Swift Developer", "Staff Engineer"])

    let full = AdzunaStub { (200, fullPage(for: $0)) }
    let fullResult = try await AdzunaSearchSource(credentials: credentials, countryCode: "gb")
        .fetch(profile: profile, preferences: JobMatchPreferences(), transport: full.transport)
    #expect(full.requests.count == AdzunaSearchSource.maxCallsPerRun)
    #expect(full.requests.map(\.path).filter { $0.hasSuffix("/1") }.count == 3)
    #expect(full.requests.map(\.path).filter { $0.hasSuffix("/2") }.count == 3)
    #expect(fullResult.postings.count == 6 * AdzunaSearchSource.resultsPerPage)

    let partial = AdzunaStub { _ in (200, adzunaFixture) }
    _ = try await AdzunaSearchSource(credentials: credentials, countryCode: "gb")
        .fetch(profile: profile, preferences: JobMatchPreferences(), transport: partial.transport)
    #expect(partial.requests.count == 3)
}

// MARK: - Errors

@Test func adzunaStopsForTheRunOnRateLimit() async throws {
    let profile = DiscoverySearchProfile(targetTitles: ["iOS Engineer", "Mobile Developer", "Swift Developer"])
    let secondCallLimited = AdzunaStub { components in
        components.value("what") == "iOS Engineer" ? (200, adzunaFixture) : (429, "")
    }

    let result = try await AdzunaSearchSource(credentials: credentials, countryCode: "gb")
        .fetch(profile: profile, preferences: JobMatchPreferences(), transport: secondCallLimited.transport)

    #expect(secondCallLimited.requests.count == 2)
    #expect(!result.isComplete)
    #expect(result.postings.count == 2)

    let firstCallLimited = AdzunaStub { _ in (429, "") }
    await #expect(throws: JobBoardFetchError.self) {
        try await AdzunaSearchSource(credentials: credentials, countryCode: "gb")
            .fetch(profile: profile, preferences: JobMatchPreferences(), transport: firstCallLimited.transport)
    }
    #expect(firstCallLimited.requests.count == 1)
}

@Test func adzunaReportsRejectedCredentials() async throws {
    for status in [401, 403] {
        let stub = AdzunaStub { _ in (status, "") }
        await #expect(throws: DiscoverySearchSourceError.credentialsRejected) {
            try await AdzunaSearchSource(credentials: credentials, countryCode: "gb")
                .fetch(profile: DiscoverySearchProfile(targetTitles: ["iOS Engineer"]), preferences: JobMatchPreferences(), transport: stub.transport)
        }
    }
}

@MainActor
@Test func adzunaWithoutCredentialsIsSkippedWithASettingsHint() async throws {
    let stub = AdzunaStub { _ in (200, adzunaFixture) }
    let container = try DiscoveryContainer.makeModelContainer(inMemory: true)

    let summary = await DiscoveryService.run(
        boards: [],
        profile: DiscoverySearchProfile(targetTitles: ["iOS Engineer"]),
        preferences: JobMatchPreferences(),
        savedSourceKeys: [],
        discoveryContext: container.mainContext,
        now: Date(timeIntervalSince1970: 1_790_000_000),
        clients: JobBoardClients(http: JobBoardHTTPClient(transport: stub.transport)),
        searchSources: [AdzunaSearchSource(credentials: nil, countryCode: "in")],
        searchTransport: stub.transport
    )

    #expect(stub.requests.isEmpty)
    #expect(summary.searchSourceErrors.isEmpty)
    #expect(summary.searchSourceNotices["adzuna"] == "Adzuna: Add your app ID and key in Settings > Search profile to use this source.")
    #expect(summary.fetchedSearchSourceIDs.isEmpty)
}

@Test func adzunaSettingsSyncButCredentialsNeverTouchUserDefaults() {
    let syncable = Constants.Sync.syncableUserDefaultsKeys
    #expect(syncable.contains(Constants.UserDefaultsKeys.discoveryAdzunaEnabled))
    #expect(syncable.contains(Constants.UserDefaultsKeys.discoveryAdzunaCountry))
    #expect(!syncable.contains { $0.lowercased().contains("adzuna") && ($0.lowercased().contains("key") || $0.lowercased().contains("appid")) })
    #expect(AdzunaSearchSource.supportedCountries.map(\.code).contains("in"))
    #expect(AdzunaSearchSource.supportedCountries.map(\.code).contains("us"))
    #expect(AdzunaSearchSource.supportedCountries.map(\.code).contains("gb"))
}

// MARK: - Thin descriptions

@Test func discoveryScorerStaysNeutralOnSnippetMisses() {
    let profile = DiscoverySearchProfile(targetTitles: ["iOS Engineer"], mustHaveSkills: ["Swift", "Combine"], niceToHaveSkills: ["GraphQL"])
    let now = Date(timeIntervalSince1970: 1_790_000_000)
    func payload(description: String, snippet: Bool) -> DiscoveredPostingPayload {
        DiscoveredPostingPayload(
            provider: nil, origin: .search, boardKey: "search:adzuna", postingID: "1", url: "https://adzuna.co.uk/1",
            title: "iOS Engineer", descriptionText: description, descriptionIsSnippet: snippet, postedAt: now
        )
    }

    let missSnippet = DiscoveryLocalScorer.score(payload(description: "Join our team…", snippet: true), profile: profile, now: now)
    let missFull = DiscoveryLocalScorer.score(payload(description: "Join our team…", snippet: false), profile: profile, now: now)
    let hitSnippet = DiscoveryLocalScorer.score(payload(description: "Swift, Combine and GraphQL…", snippet: true), profile: profile, now: now)
    let hitFull = DiscoveryLocalScorer.score(payload(description: "Swift, Combine and GraphQL…", snippet: false), profile: profile, now: now)

    #expect(missSnippet > missFull)
    #expect(hitSnippet == hitFull)
    #expect(hitSnippet > missSnippet)
}
