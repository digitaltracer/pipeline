// AI protocol, errors, debug logger, prompts, and response parser are now in PipelineKit.
// This file retains only the WKWebView-backed WebContentFetcher for the app target.

import Foundation
import PipelineKit

/// App-level WebContentProvider that falls back to WKWebView for blocked sites.
final class WKWebViewContentProvider: WebContentProvider {
    private let serviceName: String

    init(serviceName: String) {
        self.serviceName = serviceName
    }

    func fetchContent(from urlString: String) async throws -> WebContentFetchResult {
        guard let url = URL(string: urlString) else {
            throw AIServiceError.invalidURL
        }

        AIParseDebugLogger.info(
            "\(serviceName): fetching webpage \(AIParseDebugLogger.summarizedURL(urlString))."
        )

        if WebPageReader.shouldLoadDirectly(url) {
            return try await fetchContentWithWebView(from: url, reason: "a site that refuses plain downloads")
        }

        var request = URLRequest(url: url)
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36",
            forHTTPHeaderField: "User-Agent"
        )
        request.timeoutInterval = 30

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            AIParseDebugLogger.error(
                "\(serviceName): network error fetching webpage: \(error.localizedDescription)."
            )
            throw AIServiceError.networkError(error)
        }

        if let httpResponse = response as? HTTPURLResponse {
            AIParseDebugLogger.info(
                "\(serviceName): webpage fetch status=\(httpResponse.statusCode) bytes=\(data.count)."
            )

            let blockedStatusCodes: Set<Int> = [403, 429, 999]
            if blockedStatusCodes.contains(httpResponse.statusCode) {
                return try await fetchContentWithWebView(
                    from: url,
                    reason: "HTTP \(httpResponse.statusCode)"
                )
            }

            if !(200...299).contains(httpResponse.statusCode) {
                throw AIServiceError.apiError(
                    "Job URL returned HTTP \(httpResponse.statusCode)."
                )
            }
        }

        guard let html = String(data: data, encoding: .utf8) else {
            throw AIServiceError.parsingError("Failed to decode webpage")
        }

        let text = BasicWebContentProvider.stripHTML(html)
        AIParseDebugLogger.info(
            "\(serviceName): stripped webpage text length=\(text.count)."
        )

        if text.isEmpty {
            return try await fetchContentWithWebView(
                from: url,
                reason: "empty URLSession extraction"
            )
        }

        return WebContentFetchResult(
            text: text,
            acquisitionMethod: .urlSession,
            resolvedURLString: response.url?.absoluteString ?? url.absoluteString
        )
    }

    private func fetchContentWithWebView(
        from url: URL,
        reason: String
    ) async throws -> WebContentFetchResult {
        AIParseDebugLogger.warning(
            "\(serviceName): falling back to WKWebView extraction due to \(reason)."
        )

        let text: String
        do {
            text = try await WebPageReader.text(from: url)
        } catch WebPageReader.Failure.unreadable {
            throw AIServiceError.parsingError("The page asks for a sign-in or has no readable text.")
        } catch WebPageReader.Failure.notLoaded {
            throw AIServiceError.parsingError("The page didn't load.")
        }

        AIParseDebugLogger.info(
            "\(serviceName): WKWebView extracted text length=\(text.count)."
        )

        return WebContentFetchResult(
            text: text,
            acquisitionMethod: .wkWebView,
            resolvedURLString: url.absoluteString
        )
    }
}
