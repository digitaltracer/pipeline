import CoreGraphics
import Foundation
import ImageIO
import Vision

/// Reads the text of screenshots on the device, and makes one text of several pictures of the same page.
enum ScreenshotReader {
    /// A line of text and where it is. Distances are in picture widths, so they compare between pictures.
    struct Line: Equatable {
        let text: String
        /// Its letters and numbers, for comparing.
        let key: [Unicode.Scalar]
        var left: Double
        var right: Double
        var top: Double
        var bottom: Double

        init(text: String, left: Double, right: Double, top: Double, bottom: Double) {
            self.text = text
            self.key = ScreenshotReader.key(text)
            self.left = left
            self.right = right
            self.top = top
            self.bottom = bottom
        }

        var height: Double { bottom - top }
        var middle: Double { (top + bottom) / 2 }
    }

    struct Screen: Equatable {
        var lines: [Line]
        var height: Double
        /// When the picture was taken, as it says itself.
        var takenAt: Date?
        var fileDate: Date?
    }

    /// Decoded pictures are kept below this, about 16 MB, because iOS ends a share extension that uses too much memory and
    /// the text recognition itself needs around 100 MB.
    private static let mostPixels = 4_000_000.0
    /// Taller pictures, such as a whole page, are read in pieces, because small text is missed in a very tall one.
    private static let tallestPiece = 2.4

    /// One picture is in memory at a time. A picture that can't be read is left out.
    static func text(of images: [URL]) async throws -> String {
        var screens: [Screen] = []
        for image in images {
            try Task.checkCancellation()
            guard var screen = autoreleasepool(invoking: { screen(from: image) }) else { continue }
            screen.takenAt = takenAt(image)
            screen.fileDate = try? image.resourceValues(forKeys: [.creationDateKey]).creationDate
            screens.append(screen)
        }
        return text(of: screens)
    }

    // MARK: - One picture

