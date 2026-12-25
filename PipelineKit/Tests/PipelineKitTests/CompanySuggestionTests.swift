import Foundation
import Testing
@testable import PipelineKit

private final class StubSuggestionSearch: CompanyResearchSearchProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [CompanySuggestionQuery] = []
    let respond: @Sendable (CompanySuggestionQuery) throws -> AIWebSearchResponse

    init(respond: @escaping @Sendable (CompanySuggestionQuery) throws -> AIWebSearchResponse) {
        self.respond = respond
    }

    var queries: [CompanySuggestionQuery] {
        lock.withLock { recorded }
    }

    func groundedWebSearch(
        provider: AIProvider,
        apiKey: String,
        model: String,
        query: String,
        systemPrompt: String?,
        domains: [String],
        maxTokens: Int
    ) async throws -> AIWebSearchResponse {
        let query = CompanySuggestionQuery(text: query, domains: domains)
        lock.withLock { recorded.append(query) }
        return try respond(query)
    }
}

private struct StubValidationClient: JobBoardClient {
    let knownKeys: Set<String>

    func fetchPostings(for reference: JobBoardReference) async throws -> JobBoardFetchResult {
        guard knownKeys.contains(reference.key) else { throw JobBoardFetchError.notFound }
        let posting = DiscoveredPostingPayload(
            provider: reference.provider,
            boardKey: reference.key,
            postingID: "1",
            url: "https://example.com/1",
            title: "iOS Engineer",
            descriptionText: ""
        )
        return JobBoardFetchResult(postings: [posting], isComplete: true)
    }
}

private func validator(knownKeys: Set<String>) -> JobBoardValidator {
    let client = StubValidationClient(knownKeys: knownKeys)
    return JobBoardValidator(clients: JobBoardClients(greenhouse: client, lever: client, ashby: client))
}

private func citation(_ url: String) -> AIWebSearchCitation {
    AIWebSearchCitation(title: "Posting", urlString: url)
}

private let profile = DiscoverySearchProfile(targetTitles: ["iOS Engineer", "Mobile Engineer", "Swift Developer"])

// MARK: - Provider search fixes

@Test func webSearchCitationsUseExactHostMatching() {
    let citations = [
        citation("https://jobs.lever.co/acme/1"),
        citation("https://evil-lever.co/acme/1"),
        citation("https://jobs.lever.co.evil.io/acme/1"),
        citation("https://www.glassdoor.com/Reviews/acme"),
        citation("https://notglassdoor.com/acme")
    ]

    let lever = AICompletionClient.citations(citations, matchingAnyOf: ["jobs.lever.co"])
    #expect(lever.map(\.urlString) == ["https://jobs.lever.co/acme/1"])

    let glassdoor = AICompletionClient.citations(citations, matchingAnyOf: ["glassdoor.com"])
    #expect(glassdoor.map(\.urlString) == ["https://www.glassdoor.com/Reviews/acme"])

    #expect(AICompletionClient.citations(citations, matchingAnyOf: []).count == citations.count)
}

@Test func openAIWebSearchRequestPassesAllowedDomainsInToolFilters() throws {
    let body = AICompletionClient.openAIWebSearchRequestBody(
        model: "gpt-5",
        query: "iOS Engineer jobs remote",
        systemPrompt: nil,
        domains: ["jobs.lever.co", "jobs.ashbyhq.com"],
        maxTokens: 900
    )

    let tools = try #require(body["tools"] as? [[String: Any]])
    let filters = try #require(tools.first?["filters"] as? [String: Any])
    #expect(tools.first?["type"] as? String == "web_search")
    #expect(filters["allowed_domains"] as? [String] == ["jobs.lever.co", "jobs.ashbyhq.com"])
    #expect((body["tool_choice"] as? [String: Any])?["type"] as? String == "web_search")

    let unfiltered = AICompletionClient.openAIWebSearchRequestBody(model: "gpt-5", query: "q", systemPrompt: nil, domains: [], maxTokens: 900)
    let unfilteredTools = try #require(unfiltered["tools"] as? [[String: Any]])
    #expect(unfilteredTools.first?["filters"] == nil)
    #expect(unfiltered["tool_choice"] == nil)
}

