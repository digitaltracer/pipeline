import Foundation

/// Asks the first route, and the next one only when the failure is the key's, the model's or the service's.
public enum AIRouteRunner {
    /// Whether the model being asked was seen to search the web.
    @TaskLocal static var searchesWeb = false
    /// The saved key being used.
    @TaskLocal public static var key: AIKeyLabel?

    /// `routes` must not be empty.
    public static func run<T>(
        _ routes: [AIRoute],
        isolation: isolated (any Actor)? = #isolation,
        operation: (AIRoute) async throws -> T
    ) async throws -> T {
        for (route, next) in zip(routes, routes.dropFirst()) {
            do {
                return try await ask(route, isolation: isolation, operation: operation)
            } catch {
                guard shouldMoveOn(after: error, from: route, to: next) else { throw error }
            }
        }
        guard let last = routes.last else { throw AIServiceError.unauthorized }
        return try await ask(last, isolation: isolation, operation: operation)
    }

    private static func ask<T>(
        _ route: AIRoute,
        isolation: isolated (any Actor)?,
        operation: (AIRoute) async throws -> T
    ) async throws -> T {
        try await AICustomEndpoint.$address.withValue(route.address) {
            try await $searchesWeb.withValue(route.searchesWeb) {
                try await $key.withValue(route.key) { try await operation(route) }
            }
        }
    }

    static func shouldMoveOn(after error: Error, from route: AIRoute, to next: AIRoute) -> Bool {
        let sameService = route.provider == next.provider && route.address == next.address
        switch error as? AIServiceError {
        case .unauthorized, .rateLimited, .noAnswer(_, .busy): return true
        case .noAnswer(_, .down), .noAnswer(_, .unreachable): return !sameService
        case .modelUnavailable: return !sameService || route.model != next.model
        case .apiError(let message): return isLikelyKeyFailure(message)
        // A timed-out request may have been charged, so it isn't paid for twice.
        default: return false
        }
    }

    static func isLikelyKeyFailure(_ message: String) -> Bool {
        let lowered = message.lowercased()
        return [
            "invalid api key", "incorrect api key", "unauthorized", "forbidden", "quota", "rate limit",
            "insufficient", "billing", "credit", "permission denied", "authentication"
        ].contains(where: lowered.contains)
    }
}
