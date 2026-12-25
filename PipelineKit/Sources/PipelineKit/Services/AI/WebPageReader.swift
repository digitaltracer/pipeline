import Foundation
import WebKit

/// Loads one public page in a web view and copies its text, for sites that refuse a plain download. It uses the web
/// view's own user agent, keeps no cookies and never signs in, so a sign-in or challenge page stays unreadable.
@MainActor
public final class WebPageReader: NSObject {
    public enum Failure: Error {
        /// A refusal, a sign-in or challenge page, or a page without a posting's worth of text.
        case unreadable
        /// The page didn't arrive, so it may be tried later.
        case notLoaded
    }

    /// Sites that turn every plain download down, so asking first only adds a refused request.
    nonisolated private static let hostsToLoadDirectly = ["linkedin.com"]
    /// Less than this is a notice such as "Enable JavaScript", not a posting.
    nonisolated static let shortestText = 200
    static let longestWait: TimeInterval = 20
    private static let pollInterval: TimeInterval = 0.4

    #if DEBUG
    /// The tests' and the UI tour's pages, shown in the same web view in place of the network.
    nonisolated(unsafe) static var cannedPage: ((URL) -> String)?
    #endif
    /// Pages in a web view right now, so the tests can check that none is left behind.
    private(set) static var openPages: [URL] = []

    private let url: URL
    private var webView: WKWebView?
    private var hasFinished = false
    private var failure: Failure?
    private var status = 200

    /// One load. The web view is gone by the time this returns or throws, also after a cancellation.
    public static func text(from url: URL) async throws -> String {
        let reader = WebPageReader(url: url)
        defer { reader.close() }
        return try await reader.read()
    }

    private init(url: URL) {
        self.url = url
    }

    nonisolated public static func shouldLoadDirectly(_ url: URL) -> Bool {
        guard let host = url.host else { return false }
        return hostsToLoadDirectly.contains { URLHelpers.hostMatches(host, domain: $0) }
    }

    private func read() async throws -> String {
        open()
        let deadline = Date().addingTimeInterval(Self.longestWait)
        var last: Page?
        var pollsAfterFinish = 0
        while Date() < deadline {
            try await Task.sleep(for: .seconds(Self.pollInterval))
            if let failure { throw failure }
            let page = await copyPage()
            try Task.checkCancellation()
            if let page, page.isParsed, status < 400, page.posting.count >= Self.shortestText, page.posting == last?.posting {
                return page.titledPosting
            }
            last = page ?? last
            // Pages that build themselves with scripts are filled in a little after they have loaded.
            pollsAfterFinish = hasFinished ? pollsAfterFinish + 1 : 0
            if pollsAfterFinish == 4 { break }
        }
        guard let last, hasFinished || last.text.count >= Self.shortestText else { throw Failure.notLoaded }
        guard status < 400, !last.isSignIn, last.text.count >= Self.shortestText else { throw Failure.unreadable }
        return last.text
    }

    private func open() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        webView.navigationDelegate = self
        self.webView = webView
        Self.openPages.append(url)
        #if DEBUG
        if let cannedPage = Self.cannedPage {
            webView.loadHTMLString(cannedPage(url), baseURL: url)
            return
        }
        #endif
        webView.load(URLRequest(url: url, timeoutInterval: Self.longestWait))
    }

    private func close() {
        guard let webView else { return }
        webView.navigationDelegate = nil
        webView.stopLoading()
        self.webView = nil
        Self.openPages.firstIndex(of: url).map { _ = Self.openPages.remove(at: $0) }
    }

    // MARK: - Text

    struct Page: Decodable {
        var title: String
        /// The posting's own block, empty when the page has none that is known.
        var posting: String
        var text: String
        var path: String
        var hasPassword: Bool
        var isParsed: Bool

        /// The block leaves out who is hiring and for what, which the title says.
        var titledPosting: String { title.isEmpty ? posting : title + "\n\n" + posting }

        var isSignIn: Bool {
            let walls: Set<String> = ["login", "signin", "sign-in", "signup", "authwall", "checkpoint", "challenge", "captcha"]
            return path.lowercased().split(separator: "/").contains { walls.contains(String($0)) }
                || (hasPassword && text.count < 2_000)
        }
    }

    private static let copyScript = """
    (() => {
        const blocks = ['.show-more-less-html__markup', '.jobs-description-content__text', '[itemprop="description"]',
            '#jobDescriptionText', '#job-description', '.job-description', '.jobDescription'];
        const textOf = node => node && node.innerText ? node.innerText.trim() : '';
        const longest = selector => [...document.querySelectorAll(selector)].map(textOf)
            .reduce((best, text) => text.length > best.length ? text : best, '');
        const posting = blocks.map(longest).find(text => text.length >= \(shortestText)) || '';
        const main = ['main', 'article', '[role="main"]'].map(longest).find(text => text.length >= \(shortestText));
        return JSON.stringify({
            title: document.title || '',
            posting: posting.slice(0, \(copyLimit)),
            text: (main || textOf(document.body)).slice(0, \(copyLimit)),
            path: location.pathname || '',
            hasPassword: !!document.querySelector('input[type="password"]'),
            isParsed: document.readyState !== 'loading'
        });
    })()
    """
    nonisolated private static let copyLimit = Constants.Limits.webContentMaxLength * 2

    /// Nil when the page doesn't answer in time, which a busy page may not.
    private func copyPage() async -> Page? {
        guard let webView else { return nil }
        let json: String? = await withCheckedContinuation { continuation in
            var waiting: CheckedContinuation<String?, Never>? = continuation
            func answer(_ json: String?) {
                waiting?.resume(returning: json)
                waiting = nil
            }
            webView.evaluateJavaScript(Self.copyScript) { result, _ in answer(result as? String) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { answer(nil) }
        }
        guard let json, var page = try? JSONDecoder().decode(Page.self, from: Data(json.utf8)) else { return nil }
        page.title = Self.tidied(page.title)
        page.posting = Self.tidied(page.posting)
        page.text = Self.tidied(page.text)
        return page
    }

    /// Collapses spaces and keeps the line breaks.
    nonisolated static func tidied(_ raw: String) -> String {
        let text = raw
            .replacingOccurrences(of: "[^\\S\\n]+", with: " ", options: .regularExpression)
            .replacingOccurrences(of: " ?\\n ?", with: "\n", options: .regularExpression)
            .replacingOccurrences(of: "\\n{3,}", with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(text.prefix(Constants.Limits.webContentMaxLength))
    }
}

extension WebPageReader: WKNavigationDelegate {
    public func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        hasFinished = false
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        hasFinished = true
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        fail(with: error)
    }

    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        fail(with: error)
    }

    /// A page too heavy for the web view would be too heavy the next time as well.
    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        failure = .unreadable
    }

    private func fail(with error: Error) {
        // A page that sends the browser on, or tries to open an app, only interrupts its own load.
        guard (error as? URLError)?.code != .cancelled, (error as NSError).domain != "WebKitErrorDomain", failure == nil else { return }
        failure = .notLoaded
    }

    public func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        // Job sites try to open their own app.
        let schemes: Set<String> = ["https", "http", "about", "data", "blob"]
        return schemes.contains(navigationAction.request.url?.scheme?.lowercased() ?? "") ? .allow : .cancel
    }

    public func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        guard navigationResponse.isForMainFrame else { return .allow }
        status = (navigationResponse.response as? HTTPURLResponse)?.statusCode ?? 200
        guard navigationResponse.canShowMIMEType else {
            failure = .unreadable
            return .cancel
        }
        return .allow
    }
}
