import Foundation
import SwiftData
#if canImport(PDFKit)
import PDFKit
#endif

public enum BrowserCapturedAttachmentService {
    public static let maxAttachmentBytes = 8 * 1024 * 1024

    public static func attachments(from message: [String: Any]) -> [JobCapturedAttachment] {
        guard let rawAttachments = message["attachments"] as? [[String: Any]] else { return [] }

        return rawAttachments.compactMap { raw in
            guard let base64Data = raw["base64Data"] as? String, !base64Data.isEmpty else { return nil }

            let filename = [
                raw["filename"] as? String,
                raw["name"] as? String,
                "attachment"
            ]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first(where: { !$0.isEmpty }) ?? "attachment"

            let size = intValue(raw["size"])
            guard (size ?? 0) <= maxAttachmentBytes else { return nil }

            return JobCapturedAttachment(
                id: (raw["id"] as? String).flatMap(UUID.init(uuidString:)) ?? UUID(),
                filename: filename,
                mimeType: raw["mimeType"] as? String ?? raw["contentType"] as? String,
                size: size,
                base64Data: base64Data,
                extractedText: raw["extractedText"] as? String ?? raw["text"] as? String
            )
        }
    }

    public static func preparedForParsing(_ attachments: [JobCapturedAttachment]) -> [JobCapturedAttachment] {
        attachments.map { attachment in
            var prepared = attachment
            if prepared.extractedText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true,
               let data = attachment.decodedData {
                prepared.extractedText = extractText(from: data, filename: attachment.filename, mimeType: attachment.mimeType)
            }
            return prepared
        }
    }

    /// Returns the attachments skipped because they were invalid or too large.
    @MainActor
    @discardableResult
    public static func save(
        _ attachments: [JobCapturedAttachment],
        for application: JobApplication,
        in context: ModelContext,
        onSaved: (JobCapturedAttachment) throws -> Void = { _ in }
    ) throws -> [JobCapturedAttachment] {
        let storage = ApplicationAttachmentStorageService()
        var skipped: [JobCapturedAttachment] = []

        for attachment in attachments {
            guard let data = attachment.decodedData, data.count <= maxAttachmentBytes else {
                skipped.append(attachment)
                continue
            }

            _ = try storage.createManagedFileAttachment(
                data: data,
                preferredFilename: attachment.filename,
                title: attachment.filename,
                contentType: attachment.mimeType,
                category: .other,
                tags: ["browser-capture"],
                for: application,
                in: context
            )
            try onSaved(attachment)
        }

        return skipped
    }

    public static func extractText(
        from data: Data,
        filename: String,
        mimeType: String?
    ) -> String? {
        if isPlainText(filename: filename, mimeType: mimeType) {
            return decodedString(from: data)
        }

        if isPDF(filename: filename, mimeType: mimeType) {
            return extractPDFText(from: data)
        }

        return nil
    }

    private static func decodedString(from data: Data) -> String? {
        [
            String(data: data, encoding: .utf8),
            String(data: data, encoding: .utf16),
            String(data: data, encoding: .isoLatin1)
        ]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty })
    }

    private static func extractPDFText(from data: Data) -> String? {
        #if canImport(PDFKit)
        guard let document = PDFDocument(data: data) else { return nil }
        let text = (0..<document.pageCount)
            .compactMap { document.page(at: $0)?.string }
            .joined(separator: "\n\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
        #else
        return nil
        #endif
    }

    private static func isPlainText(filename: String, mimeType: String?) -> Bool {
        let loweredType = mimeType?.lowercased() ?? ""
        let ext = URL(fileURLWithPath: filename).pathExtension.lowercased()
        return loweredType.hasPrefix("text/") || ["txt", "md", "csv", "rtf"].contains(ext)
    }

    private static func isPDF(filename: String, mimeType: String?) -> Bool {
        let loweredType = mimeType?.lowercased() ?? ""
        let ext = URL(fileURLWithPath: filename).pathExtension.lowercased()
        return loweredType == "application/pdf" || ext == "pdf"
    }

    private static func intValue(_ value: Any?) -> Int? {
        if let intValue = value as? Int { return intValue }
        if let number = value as? NSNumber { return number.intValue }
        if let string = value as? String { return Int(string) }
        return nil
    }
}
