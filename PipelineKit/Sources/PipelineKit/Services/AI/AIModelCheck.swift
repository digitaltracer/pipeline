import Foundation

/// Finds out what a model can do by giving it a small task, so nothing is assumed from its name or its maker.
public enum AIModelCheck {
    public enum Search: Equatable, Sendable {
        case works
        /// It can't, in the service's words or ours.
        case fails(String)
    }

    /// One short reply. Throws what went wrong.
    public static func answer(route: AIRoute) async throws -> AIUsageMetrics? {
        try await AIRouteRunner.run([route]) { route in
            try await AICompletionClient.completeWithUsage(
                provider: route.provider, apiKey: route.apiKey, model: route.model,
                systemPrompt: "Reply with one word.", userPrompt: "Reply with the word ready.", maxTokens: 50
            ).usage
        }
    }

    /// One short web search, which has to come back with sources. Throws when no verdict is possible, such as a refused
    /// key or a service that is down.
    public static func search(route: AIRoute) async throws -> (result: Search, usage: AIUsageMetrics?) {
        do {
            let answer = try await AIRouteRunner.run([route]) { route in
                try await AICompletionClient.groundedWebSearch(
                    provider: route.provider, apiKey: route.apiKey, model: route.model,
                    query: "Search the web for the latest stable release of the Swift programming language. Reply with the version in one short sentence and cite the page.",
                    maxTokens: 300
                )
            }
            return (answer.citations.isEmpty ? .fails("It answered without searching.") : .works, answer.usage)
        } catch AIServiceError.apiError(let message) where !AIRouteRunner.isLikelyKeyFailure(message) {
            return (.fails(message == "HTTP 404" ? "The address has nothing that answers a search." : message), nil)
        } catch AIServiceError.invalidResponse {
            return (.fails("Its reply to a search couldn't be read."), nil)
        }
    }
}
