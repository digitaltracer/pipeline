import Foundation

/// Cuts a posting's own words out of the page text, so a saved description is never a model's summary.
public enum JobPostingText {
    /// Shorter than this, a cut from a longer page is more likely a wrong marker than a posting.
    private static let shortestCut = 200

    /// The text between the model's opening and closing words; the whole page text when they can't be found in it.
    public static func posting(in pageText: String, start: String, end: String) -> String {
        let page = pageText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = range(of: start, in: page, options: []) else { return page }
        // Searched backwards, since closing words such as "Apply now" also appear earlier in a page.
        let last = range(of: end, in: page, within: first.lowerBound..<page.endIndex, options: .backwards)
        let cut = page[first.lowerBound..<(last?.upperBound ?? page.endIndex)]
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cut.count < min(shortestCut, page.count) ? page : cut
    }

    /// Matches on words alone, because models change bullets, quotes, punctuation and line breaks when they copy.
    private static func range(
        of marker: String,
        in text: String,
        within bounds: Range<String.Index>? = nil,
        options: NSString.CompareOptions
    ) -> Range<String.Index>? {
        let words = marker
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        guard !words.isEmpty else { return nil }
        let pattern = words.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "[^\\p{L}\\p{N}]+")
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return nil }
        let matches = regex.matches(in: text, range: NSRange(bounds ?? text.startIndex..<text.endIndex, in: text))
        let match = options.contains(.backwards) ? matches.last : matches.first
        guard let match, var range = Range(match.range, in: text) else { return nil }
        // Keeps the closing full stop or bracket.
        while range.upperBound < text.endIndex, text[range.upperBound].isPunctuation {
            range = range.lowerBound..<text.index(after: range.upperBound)
        }
        return range
    }
}
