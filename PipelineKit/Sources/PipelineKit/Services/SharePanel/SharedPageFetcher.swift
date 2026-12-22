import Foundation

/// One plain download of a shared link: no retries, no web view, no sign-in. It stops early and drops scripts before
/// making text, because iOS ends a share extension that uses too much memory.
enum SharedPageFetcher {
    enum Failure: Error {
        /// The site refused, or the page has no text.
        case unreadable
        /// The request never got an answer, so it may be tried later.
        case offline
    }

    static let downloadLimit = 4_000_000
    static let markupLimit = 600_000

    static func text(from urlString: String) async throws -> String {
        guard URLHelpers.isValidWebURL(urlString), let url = URL(string: urlString) else { throw Failure.unreadable }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36", forHTTPHeaderField: "User-Agent")

        let html = try await PageDownload().start(request, limit: downloadLimit)
        let text = text(fromHTML: html)
        guard !text.isEmpty else { throw Failure.unreadable }
        return text
    }

    static func text(fromHTML html: Data) -> String {
        autoreleasepool {
            BasicWebContentProvider.stripHTML(String(decoding: withoutScripts(html, limit: markupLimit), as: UTF8.self))
        }
    }

    /// Copies the page without its script, style and drawing blocks, which are most of a large page.
    static func withoutScripts(_ html: Data, limit: Int) -> Data {
        let blocks = ["script", "style", "svg"].map { (open: Array("<\($0)".utf8), close: Data("</\($0)".utf8)) }
        var result = Data(capacity: min(html.count, limit))
        var position = html.startIndex
        while position < html.endIndex, result.count < limit {
            let tag = html[position...].firstIndex(of: UInt8(ascii: "<")) ?? html.endIndex
            result.append(html[position..<min(tag, position + (limit - result.count))])
            guard tag < html.endIndex else { break }
            if let block = blocks.first(where: { matches($0.open, in: html, at: tag) }) {
                let end = closing(block.close, in: html, after: tag)
                position = html[end...].firstIndex(of: UInt8(ascii: ">")).map { $0 + 1 } ?? html.endIndex
            } else {
                result.append(html[tag])
                position = tag + 1
            }
        }
        return result
    }

    private static func closing(_ tag: Data, in html: Data, after start: Data.Index) -> Data.Index {
        html.range(of: tag, in: start..<html.endIndex)?.lowerBound
            ?? html.range(of: Data(String(decoding: tag, as: UTF8.self).uppercased().utf8), in: start..<html.endIndex)?.lowerBound
            ?? html.endIndex
    }

    private static func matches(_ tag: [UInt8], in html: Data, at index: Data.Index) -> Bool {
        guard index + tag.count < html.endIndex else { return false }
        for (offset, byte) in tag.enumerated() where html[index + offset] | 0x20 != byte | 0x20 { return false }
        let next = html[index + tag.count]
        return !(UInt8(ascii: "a")...UInt8(ascii: "z")).contains(next | 0x20)
    }
}

private final class PageDownload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    // Touched only on the session's serial delegate queue once the task has started.
    private var data = Data()
    private var limit = 0
    private var isRefused = false
    private var continuation: CheckedContinuation<Data, Error>?

    func start(_ request: URLRequest, limit: Int) async throws -> Data {
        let task = URLSession.shared.dataTask(with: request)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.limit = limit
                self.continuation = continuation
                task.delegate = self
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse) async -> URLSession.ResponseDisposition {
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            isRefused = true
            return .cancel
        }
        return .allow
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive chunk: Data) {
        data.append(chunk.prefix(limit - data.count))
        if data.count >= limit { dataTask.cancel() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if isRefused {
            continuation?.resume(throwing: SharedPageFetcher.Failure.unreadable)
        } else if error != nil, data.count < limit {
            continuation?.resume(throwing: SharedPageFetcher.Failure.offline)
        } else {
            continuation?.resume(returning: data)
        }
        continuation = nil
    }
}