@Test func geminiRedirectCitationsResolveToRealHostsOrDrop() async {
    let toLever = "https://vertexaisearch.cloud.google.com/grounding-api-redirect/AAA"
    let toEvil = "https://vertexaisearch.cloud.google.com/grounding-api-redirect/BBB"
    let unresolvable = "https://vertexaisearch.cloud.google.com/grounding-api-redirect/CCC"
    let resolver = GeminiRedirectResolver { url in
        switch url.absoluteString {
        case toLever: return URL(string: "https://jobs.lever.co/acme/123")
        case toEvil: return URL(string: "https://jobs.lever.co.evil.io/acme/123")
        default: return nil
        }
    }

    let result = await AICompletionClient.geminiCitations(
        [citation(toLever), citation(toEvil), citation(unresolvable), citation("https://jobs.lever.co/direct/9")],
        matchingAnyOf: ["jobs.lever.co"],
        resolver: resolver
    )

    #expect(result.map(\.urlString) == ["https://jobs.lever.co/acme/123", "https://jobs.lever.co/direct/9"])
    #expect(result.first?.sourceDomain == "jobs.lever.co")
}

@Test func geminiRedirectResolutionRespectsCapAndSkipsWithoutDomains() async {
    let first = "https://vertexaisearch.cloud.google.com/grounding-api-redirect/1"
    let second = "https://vertexaisearch.cloud.google.com/grounding-api-redirect/2"
    let resolver = GeminiRedirectResolver(maxResolutions: 1) { url in
        URL(string: "https://jobs.ashbyhq.com/acme/\(url.lastPathComponent)")
    }

    let capped = await AICompletionClient.geminiCitations(
        [citation(first), citation(second)],
        matchingAnyOf: ["jobs.ashbyhq.com"],
        resolver: resolver
    )
    #expect(capped.count == 1)

    let unfiltered = await AICompletionClient.geminiCitations([citation(first)], matchingAnyOf: [], resolver: resolver)
    #expect(unfiltered.map(\.urlString) == [first])
}

// MARK: - Suggestion service

@Test func companySuggestionQueriesRespectSearchCap() {
    let preferences = JobMatchPreferences(preferredLocations: ["Bengaluru", "Remote"])
    let queries = CompanySuggestionService.queries(profile: profile, preferences: preferences, maxSearches: 4)

    #expect(queries.count == 4)
    #expect(queries[0] == CompanySuggestionQuery(text: "iOS Engineer jobs Bengaluru", domains: ["boards.greenhouse.io", "job-boards.greenhouse.io"]))
    #expect(queries[2].domains == ["jobs.ashbyhq.com"])
    #expect(queries[3].text == "Mobile Engineer jobs Bengaluru")
    #expect(CompanySuggestionService.queries(profile: profile, preferences: JobMatchPreferences()).first?.text == "iOS Engineer jobs remote")
}

