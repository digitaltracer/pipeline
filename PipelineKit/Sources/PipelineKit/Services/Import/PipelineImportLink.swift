import Foundation

public enum PipelineImportLinkError: LocalizedError, Equatable, Sendable {
    case missingData
    case tooLarge(limit: Int)
    case notBase64
    case notText

    public var errorDescription: String? {
        switch self {
        case .missingData:
            return "The link has no import in it."
        case .tooLarge(let limit):
            return "The link is too long to open. Links hold imports up to \(limit / 1024) KB; save it as a file or paste it instead."
        case .notBase64:
            return "The link's import is damaged. Ask for the link again, or paste the import instead."
        case .notText:
            return "The link's import isn't readable text. Ask for the link again, or paste the import instead."
        }
    }
}

/// `pipeline://import?d=<base64url JSON>` carries a small import; `pipeline://imports/review` opens the waiting list.
public enum PipelineImportLink {
    public static let host = "import"
    public static let dataQueryName = "d"
    /// Decoded size; larger imports go by file or paste.
    public static let maxJSONBytes = 24 * 1024
    static var maxEncodedLength: Int { (maxJSONBytes + 2) / 3 * 4 }

    public static func isImportLink(_ url: URL) -> Bool {
        url.scheme?.lowercased() == PipelineDeepLinkService.scheme && url.host?.lowercased() == host
    }

    public static func isReviewLink(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == PipelineDeepLinkService.scheme, url.host?.lowercased() == "imports" else { return false }
        return url.pathComponents.filter { $0 != "/" }.first?.lowercased() == "review"
    }

    /// The import's JSON text, checked for size before it is decoded.
    public static func json(from url: URL) throws -> String {
        let encoded = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?
            .first { $0.name == dataQueryName }?
            .value?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !encoded.isEmpty else { throw PipelineImportLinkError.missingData }
        guard encoded.count <= maxEncodedLength else { throw PipelineImportLinkError.tooLarge(limit: maxJSONBytes) }
        guard let data = decodeBase64URL(encoded) else { throw PipelineImportLinkError.notBase64 }
        guard data.count <= maxJSONBytes else { throw PipelineImportLinkError.tooLarge(limit: maxJSONBytes) }
        guard let text = String(data: data, encoding: .utf8) else { throw PipelineImportLinkError.notText }
        return text
    }

    /// Nil when the JSON is over the link limit.
    public static func url(for json: String) -> URL? {
        let data = Data(json.utf8)
        guard data.count <= maxJSONBytes else { return nil }
        var components = URLComponents()
        components.scheme = PipelineDeepLinkService.scheme
        components.host = host
        components.queryItems = [URLQueryItem(name: dataQueryName, value: encodeBase64URL(data))]
        return components.url
    }

    /// Accepts base64url with or without padding, and plain base64 too.
    static func decodeBase64URL(_ value: String) -> Data? {
        var base64 = value
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while base64.hasSuffix("=") { base64.removeLast() }
        guard base64.count % 4 != 1 else { return nil }
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        return Data(base64Encoded: base64)
    }

    static func encodeBase64URL(_ data: Data) -> String {
        var value = data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
        while value.hasSuffix("=") { value.removeLast() }
        return value
    }
}
