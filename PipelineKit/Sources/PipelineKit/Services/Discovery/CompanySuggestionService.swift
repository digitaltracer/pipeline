import Foundation

public struct CompanySuggestion: Codable, Identifiable, Equatable, Sendable {
    public let validation: JobBoardValidation
    public let sourceURL: String
    public let suggestedAt: Date

    public init(validation: JobBoardValidation, sourceURL: String, suggestedAt: Date) {
        self.validation = validation
        self.sourceURL = sourceURL
        self.suggestedAt = suggestedAt
    }

    public var id: String { validation.reference.key }
}

public struct CompanySuggestionQuery: Equatable, Sendable {
    public let text: String
    public let domains: [String]
}

public struct CompanySuggestionRunResult: Sendable {
    public let suggestions: [CompanySuggestion]
    public let searchesUsed: Int
    public let failedSearches: Int
    /// Citations that parsed as a job board, before watched and rejected boards are excluded.
    public let boardCitationCount: Int
    public let usage: AIUsageMetrics?

    /// Searches ran but no citation pointed at a job board, which usually means the provider can't do this.
    public var foundNoBoardLinks: Bool {
        searchesUsed > failedSearches && boardCitationCount == 0
    }

    /// Stored in the usage record's text, since the ledger has no search-count field.
    public var usageNote: String {
        "Web searches: \(searchesUsed) (\(failedSearches) failed); board links: \(boardCitationCount); suggestions: \(suggestions.count)"
    }
}

public enum CompanySuggestionError: LocalizedError, Equatable {
    case noTargetTitles
    case webSearchUnsupported(AIProvider)

    public var errorDescription: String? {
        switch self {
        case .noTargetTitles:
            return "Add target titles to your Job Discovery profile to get company suggestions."
        case .webSearchUnsupported(let provider):
            return "Company suggestions aren't supported with the selected \(provider.rawValue) model, because it can't search the web."
        }
    }
}

public enum CompanySuggestionService {
    public static let defaultMaxSearches = 6
    public static let maxValidations = 12

    static let boardDomainGroups: [[String]] = [
        ["boards.greenhouse.io", "job-boards.greenhouse.io"],
        ["jobs.lever.co"],
        ["jobs.ashbyhq.com"]
    ]

    private static let systemPrompt = """
    Find current job postings that match the query on the given job boards. Cite each posting page you rely on.
    """

    /// Top target titles × each board provider, at the first preferred location or "remote", capped at `maxSearches`.
    public static func queries(
        profile: DiscoverySearchProfile,
        preferences: JobMatchPreferences,
        maxSearches: Int = defaultMaxSearches
    ) -> [CompanySuggestionQuery] {
        let titles = profile.targetTitles
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let location = preferences.normalizedPreferredLocations.first ?? "remote"

        var queries: [CompanySuggestionQuery] = []
        for title in titles {
            for domains in boardDomainGroups {
                guard queries.count < maxSearches else { return queries }
                queries.append(CompanySuggestionQuery(text: "\(title) jobs \(location)", domains: domains))
            }
        }
        return queries
    }

    public static func run(
        provider: AIProvider,
        apiKey: String,
        model: String,
        profile: DiscoverySearchProfile,
        preferences: JobMatchPreferences,
        excludedBoardKeys: Set<String>,
        maxSearches: Int = defaultMaxSearches,
        search: CompanyResearchSearchProviding = DefaultCompanyResearchSearchProvider(),
        validator: JobBoardValidator = JobBoardValidator(),
        now: Date = Date()
    ) async throws -> CompanySuggestionRunResult {
        guard AICompletionClient.supportsWebSearch(provider: provider, model: model) else {
            throw CompanySuggestionError.webSearchUnsupported(provider)
        }

        let queries = Self.queries(profile: profile, preferences: preferences, maxSearches: maxSearches)
        guard !queries.isEmpty else {
            throw CompanySuggestionError.noTargetTitles
        }

        var candidates: [(reference: JobBoardReference, sourceURL: String)] = []
        var seenKeys = excludedBoardKeys
        var boardCitationCount = 0
        var failedSearches = 0
        var lastError: Error?
        var usage: AIUsageMetrics?

        for query in queries {
            do {
                let response = try await search.groundedWebSearch(
                    provider: provider,
                    apiKey: apiKey,
                    model: model,
                    query: query.text,
                    systemPrompt: systemPrompt,
                    domains: query.domains,
                    maxTokens: 900
                )
                usage = combined(usage, response.usage)

                // Boards come only from citation URLs, never from the model's text.
                for citation in response.citations {
                    guard let reference = JobBoardURLParser.parse(citation.urlString)?.reference else { continue }
                    boardCitationCount += 1
                    guard seenKeys.insert(reference.key).inserted else { continue }
                    candidates.append((reference, citation.urlString))
                }
            } catch {
                failedSearches += 1
                lastError = error
            }
        }

        // Rethrowing when nothing worked lets the caller's API key waterfall retry with another key.
        if failedSearches == queries.count, let lastError {
            throw lastError
        }

        var suggestions: [CompanySuggestion] = []
        for candidate in candidates.prefix(maxValidations) {
            guard let validation = try? await validator.validate(candidate.reference) else { continue }
            suggestions.append(CompanySuggestion(validation: validation, sourceURL: candidate.sourceURL, suggestedAt: now))
        }

        return CompanySuggestionRunResult(
            suggestions: suggestions,
            searchesUsed: queries.count,
            failedSearches: failedSearches,
            boardCitationCount: boardCitationCount,
            usage: usage
        )
    }

    private static func combined(_ lhs: AIUsageMetrics?, _ rhs: AIUsageMetrics?) -> AIUsageMetrics? {
        guard let lhs else { return rhs }
        guard let rhs else { return lhs }
        let add = { (a: Int?, b: Int?) -> Int? in
            guard a != nil || b != nil else { return nil }
            return (a ?? 0) + (b ?? 0)
        }
        return AIUsageMetrics(
            promptTokens: add(lhs.promptTokens, rhs.promptTokens),
            completionTokens: add(lhs.completionTokens, rhs.completionTokens),
            totalTokens: add(lhs.totalTokens, rhs.totalTokens)
        )
    }
}