@Test func companySuggestionsComeOnlyFromValidatedCitationBoards() async throws {
    let search = StubSuggestionSearch { query in
        guard query.domains == ["jobs.ashbyhq.com"] else {
            return AIWebSearchResponse(text: "Try https://jobs.lever.co/fromtext for more.", citations: [])
        }
        return AIWebSearchResponse(
            text: "Openings at https://jobs.lever.co/alsofromtext",
            citations: [
                citation("https://jobs.ashbyhq.com/ramp/123"),
                citation("https://jobs.ashbyhq.com/ramp/456"),
                citation("https://jobs.ashbyhq.com/watched/1"),
                citation("https://jobs.ashbyhq.com/rejected/1"),
                citation("https://jobs.ashbyhq.com/gone/1"),
                citation("https://example.com/careers")
            ]
        )
    }

    let result = try await AIRouteRunner.$searchesWeb.withValue(true) { try await CompanySuggestionService.run(
        provider: .openAI,
        apiKey: "key",
        model: "gpt-5",
        profile: DiscoverySearchProfile(targetTitles: ["iOS Engineer"]),
        preferences: JobMatchPreferences(),
        excludedBoardKeys: ["ashby:watched", "ashby:rejected"],
        search: search,
        validator: validator(knownKeys: ["ashby:ramp", "ashby:watched", "ashby:rejected"])
    ) }

    #expect(search.queries.count == 3)
    #expect(result.searchesUsed == 3)
    #expect(result.suggestions.map(\.id) == ["ashby:ramp"])
    #expect(result.suggestions.first?.sourceURL == "https://jobs.ashbyhq.com/ramp/123")
    #expect(result.boardCitationCount == 5)
    #expect(!result.foundNoBoardLinks)
    #expect(result.usageNote.contains("Web searches: 3"))
}

@Test func companySuggestionsReportProviderThatFindsNoBoardLinks() async throws {
    let search = StubSuggestionSearch { _ in
        AIWebSearchResponse(text: "Here are some companies hiring iOS engineers: Acme, Globex.", citations: [])
    }

    let result = try await AIRouteRunner.$searchesWeb.withValue(true) { try await CompanySuggestionService.run(
        provider: .gemini,
        apiKey: "key",
        model: "gemini-3-pro",
        profile: DiscoverySearchProfile(targetTitles: ["iOS Engineer"]),
        preferences: JobMatchPreferences(),
        excludedBoardKeys: [],
        search: search,
        validator: validator(knownKeys: [])
    ) }

    #expect(result.suggestions.isEmpty)
    #expect(result.foundNoBoardLinks)
}

@Test func companySuggestionsRethrowWhenEverySearchFailsAndRejectMissingInputs() async {
    let failing = StubSuggestionSearch { _ in throw AIServiceError.unauthorized }

    await #expect(throws: AIServiceError.self) {
        _ = try await AIRouteRunner.$searchesWeb.withValue(true) { try await CompanySuggestionService.run(
            provider: .openAI, apiKey: "bad", model: "gpt-5",
            profile: profile, preferences: JobMatchPreferences(), excludedBoardKeys: [],
            search: failing, validator: validator(knownKeys: [])
        ) }
    }
    await #expect(throws: CompanySuggestionError.noTargetTitles) {
        _ = try await AIRouteRunner.$searchesWeb.withValue(true) { try await CompanySuggestionService.run(
            provider: .openAI, apiKey: "key", model: "gpt-5",
            profile: DiscoverySearchProfile(), preferences: JobMatchPreferences(), excludedBoardKeys: [],
            search: failing, validator: validator(knownKeys: [])
        ) }
    }
    await #expect(throws: CompanySuggestionError.webSearchUnsupported(model: "claude-haiku-5-5")) {
        _ = try await CompanySuggestionService.run(
            provider: .anthropic, apiKey: "key", model: "claude-haiku-5-5",
            profile: profile, preferences: JobMatchPreferences(), excludedBoardKeys: [],
            search: failing, validator: validator(knownKeys: [])
        )
    }
    #expect(failing.queries.count == CompanySuggestionService.defaultMaxSearches)
}

@Test func companySuggestionDeviceKeysStayOutOfSettingsSync() {
    let deviceKeys = [
        Constants.UserDefaultsKeys.companySuggestionsEnabled,
        Constants.UserDefaultsKeys.companySuggestionsLastRunAt,
        Constants.UserDefaultsKeys.companySuggestionsRejectedBoardKeys,
        Constants.UserDefaultsKeys.companySuggestionsPending,
        Constants.UserDefaultsKeys.discoveryLastRunAt
    ]
    #expect(deviceKeys.allSatisfy { !Constants.Sync.syncableUserDefaultsKeys.contains($0) })
}
