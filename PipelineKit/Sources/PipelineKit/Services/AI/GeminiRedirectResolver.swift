import Foundation

/// Resolves Gemini's `vertexaisearch.cloud.google.com/grounding-api-redirect/...` citations by reading `Location` without following it.
public struct GeminiRedirectResolver: Sendable {
    public static let redirectHost = "vertexaisearch.cloud.google.com"
    public static let defaultTimeout: TimeInterval = 8
    public static let defaultMaxResolutions = 10

    public let maxResolutions: Int
    private let resolveURL: @Sendable (URL) async -> URL?

    public init(
        maxResolutions: Int = GeminiRedirectResolver.defaultMaxResolutions,
        resolve: @escaping @Sendable (URL) async -> URL?
    ) {
        self.maxResolutions = max(0, maxResolutions)
        self.resolveURL = resolve
    }

    public static let live = GeminiRedirectResolver { url in
        var request = URLRequest(url: url, timeoutInterval: defaultTimeout)
        request.httpMethod = "GET"
        guard let (_, response) = try? await URLSession.shared.data(for: request, delegate: RedirectRefusingDelegate()),
              let httpResponse = response as? HTTPURLResponse,
              (300..<400).contains(httpResponse.statusCode),
              let location = httpResponse.value(forHTTPHeaderField: "Location"),
              let resolved = URL(string: location, relativeTo: url)?.absoluteURL,
              let scheme = resolved.scheme?.lowercased(),
              scheme == "https" || scheme == "http"
        else {
            return nil
        }
        return resolved
    }

    public static func isRedirect(_ url: URL) -> Bool {
        URLHelpers.hostMatches(url.host ?? "", domain: redirectHost)
    }

    /// Resolves at most `maxResolutions` distinct redirects in parallel; anything over the cap or unresolved is absent from the result.
    func resolveAll(_ urls: [URL]) async -> [URL: URL] {
        var seen = Set<URL>()
        let capped = urls.filter { seen.insert($0).inserted }.prefix(maxResolutions)

        return await withTaskGroup(of: (URL, URL?).self) { group in
            for url in capped {
                group.addTask { (url, await resolveURL(url)) }
            }

            var resolved: [URL: URL] = [:]
            for await (original, target) in group {
                if let target {
                    resolved[original] = target
                }
            }
            return resolved
        }
    }
}

private final class RedirectRefusingDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        nil
    }
}
