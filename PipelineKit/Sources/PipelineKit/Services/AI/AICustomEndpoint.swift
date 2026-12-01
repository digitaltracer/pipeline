import Foundation

/// Where the Custom provider sends requests: an OpenAI-compatible service at a domain the user supplies.
public enum AICustomEndpoint {
    /// Long enough for a reasoning model behind a proxy; URLRequest's default is 60 seconds.
    public static let requestTimeout: TimeInterval = 180

    /// Tests set this instead of writing to `UserDefaults`.
    nonisolated(unsafe) static var domainOverride: String?

    public static var storedDomain: String {
        domainOverride
            ?? UserDefaults.standard.string(forKey: Constants.UserDefaultsKeys.customAIProviderDomain)
            ?? ""
    }

    /// A domain is typed as a host or a path prefix, so the scheme and the `/v1` segment are filled in:
    /// `example.com/llm/` resolves to `https://example.com/llm/v1`. Plain `http://` is rejected.
    public static func normalizedBase(_ raw: String) -> String? {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }

        let lowered = value.lowercased()
        if lowered.hasPrefix("http://") {
            return nil
        }
        if !lowered.hasPrefix("https://") {
            value = "https://" + value
        }
        while value.hasSuffix("/") {
            value.removeLast()
        }

        guard let url = URL(string: value), let host = url.host, !host.isEmpty else { return nil }
        if !value.lowercased().hasSuffix("/v1") {
            value += "/v1"
        }
        return value
    }

    /// `path` starts with a slash, for example `/chat/completions`.
    public static func url(path: String, domain: String? = nil) throws -> URL {
        let raw = (domain ?? storedDomain).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else {
            throw AIServiceError.apiError("Custom provider needs a domain. Add it in Settings.")
        }
        guard let base = normalizedBase(raw), let url = URL(string: base + path) else {
            throw AIServiceError.apiError("\"\(raw)\" is not a valid https domain.")
        }
        return url
    }

    /// A catalog behind a proxy mixes chat models with image, audio and embedding ones and carries no
    /// capability field, so the non-conversational families are filtered out by name.
    public static func isLikelyChatModel(_ id: String) -> Bool {
        let lowered = id.lowercased()
        let excluded = [
            "embed", "rerank", "ocr", "asr", "tts", "riva", "guard", "retriever",
            "image", "whisper", "moderation", "audio", "video", "speech", "dall-e"
        ]
        return !excluded.contains { lowered.contains($0) }
    }
}
