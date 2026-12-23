import Foundation

/// Tries a provider's saved keys in order, moving on only when the failure looks like the key's.
public enum APIKeyWaterfall {
    /// `keys` must not be empty.
    @MainActor
    public static func run<T>(keys: [String], operation: (String) async throws -> T) async throws -> T {
        for key in keys.dropLast() {
            do {
                return try await operation(key)
            } catch {
                guard shouldFallbackToNextKey(after: error) else { throw error }
            }
        }
        return try await operation(keys.last ?? "")
    }

    private static func shouldFallbackToNextKey(after error: Error) -> Bool {
        guard let aiError = error as? AIServiceError else {
            return false
        }

        switch aiError {
        case .unauthorized, .rateLimited, .noAnswer(_, .busy):
            return true
        case .apiError(let message):
            return isLikelyAPIKeyFailure(message)
        default:
            return false
        }
    }

    private static func isLikelyAPIKeyFailure(_ message: String) -> Bool {
        let lowered = message.lowercased()
        let indicators = [
            "invalid api key",
            "incorrect api key",
            "unauthorized",
            "forbidden",
            "quota",
            "rate limit",
            "insufficient",
            "billing",
            "credit",
            "permission denied",
            "authentication"
        ]
        return indicators.contains(where: lowered.contains)
    }
}
