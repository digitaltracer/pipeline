import Foundation
import OSLog

// MARK: - Protocol

public protocol AIServiceProtocol {
    func parseJobPosting(from url: String, model: String) async throws -> ParsedJobData
    func parseJobPosting(input: JobParseInput, model: String) async throws -> ParsedJobData
}

public enum JobParseInput: Sendable, Equatable {
    case url(String)
    case capturedPage(JobCapturedPage)

    public var displayURL: String {
        switch self {
        case .url(let url):
            return url
        case .capturedPage(let page):
            return page.url
        }
    }

    var hasMultimodalAttachments: Bool {
        guard case .capturedPage(let page) = self else { return false }
        return page.attachments.contains { $0.multimodalKind != nil }
    }
}

public struct JobCapturedPage: Sendable, Equatable, Codable {
    public var url: String
    public var title: String
    public var company: String
    public var location: String
    public var description: String
    public var rawText: String
    public var platform: String
    public var attachments: [JobCapturedAttachment]
    public var postedAt: Date?
    public var applicationDeadline: Date?

    public init(
        url: String,
        title: String = "",
        company: String = "",
        location: String = "",
        description: String = "",
        rawText: String = "",
        platform: String = "",
        attachments: [JobCapturedAttachment] = [],
        postedAt: Date? = nil,
        applicationDeadline: Date? = nil
    ) {
        self.url = url
        self.title = title
        self.company = company
        self.location = location
        self.description = description
        self.rawText = rawText
        self.platform = platform
        self.attachments = attachments
        self.postedAt = postedAt
        self.applicationDeadline = applicationDeadline
    }

    public var parseText: String {
        [
            title.isEmpty ? nil : "Title: \(title)",
            company.isEmpty ? nil : "Company: \(company)",
            location.isEmpty ? nil : "Location: \(location)",
            description.isEmpty ? nil : "Description:\n\(description)",
            attachmentParseText.isEmpty ? nil : attachmentParseText,
            rawText.isEmpty || rawText == description ? nil : "Page text:\n\(rawText)"
        ]
            .compactMap { $0 }
            .joined(separator: "\n\n")
    }

    private var attachmentParseText: String {
        attachments
            .compactMap { attachment -> String? in
                guard let text = attachment.extractedText?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !text.isEmpty else { return nil }
                return "Attachment: \(attachment.filename)\n\(text)"
            }
            .joined(separator: "\n\n")
    }
}

public struct JobCapturedAttachment: Sendable, Equatable, Codable, Identifiable {
    public var id: UUID
    public var filename: String
    public var mimeType: String?
    public var size: Int?
    public var base64Data: String
    public var extractedText: String?

    public init(
        id: UUID = UUID(),
        filename: String,
        mimeType: String? = nil,
        size: Int? = nil,
        base64Data: String,
        extractedText: String? = nil
    ) {
        self.id = id
        self.filename = filename
        self.mimeType = mimeType
        self.size = size
        self.base64Data = base64Data
        self.extractedText = extractedText
    }

    public var decodedData: Data? {
        Data(base64Encoded: base64Data)
    }

    public enum MultimodalKind {
        case image
        case pdf
    }

    public var multimodalKind: MultimodalKind? {
        let lowerMime = (mimeType ?? "").lowercased()
        let ext = (filename as NSString).pathExtension.lowercased()
        if lowerMime.hasPrefix("image/") || ["png", "jpg", "jpeg", "gif", "webp"].contains(ext) {
            return .image
        }
        if lowerMime == "application/pdf" || ext == "pdf" {
            return .pdf
        }
        return nil
    }

    public var resolvedMediaType: String {
        if let mimeType, !mimeType.isEmpty {
            return mimeType
        }
        let ext = (filename as NSString).pathExtension.lowercased()
        switch ext {
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        case "pdf": return "application/pdf"
        default: return "application/octet-stream"
        }
    }
}

// MARK: - Errors

public enum AIServiceError: LocalizedError {
    case invalidURL
    case networkError(Error)
    case parsingError(String)
    case invalidResponse
    case apiError(String)
    case rateLimited
    case unauthorized
    case noDataExtracted
    /// The model reached its output limit before the answer was complete.
    case answerCutOff
    /// The service says it has no such model, or no longer offers it.
    case modelUnavailable(model: String, service: String)
    /// No answer came from the service, so nothing was learnt about the request.
    case noAnswer(service: String, reason: NoAnswerReason)

    public enum NoAnswerReason: Equatable, Sendable {
        /// A server error, with its status.
        case down(Int)
        case unreachable
        case busy
        /// May have been charged for all the same.
        case timedOut
    }

    /// Also how `AIRetryState.isOutage` recognises a stored message.
    static let notResponding = "isn't responding"
    static let turningAway = "is turning requests away"

