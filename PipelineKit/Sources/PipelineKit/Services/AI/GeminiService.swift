import Foundation

public final class GeminiService: AIServiceProtocol {
    private let apiKey: String
    private let contentProvider: WebContentProvider
    private let baseURL = "https://generativelanguage.googleapis.com/v1beta/models"

    public init(apiKey: String, contentProvider: WebContentProvider = BasicWebContentProvider(serviceName: "GeminiService")) {
        self.apiKey = apiKey
        self.contentProvider = contentProvider
    }

    public func parseJobPosting(from url: String, model: String) async throws -> ParsedJobData {
        try await parseJobPosting(input: .url(url), model: model)
    }

    public func parseJobPosting(input: JobParseInput, model: String) async throws -> ParsedJobData {
        AIParseDebugLogger.info(
            "GeminiService: parse start url=\(AIParseDebugLogger.summarizedURL(input.displayURL)) model=\(model)."
        )

        let webContent = try await webContent(for: input)
        AIParseDebugLogger.info("GeminiService: prepared webpage text (\(webContent.count) chars).")

        guard !webContent.isEmpty else {
            AIParseDebugLogger.warning("GeminiService: webpage content is empty after HTML stripping.")
            throw AIServiceError.parsingError("Fetched page content was empty.")
        }

        let prompt = "\(AIServicePrompts.jobParsingPrompt)\n\n\(AIServicePrompts.jobParsingUserPrompt(webContent: webContent))"

        let requestBody: [String: Any] = [
            "contents": [
                [
                    "parts": userMessageParts(text: prompt, input: input)
                ]
            ],
            "generationConfig": [
                "temperature": 0.1,
                "maxOutputTokens": 2000,
                "responseMimeType": "application/json"
            ]
        ]

        guard let requestURL = URL(string: "\(baseURL)/\(model):generateContent") else {
            throw AIServiceError.invalidURL
        }

        var request = URLRequest(url: requestURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.httpBody = try JSONSerialization.data(withJSONObject: requestBody)

        let data = try await AIRequestRetry.withRetry {
            try await AIHTTPClient.send(request, serviceName: "GeminiService")
        }

        let jsonObject: Any
        do {
            jsonObject = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw AIServiceError.parsingError("Unable to decode Gemini response.")
        }

        guard let json = jsonObject as? [String: Any],
              let candidates = json["candidates"] as? [[String: Any]],
              !candidates.isEmpty else {
            AIParseDebugLogger.error("GeminiService: response JSON missing expected fields.")
            throw AIServiceError.invalidResponse
        }
        let usage = json["usageMetadata"] as? [String: Any]
        let usageMetrics = AIUsageMetrics(
            promptTokens: intValue(usage?["promptTokenCount"]),
            completionTokens: intValue(usage?["candidatesTokenCount"]),
            totalTokens: intValue(usage?["totalTokenCount"])
        )

        var parseError: Error?

        for (index, candidate) in candidates.enumerated() {
            guard let content = candidate["content"] as? [String: Any],
                  let parts = content["parts"] as? [[String: Any]] else {
                continue
            }

            let text = parts
                .compactMap { $0["text"] as? String }
                .joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            guard !text.isEmpty else { continue }

            AIParseDebugLogger.info(
                "GeminiService: candidate \(index + 1) output chars=\(text.count)."
            )

            do {
                var parsed = try AIResponseParser.parseJobData(
                    from: text,
                    sourceText: webContent,
                    hasAttachments: input.hasMultimodalAttachments
                )
                parsed.usage = usageMetrics
                return parsed
            } catch {
                parseError = error
                AIParseDebugLogger.warning(
                    "GeminiService: candidate \(index + 1) failed to parse; trying next candidate if available."
                )
            }
        }

        if let parseError {
            throw parseError
        }

        AIParseDebugLogger.error("GeminiService: no candidate contained parseable text output.")
        throw AIServiceError.invalidResponse
    }

    private func webContent(for input: JobParseInput) async throws -> String {
        switch input {
        case .url(let url):
            return try await contentProvider.fetchText(from: url)
        case .capturedPage(let page):
            let text = page.parseText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else {
                throw AIServiceError.parsingError("Captured browser content was empty.")
            }
            return String(text.prefix(Constants.Limits.webContentMaxLength))
        }
    }

    private func userMessageParts(text: String, input: JobParseInput) -> [[String: Any]] {
        var parts: [[String: Any]] = [["text": text]]
        guard case .capturedPage(let page) = input else {
            return parts
        }

        for attachment in page.attachments where attachment.multimodalKind != nil {
            parts.append([
                "inlineData": [
                    "mimeType": attachment.resolvedMediaType,
                    "data": attachment.base64Data
                ]
            ])
            AIParseDebugLogger.info(
                "GeminiService: attaching inlineData (\(attachment.resolvedMediaType)) for \(attachment.filename)."
            )
        }
        return parts
    }

    private func intValue(_ value: Any?) -> Int? {
        if let intValue = value as? Int {
            return intValue
        }
        if let number = value as? NSNumber {
            return number.intValue
        }
        if let text = value as? String, let intValue = Int(text) {
            return intValue
        }
        return nil
    }
}
