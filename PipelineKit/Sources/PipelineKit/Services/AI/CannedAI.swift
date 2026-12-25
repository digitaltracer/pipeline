#if DEBUG
import Foundation
import OSLog

/// Answers AI requests and test pages from memory, so the UI tour runs the real prompts and parsers
/// without a key or a network. Debug builds only.
public final class CannedAI: URLProtocol {
    /// Stands in for a saved API key; it is never sent anywhere.
    public static let key = "canned-key"
    /// Requests with this key are told the model doesn't exist, in OpenAI's words.
    public static let refusedKey = "canned-key-refused"
    /// A service that is down: every call gets nginx's 502.
    public static let downKey = "canned-key-down"
    /// Reads jobs, but is down for scores.
    public static let scoringDownKey = "canned-key-scoring-down"
    private static let lock = NSLock()
    nonisolated(unsafe) private static var requestCounts: [String: Int] = [:]

    /// AI requests sent with a key; tests use a key of their own.
    static func requestCount(forKey key: String) -> Int {
        lock.withLock { requestCounts[key] ?? 0 }
    }

    /// One line per answered call, so a run can show that a job was paid for once.
    private static let log = Logger(subsystem: "io.github.digitaltracer.pipeline.canned-ai", category: "calls")
    /// A made-up gateway that passes web search on, except that gpt-6-luna answers without searching.
    static let gatewayHost = "llm.example.com"
    /// A gateway with a chat endpoint and nothing else.
    static let plainGatewayHost = "chat.example.com"
    private static let aiHosts: Set<String> = [gatewayHost, plainGatewayHost, "api.openai.com", "api.anthropic.com", "generativelanguage.googleapis.com"]

    public static func install() {
        URLProtocol.registerClass(CannedAI.self)
        WebPageReader.cannedPage = page(for:)
    }

    override public class func canInit(with request: URLRequest) -> Bool {
        guard let host = request.url?.host else { return false }
        // Package tests with a stub of their own mark their keys.
        let keys = ["Authorization", "x-api-key", "x-goog-api-key"].compactMap { request.value(forHTTPHeaderField: $0) }
        guard !keys.contains(where: { $0.contains("stub-") }) else { return false }
        return aiHosts.contains(host) || isPage(host)
    }

    /// `localhost` is where the share-sheet walk serves its pages; the panel reads these copies instead.
    private static func isPage(_ host: String) -> Bool { host.hasSuffix(".example.test") || host == "localhost" }

    /// What a web view shows. Every address gets one of these, so no real site is ever asked.
    private static func page(for url: URL) -> String {
        guard isPage(url.host ?? "") else { return "" }
        if url.path.hasPrefix("/walled") { return walledPage }
        if url.path.hasPrefix("/scripted") { return scriptedPage }
        if url.path.hasPrefix("/signin") { return signInPage }
        if url.path.hasPrefix("/heavy") { return heavyPage }
        return "<html><body>Access denied</body></html>"
    }