    /// Whether this error is transient and the request should be retried.
    public var isRetryable: Bool {
        switch self {
        case .rateLimited:
            return true
        case .noAnswer(_, let reason):
            return reason != .timedOut
        case .networkError(let underlying):
            // Do not retry cancelled requests — the caller intentionally abandoned the work.
            if (underlying as? URLError)?.code == .cancelled {
                return false
            }
            return true
        case .apiError(let message):
            // Server errors (5xx) are retryable — check for the status code prefix
            // regardless of whether the provider returned a JSON error body.
            return message.hasPrefix("HTTP 5") || message.hasPrefix("[5")
        default:
            return false
        }
    }

    /// Whether the request failed on its way, a cancelled one included, so nothing was learnt from it.
    public var isTransient: Bool {
        switch self {
        case .networkError, .noAnswer: return true
        default: return isRetryable
        }
    }

    public var isTimeout: Bool {
        switch self {
        case .noAnswer(_, .timedOut): return true
        case .networkError(let error): return (error as? URLError)?.code == .timedOut
        default: return false
        }
    }

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Invalid URL provided"
        case .networkError(let error):
            return "Network error: \(error.localizedDescription)"
        case .parsingError(let message):
            return "Failed to parse response: \(message)"
        case .invalidResponse:
            return "Invalid response from AI service"
        case .apiError(let message):
            return "API error: \(message)"
        case .rateLimited:
            return "Rate limited. Please try again later."
        case .unauthorized:
            return "Invalid API key. Please check your settings."
        case .noDataExtracted:
            return "AI returned a response, but no job details were extracted. Try another model or verify that the job page is readable."
        case .answerCutOff:
            return "The AI model ran out of room before it finished its answer. Try again, or choose another model in Settings."
        case .modelUnavailable(let model, let service):
            return "\(model) isn't available from \(service). Choose another model in Settings › AI providers."
        case .noAnswer(let service, .down(let status)):
            return "\(service) \(Self.notResponding) (error \(status))."
        case .noAnswer(let service, .unreachable):
            return "\(service) \(Self.notResponding)."
        case .noAnswer(let service, .busy):
            return "\(service) \(Self.turningAway): too many at once, or the account is out of credit."
        case .noAnswer(let service, .timedOut):
            return "\(service) didn't answer in time."
        }
    }
}

// MARK: - Debug Logging

public enum AIParseDebugLogger {
    private static let logger = Logger(
        subsystem: Constants.App.bundleID,
        category: "AIParse"
    )

    public static func info(_ message: String) {
        #if DEBUG
        logger.info("\(message, privacy: .public)")
        #endif
    }

    public static func warning(_ message: String) {
        #if DEBUG
        logger.warning("\(message, privacy: .public)")
        #endif
    }

    public static func error(_ message: String) {
        #if DEBUG
        logger.error("\(message, privacy: .public)")
        #endif
    }

    public static func infoFullText(_ label: String, text: String, chunkSize: Int = 1200) {
        #if DEBUG
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        guard !normalized.isEmpty else {
            logger.info("\(label, privacy: .public): content redacted; length=0.")
            return
        }

        logger.info(
            "\(label, privacy: .public): content redacted; length=\(normalized.count, privacy: .public) chunkSize=\(chunkSize, privacy: .public)."
        )
        #endif
    }

    public static func preview(_ text: String, maxLength: Int = 280) -> String {
        let compact = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !compact.isEmpty else { return "<empty>" }
        return "<redacted \(min(compact.count, maxLength)) chars>"
    }

    public static func summarizedURL(_ rawURL: String) -> String {
        guard let url = URL(string: rawURL) else {
            return rawURL
        }

        let host = url.host ?? "unknown-host"
        let path = url.path.isEmpty ? "/" : url.path
        return "\(host)\(path)"
    }
}

// MARK: - Retry with Exponential Backoff

public enum AIRequestRetry {
    /// Maximum number of retry attempts for transient failures.
    public static let maxRetries = 2

    /// Base delay in seconds (doubled on each retry with jitter).
    private static let baseDelay: Double = 1.0

    /// Execute an async throwing closure with retry logic and exponential backoff.
    /// Only retries on `AIServiceError` where `isRetryable` is true.
    /// Parses the `Retry-After` header delay when available via the returned error context.
    public static func withRetry<T>(
        maxAttempts: Int = maxRetries + 1,
        operation: () async throws -> T
    ) async throws -> T {
        var lastError: Error?
        for attempt in 0..<maxAttempts {
            do {
                return try await operation()
            } catch let error as AIServiceError where error.isRetryable {
                lastError = error
                let isLastAttempt = attempt == maxAttempts - 1
                guard !isLastAttempt, !Task.isCancelled else { break }

                let delay = backoffDelay(attempt: attempt, error: error)
                AIParseDebugLogger.warning(
                    "Retry \(attempt + 1)/\(maxAttempts - 1): \(error.localizedDescription). Waiting \(String(format: "%.1f", delay))s."
                )
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                // If the task was cancelled during the backoff sleep, stop immediately.
                guard !Task.isCancelled else { break }
            } catch {
                throw error
            }
        }
        throw lastError!
    }

    private static func backoffDelay(attempt: Int, error: AIServiceError) -> Double {
        let exponential = baseDelay * pow(2.0, Double(attempt))
        let jitter = Double.random(in: 0...(exponential * 0.3))
        return exponential + jitter
    }
}
