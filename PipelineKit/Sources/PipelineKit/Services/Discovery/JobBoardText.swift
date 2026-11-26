import Foundation

enum JobBoardText {
    static func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    /// Keeps paragraph and list breaks, unlike the page stripper used for AI parsing.
    static func plainText(fromHTML html: String) -> String {
        var text = html
        let options: String.CompareOptions = [.regularExpression, .caseInsensitive]

        text = text.replacingOccurrences(of: "<(script|style)[^>]*>[\\s\\S]*?</\\1>", with: "", options: options)
        text = text.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: options)
        text = text.replacingOccurrences(of: "<li[^>]*>", with: "\n• ", options: options)
        text = text.replacingOccurrences(of: "</(p|div|ul|ol|h[1-6]|section|table)>", with: "\n\n", options: options)
        text = text.replacingOccurrences(of: "</tr>", with: "\n", options: options)
        text = text.replacingOccurrences(of: "</?(strong|b|em|i|u|span|a|small|sup|sub|font|li)\\b[^>]*>", with: "", options: options)
        text = text.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        text = decodeEntities(text)

        let lines = text
            .components(separatedBy: .newlines)
            .map { line in
                line.replacingOccurrences(of: "[ \\t\\u{00A0}]+", with: " ", options: .regularExpression)
                    .trimmingCharacters(in: .whitespaces)
            }
        text = lines.joined(separator: "\n")
        text = text.replacingOccurrences(of: "\\n{3,}", with: "\n\n", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }

        let nsText = text as NSString
        var result = ""
        var cursor = 0
        for match in entityPattern.matches(in: text, range: NSRange(location: 0, length: nsText.length)) {
            result += nsText.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            let entity = nsText.substring(with: match.range(at: 1))
            result += decodedEntity(entity) ?? nsText.substring(with: match.range)
            cursor = match.range.location + match.range.length
        }
        result += nsText.substring(from: cursor)
        return result
    }

    private static let entityPattern = try! NSRegularExpression(
        pattern: "&(#[0-9]+|#[xX][0-9a-fA-F]+|[a-zA-Z][a-zA-Z0-9]*);"
    )

    private static let namedEntities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ",
        "ndash": "–", "mdash": "—", "hellip": "…", "bull": "•", "middot": "·",
        "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”",
        "copy": "©", "reg": "®", "trade": "™"
    ]

    private static func decodedEntity(_ entity: String) -> String? {
        guard entity.hasPrefix("#") else {
            return namedEntities[entity.lowercased()]
        }

        let digits = entity.dropFirst()
        let codePoint: UInt32?
        if digits.first == "x" || digits.first == "X" {
            codePoint = UInt32(digits.dropFirst(), radix: 16)
        } else {
            codePoint = UInt32(digits)
        }
        return codePoint.flatMap(Unicode.Scalar.init).map { String(Character($0)) }
    }
}

/// Decodes array elements one by one, counting malformed ones instead of failing the whole array.
struct LossyDecodableList<Element: Decodable>: Decodable {
    let elements: [Element]
    let skippedCount: Int

    var decodedCount: Int { elements.count + skippedCount }

    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        var elements: [Element] = []
        var skippedCount = 0

        while !container.isAtEnd {
            if try container.decodeNil() {
                skippedCount += 1
            } else if let element = try? container.decode(Element.self) {
                elements.append(element)
            } else {
                _ = try container.decode(SkippedElement.self)
                skippedCount += 1
            }
        }

        self.elements = elements
        self.skippedCount = skippedCount
    }

    private struct SkippedElement: Decodable {
        init(from decoder: Decoder) throws {}
    }
}

enum JobBoardDates {
    static func iso8601(_ value: String?) -> Date? {
        guard let value = JobBoardText.nonEmpty(value) else { return nil }
        return fractionalFormatter.date(from: value) ?? formatter.date(from: value)
    }

    /// For feeds that omit the offset, such as Remotive's `2026-09-21T12:55:11`; read as UTC.
    static func iso8601AssumingUTC(_ value: String?) -> Date? {
        guard let value = JobBoardText.nonEmpty(value) else { return nil }
        return iso8601(value) ?? noOffsetFormatter.date(from: value)
    }

    /// A calendar date such as Workable's `2026-07-30`, read as midnight UTC.
    static func isoDay(_ value: String?) -> Date? {
        guard let value = JobBoardText.nonEmpty(value) else { return nil }
        return dayFormatter.date(from: value) ?? iso8601(value)
    }

    private static let formatter = ISO8601DateFormatter()

    private static let dayFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate, .withDashSeparatorInDate]
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter
    }()

    private static let noOffsetFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate, .withDashSeparatorInDate, .withTime, .withColonSeparatorInTime]
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter
    }()

    private static let fractionalFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
}