    static func scaledImage(at url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Double, let height = properties[kCGImagePropertyPixelHeight] as? Double,
              width > 0, height > 0 else { return nil }
        let scale = min(1, (mostPixels / (width * height)).squareRoot())
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: false,
            kCGImageSourceThumbnailMaxPixelSize: Int(max(width, height) * scale)
        ] as CFDictionary)
    }

    private static func takenAt(_ url: URL) -> Date? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let text = exif[kCGImagePropertyExifDateTimeOriginal] as? String else { return nil }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return format.date(from: text)
    }

    private static func screen(from url: URL) -> Screen? {
        guard let image = scaledImage(at: url) else { return nil }
        let height = Double(image.height) / Double(image.width)
        guard height > tallestPiece else { return Screen(lines: rows(of: recognized(in: image)), height: height) }

        // Neighbouring pieces overlap, so a line cut by one is whole in the other.
        let piece = 2.0, overlap = 0.2
        var lines: [Line] = []
        var start = 0.0
        while start < height {
            let end = min(start + piece, height)
            let area = CGRect(x: 0, y: start * Double(image.width), width: Double(image.width), height: (end - start) * Double(image.width))
            let known = lines
            for var line in image.cropping(to: area).map(recognized) ?? [] {
                line.top += start
                line.bottom += start
                let isCut = (start > 0 && line.top < start + 0.01) || (end < height && line.bottom > end - 0.01)
                let isKnown = known.contains { abs($0.middle - line.middle) < $0.height / 2 && $0.left < line.right && line.left < $0.right }
                if !isCut, !isKnown { lines.append(line) }
            }
            if end == height { break }
            start = end - overlap
        }
        return Screen(lines: rows(of: lines), height: height)
    }

    private static func recognized(in image: CGImage) -> [Line] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.automaticallyDetectsLanguage = true
        do {
            try VNImageRequestHandler(cgImage: image).perform([request])
        } catch {
            print("Screenshot not read: \(error)")
        }
        let height = Double(image.height) / Double(image.width)
        return (request.results ?? []).compactMap { result in
            guard let text = result.topCandidates(1).first?.string else { return nil }
            let box = result.boundingBox
            return Line(
                text: withRupees(text), left: box.minX, right: box.maxX, top: (1 - box.maxY) * height, bottom: (1 - box.minY) * height
            )
        }
    }

    /// The recognition doesn't know ₹ and reads it as a 2: "₹18,00,000" becomes "218,00,000". Three digits before a group
    /// of two are never written, so there the 2 is a ₹. Elsewhere it can't be told apart.
    static func withRupees(_ text: String) -> String {
        text.replacingOccurrences(of: "(?<![\\d,.])2(?=\\d{2},\\d{2},\\d{3}(?!\\d))", with: "₹", options: .regularExpression)
    }

    /// Whether an amount in the text can be trusted: without any currency, a ₹ may have been read as a digit of it.
    static func namesACurrency(_ text: String) -> Bool {
        text.range(of: "[$€£¥₹]|\\b(INR|Rs|USD|EUR|GBP|CAD|AUD|SGD|AED|CHF|JPY)\\b", options: .regularExpression) != nil
    }

    /// Puts words that stand side by side on one line, and leaves out the clock's line at the top and lone symbols.
    static func rows(of lines: [Line]) -> [Line] {
        var rows: [[Line]] = []
        for line in lines.sorted(by: { $0.middle < $1.middle }) {
            if let last = rows.last?.last, line.middle - last.middle < min(line.height, last.height) / 2 {
                rows[rows.count - 1].append(line)
            } else {
                rows.append([line])
            }
        }
        return rows.map { row in
            let row = row.sorted { $0.left < $1.left }
            return Line(
                text: row.map(\.text).joined(separator: " "), left: row[0].left, right: row.map(\.right).max()!,
                top: row.map(\.top).min()!, bottom: row.map(\.bottom).max()!
            )
        }
        .filter { !$0.key.isEmpty && !($0.top < 0.13 && $0.text.count < 25 && $0.text.range(of: "^\\d{1,2}[:.]\\d{2}\\b", options: .regularExpression) != nil) }
    }

    // MARK: - Several pictures

    /// One text of pictures in any order, with what they share kept once.
    static func text(of screens: [Screen]) -> String {
        let screens = withoutBars(withoutCopies(screens))
        return order(of: screens).map { chain in
            paragraphs(of: chain.reduce(into: []) { $0 = join($0, screens[$1].lines) })
        }
        .joined(separator: "\n")
    }

    /// A picture whose every line is in another one adds nothing.
    private static func withoutCopies(_ screens: [Screen]) -> [Screen] {
        var kept: [Screen] = []
        for (index, screen) in screens.enumerated() {
            let others = kept + screens[(index + 1)...]
            let isCopy = !screen.lines.isEmpty && others.contains { other in
                screen.lines.allSatisfy { line in other.lines.contains { isSame($0.key, line.key) } }
            }
            if !isCopy { kept.append(screen) }
        }
        return kept
    }

    /// Takes out the bars that stay in place while the page scrolls. A header is kept once, in the first picture, because it
    /// may name the job; the buttons of a footer go wherever they are.
    private static func withoutBars(_ screens: [Screen]) -> [Screen] {
        func isFixed(_ line: Line, _ index: Int) -> Bool {
            screens.indices.contains { other in
                other != index && screens[other].lines.contains {
                    abs($0.top - line.top) < 0.02 && abs($0.left - line.left) < 0.04 && isSame($0.key, line.key)
                }
            }
        }
        var headers: [[Line]] = [], footers: [Line] = [], bodies = screens
        for (index, screen) in screens.enumerated() {
            headers.append(screen.lines.filter { $0.top < screen.height * 0.25 && isFixed($0, index) })
            footers += screen.lines.filter { $0.bottom > screen.height * 0.75 && isFixed($0, index) }
        }
        for index in bodies.indices {
            bodies[index].lines.removeAll { line in
                headers[index].contains(line) || footers.contains { isSame($0.key, line.key) }
            }
        }
        if let first = order(of: bodies).first?.first { bodies[first].lines.insert(contentsOf: headers[first], at: 0) }
        return bodies
    }

    /// Which picture follows which, told by their overlaps. Each group is one run of the page; runs that nothing connects
    /// go by the time their pictures were taken, then by the files' dates, then as they were shared.
    static func order(of screens: [Screen]) -> [[Int]] {
        var links: [(from: Int, to: Int, letters: Int)] = []
        for from in screens.indices {
            for to in screens.indices where to != from {
                if let overlap = overlap(of: screens[from].lines, with: screens[to].lines) { links.append((from, to, overlap.letters)) }
            }
        }
        // The largest overlap is with the nearest picture.
        var chains = screens.indices.map { [$0] }
        for link in links.sorted(by: { $0.letters > $1.letters }) {
            guard let before = chains.firstIndex(where: { $0.last == link.from }),
                  let after = chains.firstIndex(where: { $0.first == link.to }), before != after else { continue }
            chains[before] += chains[after]
            chains.remove(at: after)
        }
        let dates = [screens.map(\.takenAt), screens.map(\.fileDate)].first { !$0.contains(nil) }
        return chains.sorted { first, second in
            if let one = first.compactMap({ dates?[$0] }).min(), let other = second.compactMap({ dates?[$0] }).min(), one != other {
                return one < other
            }
            return first.min()! < second.min()!
        }
    }

    /// Lines at the edge of a picture that nothing matches: half hidden behind a bar, or part of one.
    private static let strayLines = 3

    /// Adds `next` after `lines`, without the lines both have. Keeps everything when it isn't clear that they overlap.
    static func join(_ lines: [Line], _ next: [Line]) -> [Line] {
        guard let overlap = overlap(of: lines, with: next) else { return lines + next }
        // Placed as if both were one picture, so the distance between lines still tells paragraphs apart.
        let offset = lines[overlap.end].top - next[overlap.start].top
        return lines[...overlap.end] + next[(overlap.start + 1)...].map { line in
            var line = line
            line.top += offset
            line.bottom += offset
            return line
        }
    }

    /// Where `next` goes on from `lines`: the same line in both, from the middle of what they share, because lines at the
    /// edge of a picture may be half hidden. Nil when they don't clearly overlap in that order.
    private static func overlap(of lines: [Line], with next: [Line]) -> (end: Int, start: Int, letters: Int)? {
        // The end of `lines` that `next` could reach back to.
        let start = max(0, lines.count - next.count - strayLines)
        let end = Array(lines[start...])
        let same = end.map { line in next.map { isSame(line.key, $0.key) } }

        var best: (matches: [(Int, Int)], letters: Int) = ([], 0)
        for shift in -next.count..<end.count {
            let matches = next.indices.compactMap { index in
                end.indices.contains(index + shift) && same[index + shift][index] ? (index + shift, index) : nil
            }
            let letters = matches.reduce(0) { $0 + next[$1.1].key.count }
            if letters > best.letters { best = (matches, letters) }
        }
        guard let first = best.matches.first, let last = best.matches.last, best.matches.count > 1 || best.letters >= 25 else { return nil }
        let strayAtEnd = end.indices.filter { $0 > last.0 && !same[$0].contains(true) }.count
        let strayAtStart = next.indices.filter { index in index < first.1 && !same.contains { $0[index] } }.count
        guard strayAtEnd <= strayLines, strayAtStart <= strayLines,
              // The other way round, the lines that go on would be taken for strays.
              next.count - last.1 >= end.count - last.0, start + first.0 >= first.1 else { return nil }
        let middle = best.matches[best.matches.count / 2]
        return (start + middle.0, middle.1, best.letters)
    }

    static func key(_ text: String) -> [Unicode.Scalar] {
        text.lowercased().unicodeScalars.filter(CharacterSet.alphanumerics.contains)
    }

    /// The same words, allowing for a few letters read differently. Numbers must agree.
    static func isSame(_ first: [Unicode.Scalar], _ second: [Unicode.Scalar]) -> Bool {
        if first == second { return !first.isEmpty }
        let allowed = max(first.count, second.count) * 15 / 100
        let digits = CharacterSet.decimalDigits
        guard min(first.count, second.count) >= 8, abs(first.count - second.count) <= allowed,
              first.filter(digits.contains) == second.filter(digits.contains) else { return false }
        var distances = Array(0...second.count)
        for (row, letter) in first.enumerated() {
            var diagonal = distances[0]
            distances[0] = row + 1
            var least = distances[0]
            for (column, other) in second.enumerated() {
                let above = distances[column + 1]
                distances[column + 1] = letter == other ? diagonal : 1 + min(diagonal, above, distances[column])
                diagonal = above
                least = min(least, distances[column + 1])
            }
            if least > allowed { return false }
        }
        return distances[second.count] <= allowed
    }

    /// Undoes the line breaks that only fit the text to the screen.
    static func paragraphs(of lines: [Line]) -> String {
        let edge = lines.map(\.right).max() ?? 1
        var text = ""
        for (index, line) in lines.enumerated() {
            if index > 0 {
                let isWrapped = isWrapped(lines[index - 1], before: line, edge: edge)
                let isHyphenated = lines[index - 1].text.range(of: "\\p{L}-$", options: .regularExpression) != nil
                text += isWrapped ? (isHyphenated ? "" : " ") : "\n"
            }
            text += line.text
        }
        return text
    }

    private static func isWrapped(_ line: Line, before next: Line, edge: Double) -> Bool {
        let gap = next.top - line.bottom
        guard gap < 0.9 * min(line.height, next.height),
              abs(line.height - next.height) < 0.35 * max(line.height, next.height),
              next.text.range(of: "^([^\\p{L}\\p{N}(\"“‘'$€£₹]|\\d+[.)] )", options: .regularExpression) == nil else { return false }
        let letter = (line.right - line.left) / Double(max(line.text.count, 1))
        let nextWord = next.text.prefix { !$0.isWhitespace }.count
        return line.right + letter * Double(nextWord + 1) >= edge - 0.06
    }
}