    override public class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override public func startLoading() {
        guard let url = request.url, let host = url.host else { return }
        let status: Int
        let body: Data
        if url.path.hasSuffix("/responses") || (host == Self.gatewayHost && url.path.hasSuffix("/messages")) {
            let source = #"{"type": "url_citation", "url": "https://swift.org/install", "title": "Swift.org"}"#
            let sources = Self.bodyText(of: request).contains("gpt-6-luna") ? "" : source
            (status, body) = host == Self.plainGatewayHost ? (404, Data("not found".utf8)) : (200, Data((url.path.hasSuffix("/messages")
                ? #"{"content": [{"type": "text", "text": "Swift 6.4", "citations": [\#(sources)]}]}"#
                : #"{"output": [{"content": [{"type": "output_text", "text": "Swift 6.4", "annotations": [\#(sources)]}]}]}"#).utf8))
        } else if host == Self.gatewayHost || host == Self.plainGatewayHost {
            (status, body) = (200, Self.chatReply(to: Self.bodyText(of: request)))
        } else if host == "api.openai.com" {
            let key = (request.value(forHTTPHeaderField: "Authorization") ?? "").replacingOccurrences(of: "Bearer ", with: "")
            if url.path.hasSuffix("/models") {
                let list = #"{"data": [{"id": "gpt-6.2-sol"}, {"id": "gpt-6-luna"}, {"id": "text-embedding-3-large"}]}"#
                return key.hasPrefix(Self.key) ? reply(200, Data(list.utf8), to: url, after: 1) : reply(401, Data(), to: url, after: 1)
            }
            Self.lock.withLock { Self.requestCounts[key, default: 0] += 1 }
            if key.contains("slow") {
                Self.log.notice("left a call unanswered")
                client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
                return
            }
            // A body stream can only be read once.
            let prompt = Self.bodyText(of: request)
            let isScoring = prompt.contains("skillsScore")
            if key.contains("down"), isScoring || !key.contains("scoring") {
                Self.log.notice("answered 502")
                return reply(502, Data("<html><center><h1>502 Bad Gateway</h1></center><hr><center>nginx</center></html>".utf8), to: url, after: 0)
            }
            guard !key.contains("refused") else {
                Self.log.notice("refused a call")
                // A key that also says "declined" gets a refusal that has nothing to do with the model.
                let isDeclined = key.contains("declined")
                let error = isDeclined
                    ? #"{"error": {"message": "This request was declined."}}"#
                    : #"{"error": {"message": "The model does not exist or you do not have access to it.", "code": "model_not_found"}}"#
                return reply(isDeclined ? 400 : 404, Data(error.utf8), to: url, after: 1)
            }
            status = 200
            body = Self.chatReply(to: prompt)
        } else if Self.aiHosts.contains(host) {
            (status, body) = (401, Data())
        } else if url.path.hasPrefix("/blocked") {
            (status, body) = (403, Data())
        } else if ["/walled", "/signin", "/heavy"].contains(where: url.path.hasPrefix) {
            (status, body) = (429, Data())
        } else if url.path.hasPrefix("/scripted") {
            (status, body) = (200, Data("<html><body><noscript>Enable JavaScript</noscript></body></html>".utf8))
        } else if url.path.hasPrefix("/large") {
            (status, body) = (200, Data((Self.jobPage + String(repeating: "<div class=\"card\"><b>Similar</b> <span>job</span></div>\n", count: 60_000)).utf8))
        } else {
            (status, body) = (200, Data(Self.jobPage.utf8))
        }
        // Slow enough for the tour to see the waiting state.
        let isTour = !ProcessInfo.processInfo.processName.contains("test")
        let wait = max(2, UserDefaults.standard.double(forKey: "uiTestAIDelay"))
        reply(status, body, to: url, after: Self.aiHosts.contains(host) && isTour ? wait : 0)
    }

    private func reply(_ status: Int, _ body: Data, to url: URL, after delay: TimeInterval) {
        DispatchQueue.global().asyncAfter(deadline: .now() + delay) { [self] in
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override public func stopLoading() {}

    private static func bodyText(of request: URLRequest) -> String {
        if let body = request.httpBody { return String(decoding: body, as: UTF8.self) }
        guard let stream = request.httpBodyStream else { return "" }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 {
            data.append(buffer, count: count)
        }
        return String(decoding: data, as: UTF8.self)
    }

    private static func chatReply(to prompt: String) -> Data {
        let content: String
        log.notice("answered a \(prompt.contains("skillsScore") ? "scoring" : "reading", privacy: .public) call")
        if prompt.contains("skillsScore") {
            content = """
            {"skillsScore": 84, "experienceScore": 80, "matchedSkills": ["Go", "PostgreSQL", "Payments"],
             "missingSkills": ["Kubernetes in production", "Leading incident response"],
             "summary": "Strong on Go and PostgreSQL. The biggest gap is Kubernetes in production.",
             "gapAnalysis": "Critical: Kubernetes in production. Minor: leading incident response."}
            """
        } else if prompt.contains("drafts follow-up emails") {
            content = """
            {"subject": "Following up on the backend role", "body": "Dear Hiring Team,\\n\\nThank you for the time last week. The ledger work you described is close to what I do now, and I would like to hear about the next step.\\n\\nBest regards,\\nSam"}
            """
        } else if prompt.contains("hookParagraph") {
            let tone = ["conversational", "enthusiastic"].first { prompt.lowercased().contains("tone: \($0)") } ?? "formal"
            content = """
            {"greeting": "Dear hiring team,", "hookParagraph": "This is the \(tone) letter. Six years of payment APIs in Go is the closest match I have to your ledger team.",
             "bodyParagraphs": ["At Acme I built payment APIs that serve 2M requests a day.", "I also ran PostgreSQL migrations with zero downtime."],
             "closingParagraph": "I would be glad to talk it through.\\n\\nBest regards,"}
            """
        } else if prompt.contains("Tailwind Traders") {
            // A posting that names a yearly amount gets one read from it.
            let salary = prompt.contains("a year for this role") ? "2800000" : "null"
            content = """
            {"companyName": "Tailwind Traders", "role": "Senior Backend Engineer", "location": "Remote",
             "descriptionStart": "About the role You will own the ledger", "descriptionEnd": "holiday and a yearly learning budget",
             "jobDescription": "", "salaryMin": \(salary), "salaryMax": \(salary), "currency": "EUR"}
            """
        } else {
            content = """
            {"companyName": "", "role": "", "location": "", "descriptionStart": "", "descriptionEnd": "",
             "jobDescription": "", "salaryMin": null, "salaryMax": null, "currency": "USD"}
            """
        }
        let reply: [String: Any] = [
            "choices": [["message": ["content": content], "finish_reason": "stop"]],
            "usage": ["prompt_tokens": 2_400, "completion_tokens": 180, "total_tokens": 2_580]
        ]
        return (try? JSONSerialization.data(withJSONObject: reply)) ?? Data()
    }

    private static let jobPage = """
    <html><head><title>Senior Backend Engineer - Tailwind Traders</title></head><body><nav>Home Jobs Sign in</nav>
    <h1>Senior Backend Engineer</h1><p>Tailwind Traders, Remote</p>\(posting)<footer>Cookie settings</footer></body></html>
    """

    // MARK: - Pages only a web view can read

    private static let posting: String = {
        let items = (1...30).map { "<li>Requirement \($0): production Go, PostgreSQL and Kubernetes, with on-call shared by the team.</li>" }
        return """
        <h2>About the role</h2><p>You will own the ledger behind card payments.</p><ul>\(items.joined())</ul>
        <p>We offer 30 days of holiday and a yearly learning budget.</p>
        """
    }()

    /// Built like a public LinkedIn posting: the job in a block of its own, between a sign-in form and other jobs.
    private static let walledPage = """
    <html><head><title>Senior Backend Engineer at Tailwind Traders — Remote | Jobs</title></head><body>
    <form>Sign in to see who you know <input type="password"></form><main><h1>Senior Backend Engineer</h1>
    <div class="show-more-less-html__markup" style="max-height: 80px; overflow: hidden">\(posting)</div>
    <section>Similar jobs: Staff Engineer at Fabrikam</section></main></body></html>
    """

    /// Empty until its script has run, a moment after the page has loaded.
    private static let scriptedPage = """
    <html><head><title>Tailwind Traders careers</title></head><body><div id="app"></div><template id="job">\(posting)</template>
    <script>setTimeout(() => app.append(job.content), 700)</script></body></html>
    """

    private static let signInPage = """
    <html><head><title>Sign in</title></head><body><h1>Sign in to see this job</h1><p>\(String(repeating: "Join to apply for this and many other jobs. ", count: 12))</p>
    <form><input type="email"><input type="password"><button>Sign in</button></form></body></html>
    """

    private static let heavyPage = walledPage.replacingOccurrences(
        of: "</main>", with: String(repeating: "<div class=\"card\"><b>Similar</b> <span>job</span></div>\n", count: 60_000) + "</main>"
    )
}
#endif
