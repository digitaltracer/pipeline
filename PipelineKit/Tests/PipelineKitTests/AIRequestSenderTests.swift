import Foundation
import Testing
@testable import PipelineKit

/// A made-up AI service with a model's rules. It answers in the provider's own format and refuses in its own words.
struct FakeModel: Sendable {
    var acceptedLimitNames: Set<String> = ["max_completion_tokens", "max_tokens", "max_output_tokens", "maxOutputTokens"]
    var maxOutput: Int?
    /// The whole window, with this many tokens already used by the input.
    var context: (window: Int, input: Int)?
    var onlyDefaultTemperature = false
    var isCutOff = false
    /// Turns everything down with this, whatever the request says.
    var refusal: (status: Int, message: String)?
    var refusalCode: String?
}

/// Routes requests whose key starts with "stub-" to the model registered under that key, and keeps what was sent.
final class AIStub: URLProtocol {
    nonisolated(unsafe) private static var models: [String: FakeModel] = [:]
    nonisolated(unsafe) private static var bodies: [String: [[String: Any]]] = [:]
    private static let lock = NSLock()

    static func register(_ model: FakeModel) -> String {
        URLProtocol.registerClass(AIStub.self)
        let key = "stub-\(UUID().uuidString)"
        lock.withLock { models[key] = model }
        return key
    }

    static func sent(with key: String) -> [[String: Any]] { lock.withLock { bodies[key] ?? [] } }

    private static func key(of request: URLRequest) -> String? {
        ["Authorization", "x-api-key", "x-goog-api-key"]
            .compactMap { request.value(forHTTPHeaderField: $0)?.replacingOccurrences(of: "Bearer ", with: "") }
            .first { $0.hasPrefix("stub-") }
    }

    override class func canInit(with request: URLRequest) -> Bool { key(of: request) != nil }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let key = Self.key(of: request), let url = request.url,
              let model = Self.lock.withLock({ Self.models[key] }),
              let body = try? JSONSerialization.jsonObject(with: Self.data(of: request)) as? [String: Any] else { return }
        Self.lock.withLock { Self.bodies[key, default: []].append(body) }
        let (status, reply) = Self.answer(to: body, url: url, model: model)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: reply))
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func data(of request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { data.append(buffer, count: count) }
        return data
    }

    private static func answer(to body: [String: Any], url: URL, model: FakeModel) -> (Int, [String: Any]) {
        let isAnthropic = url.host == "api.anthropic.com", isGemini = url.host == "generativelanguage.googleapis.com"
        let settings = isGemini ? body["generationConfig"] as? [String: Any] ?? [:] : body
        func refuse(_ message: String, _ parameter: String? = nil, _ status: Int = 400) -> (Int, [String: Any]) {
            var error: [String: Any] = ["message": message, "type": "invalid_request_error"]
            if let code = model.refusalCode { error["code"] = code }
            if let parameter, !isAnthropic, !isGemini { error["param"] = parameter }
            return (status, ["error": error])
        }
        if let refusal = model.refusal { return refuse(refusal.message, nil, refusal.status) }

        let name = AIRequestBody.limitNames.first { settings[$0] != nil } ?? "none"
        let limit = settings[name] as? Int ?? 0
        guard model.acceptedLimitNames.contains(name) else {
            return refuse("Unsupported parameter: '\(name)' is not supported with this model. Use '\(model.acceptedLimitNames.sorted().first ?? "")' instead.", name)
        }
        if let ceiling = model.maxOutput, limit > ceiling {
            if isAnthropic { return refuse("max_tokens: \(limit) > \(ceiling), which is the maximum allowed number of output tokens for \(body["model"] ?? "")") }
            if isGemini { return refuse("Unable to submit request because it has a maxOutputTokens value of \(limit) but the supported range is from 1 (inclusive) to \(ceiling + 1) (exclusive). Update the value and try again.") }
            if name == "max_output_tokens" { return refuse("Invalid 'max_output_tokens': integer above maximum value. Expected a value <= \(ceiling), but got \(limit) instead.", name) }
            return refuse("\(name) is too large: \(limit). This model supports at most \(ceiling) completion tokens, whereas you provided \(limit).", name)
        }
        if let context = model.context, context.input + limit > context.window {
            return refuse("This model's maximum context length is \(context.window) tokens. However, you requested \(context.input + limit) tokens (\(context.input) in the messages, \(limit) in the completion). Please reduce the length of the messages or completion.", "messages")
        }
        if model.onlyDefaultTemperature, let temperature = settings["temperature"] as? Double, temperature != 1 {
            return refuse("Unsupported value: 'temperature' does not support \(temperature) with this model. Only the default (1) value is supported.", "temperature")
        }

        let prompt = String(decoding: (try? JSONSerialization.data(withJSONObject: body)) ?? Data(), as: UTF8.self)
        let full: String
        if prompt.contains("descriptionStart") {
            full = #"{"companyName": "Acme", "role": "Engineer", "location": "Remote", "descriptionStart": "About the role", "descriptionEnd": "learning budget", "currency": "USD"}"#
        } else if prompt.contains("skillsScore") {
            full = #"{"skillsScore": 80, "experienceScore": 70, "matchedSkills": ["Go"], "missingSkills": [], "summary": "Good.", "gapAnalysis": ""}"#
        } else {
            full = #"{"roleSummary": "Payments.", "requirements": [{"text": "Go", "category": "technical", "importance": "required", "jobQuote": "Go", "status": "missing"}]}"#
        }
        let text = model.isCutOff ? String(full.prefix(40)) : full
        if isAnthropic {
            return (200, ["content": [["type": "text", "text": text]], "stop_reason": model.isCutOff ? "max_tokens" : "end_turn"])
        }
        if isGemini {
            return (200, ["candidates": [["content": ["parts": [["text": text]]], "finishReason": model.isCutOff ? "MAX_TOKENS" : "STOP"]]])
        }
        if url.path.hasSuffix("/responses") {
            return (200, model.isCutOff
                ? ["status": "incomplete", "incomplete_details": ["reason": "max_output_tokens"], "output_text": text]
                : ["status": "completed", "output_text": text])
        }
        return (200, ["choices": [["message": ["content": text], "finish_reason": model.isCutOff ? "length" : "stop"]]])
    }
}

@Suite(.serialized)
@MainActor
struct AIRequestSenderTests {
    enum Feature: String, CaseIterable { case reading, scoring, skillGaps }

    static let providers: [AIProvider] = [.openAI, .anthropic, .custom]

    init() {
        AICustomEndpoint.domainOverride = "models.example.test/llm"
    }

    /// Runs the real feature. Each call uses its own model name unless told otherwise, so nothing is remembered between tests.
    private func run(_ feature: Feature, _ provider: AIProvider, key: String, model: String = "model-\(UUID().uuidString)") async throws {
        switch feature {
        case .reading:
            let page = "Menu\nAbout the role. " + String(repeating: "You will build payment services in Go. ", count: 20) + "We offer a learning budget."
            let parsed = try await JobParsingServiceFactory.service(for: provider, apiKey: key, contentProvider: BasicWebContentProvider())
                .parseJobPosting(input: .capturedPage(JobCapturedPage(url: "https://a.example.test", rawText: page)), model: model)
            #expect(parsed.companyName == "Acme")
            #expect(parsed.jobDescription.hasPrefix("About the role"))
        case .scoring:
            let draft = try await JobMatchScoringService.score(
                provider: provider, apiKey: key, model: model,
                application: JobApplication(companyName: "Acme", role: "Engineer", location: "Remote", jobDescription: "Go services"),
                resumeJSON: "{\"name\": \"Sam\"}", preferences: JobMatchPreferences()
            )
            #expect(draft.skillsScore == 80)
        case .skillGaps:
            let draft = try await SkillGapAnalysisService.analyze(
                provider: provider, apiKey: key, model: model, role: "Engineer", company: "Acme",
                jobDescription: "Go services", resumeJSON: "{\"name\": \"Sam\"}"
            )
            #expect(draft.requirements.count == 1)
        }
    }

    private func limits(_ key: String) -> [Int] {
        AIStub.sent(with: key).map { AIRequestBody($0, format: $0["generationConfig"] == nil ? .chatCompletions : .gemini).limit ?? -1 }
    }

    /// The refusal reaches the caller after one request, in the service's words.
    private func expectOneRefusal(_ provider: AIProvider, _ status: Int, _ message: String) async {
        let key = AIStub.register(FakeModel(refusal: (status, message)))
        await #expect(throws: AIServiceError.self, "\(provider) \(message)") { try await run(.scoring, provider, key: key) }
        #expect(AIStub.sent(with: key).count == 1, "\(provider) \(message)")
    }

    // MARK: Each refusal, for each service and feature

    @Test(arguments: providers, Feature.allCases)
    func aModelThatAcceptsEverythingIsAskedOnce(_ provider: AIProvider, _ feature: Feature) async throws {
        let key = AIStub.register(FakeModel())
        try await run(feature, provider, key: key)
        #expect(limits(key) == [AIRequestSender.roomForThinking])
    }

    @Test(arguments: [AIProvider.openAI, .custom], Feature.allCases)
    func theOtherNameForTheLimitIsUsed(_ provider: AIProvider, _ feature: Feature) async throws {
        let other = provider == .openAI ? "max_tokens" : "max_completion_tokens"
        let key = AIStub.register(FakeModel(acceptedLimitNames: [other]))
        try await run(feature, provider, key: key)
        #expect(AIStub.sent(with: key).count == 2)
        #expect(AIStub.sent(with: key).last?[other] as? Int == AIRequestSender.roomForThinking)
        #expect(AIStub.sent(with: key).last?.keys.filter { AIRequestBody.limitNames.contains($0) }.count == 1)
    }

    @Test(arguments: providers, Feature.allCases)
    func aSmallerLimitIsUsed(_ provider: AIProvider, _ feature: Feature) async throws {
        for ceiling in [16_384, 8_192, 4_096] {
            let key = AIStub.register(FakeModel(maxOutput: ceiling))
            try await run(feature, provider, key: key)
            #expect(limits(key) == [AIRequestSender.roomForThinking, ceiling])
        }
    }

    @Test(arguments: providers, Feature.allCases)
    func temperatureIsLeftOutWhenOnlyTheDefaultIsAccepted(_ provider: AIProvider, _ feature: Feature) async throws {
        let key = AIStub.register(FakeModel(onlyDefaultTemperature: true))
        try await run(feature, provider, key: key)
        // The Anthropic requests never carried one.
        #expect(AIStub.sent(with: key).count == (provider == .anthropic ? 1 : 2))
        #expect(AIStub.sent(with: key).last?["temperature"] == nil)
    }

    @Test(arguments: [AIProvider.openAI, .custom], Feature.allCases)
    func aModelWithEveryRuleIsReachedInThreeCorrections(_ provider: AIProvider, _ feature: Feature) async throws {
        let other = provider == .openAI ? "max_tokens" : "max_completion_tokens"
        let key = AIStub.register(FakeModel(acceptedLimitNames: [other], maxOutput: 4_096, onlyDefaultTemperature: true))
        try await run(feature, provider, key: key)
        let sent = AIStub.sent(with: key)
        #expect(sent.count == 4)
        #expect(Set(sent.map { try! JSONSerialization.data(withJSONObject: $0, options: .sortedKeys) }).count == 4)
    }

    @Test(arguments: providers + [.gemini], Feature.allCases)
    func aCutOffAnswerIsReportedAsThat(_ provider: AIProvider, _ feature: Feature) async throws {
        let key = AIStub.register(FakeModel(isCutOff: true))
        do {
            try await run(feature, provider, key: key)
            Issue.record("a cut-off answer was accepted")
        } catch AIServiceError.answerCutOff {
            #expect(AIServiceError.answerCutOff.localizedDescription.contains("ran out of room"))
        }
        #expect(AIStub.sent(with: key).count == 1)
    }

    @Test(arguments: Feature.allCases)
    func geminisLimitIsCorrected(_ feature: Feature) async throws {
        let key = AIStub.register(FakeModel(maxOutput: 8_192))
        try await run(feature, .gemini, key: key)
        #expect(limits(key) == [AIRequestSender.roomForThinking, 8_192])
    }

    // MARK: Refusals that must stand

    @Test(arguments: providers)
    func otherRefusalsAreSentOnce(_ provider: AIProvider) async {
        await expectOneRefusal(provider, 400, "This request was declined.")
        await expectOneRefusal(provider, 400, "Your request was rejected by our safety system.")
        await expectOneRefusal(provider, 400, "Invalid value for 'messages'. Maximum of 2048 items.")
        await expectOneRefusal(provider, 401, "max_tokens is too large: 25000. At most 4096.")
        await expectOneRefusal(provider, 403, "Invalid API key")
        await expectOneRefusal(provider, 404, "The model `max-1000` does not exist")
        await expectOneRefusal(provider, 404, "max_tokens is not supported with this model")
        await expectOneRefusal(provider, 422, "Unprocessable")
    }

    // MARK: A model the service doesn't have

    static let missingModel: [(Int, String)] = [
        (404, "The model `NAME` does not exist or you do not have access to it."),
        (404, "model: NAME"),
        (404, "models/NAME is not found for API version v1beta, or is not supported for generateContent. Call ListModels to see the list."),
        (404, "This model models/NAME is no longer available to new users. Please update your code to use a newer model."),
        (404, "The model `NAME` has been deprecated, learn more here: https://example.com"),
        (400, "NAME is not a valid model ID"),
        (400, "invalid model ID"),
        (400, "Invalid model name passed in model=NAME. Call `/v1/models` to view available models for your key."),
        (400, "Model NAME not found"),
        (400, "The model 'NAME' is not supported.")
    ]

    @Test(arguments: missingModel)
    func aMissingModelIsNamed(_ status: Int, _ message: String) async {
        for (provider, service) in [(AIProvider.openAI, "OpenAI"), (.anthropic, "Anthropic"), (.gemini, "Google Gemini"), (.custom, "models.example.test")] {
            let model = "acme/m-6.2-\(UUID().uuidString.prefix(6))"
            let key = AIStub.register(FakeModel(refusal: (status, message.replacingOccurrences(of: "NAME", with: model))))
            await expectUnavailable(model, service, provider, key: key, comment: message)
        }
    }

    @Test func theServicesCodeIsEnough() async {
        let key = AIStub.register(FakeModel(refusal: (404, "Nope."), refusalCode: "model_not_found"))
        await expectUnavailable("m-1", "OpenAI", .openAI, key: key, comment: "code only")
    }

    private func expectUnavailable(_ model: String, _ service: String, _ provider: AIProvider, key: String, comment: String) async {
        do {
            try await run(.scoring, provider, key: key, model: model)
            Issue.record("accepted: \(comment)")
        } catch {
            #expect(error.localizedDescription == "\(model) isn't available from \(service). Choose another model in Settings › AI providers.", "\(comment)")
        }
        #expect(AIStub.sent(with: key).count == 1)
    }

    static let notAboutTheModel: [(Int, String)] = [
        (404, ""),
        (404, "Not Found"),
        (404, "Invalid URL (POST /v2/chat/completions)"),
        (404, "The requested URL /llm/v1/chat/completions was not found on this server."),
        (404, "Project not found"),
        (400, "Unsupported parameter: 'tools' is not supported with this model."),
        (400, "This model does not support image input."),
        (400, "Your request to the model was rejected by our safety system."),
        (400, "File not found"),
        (400, "The web search tool is not available for this model."),
        (500, "The model `m` does not exist")
    ]

    @Test(arguments: notAboutTheModel)
    func otherRefusalsDoNotBlameTheModel(_ status: Int, _ message: String) {
        #expect(!AIRefusal(status: status, message: message).isAboutModel("m-1"))
        #expect(!AIRefusal(status: 400, message: "Unsupported parameter: 'max_tokens' is not supported with this model.", parameter: "max_tokens").isAboutModel("m-1"))
    }

    @Test func aWrongCustomDomainKeepsItsOwnMessage() async {
        let key = AIStub.register(FakeModel(refusal: (404, "Not Found")))
        do {
            try await run(.scoring, .custom, key: key)
            Issue.record("accepted")
        } catch {
            #expect(error.localizedDescription == "API error: [404] Not Found")
        }
        #expect(AIStub.sent(with: key).count == 1)
    }

    // MARK: No answer

    @Test(arguments: [(502, 3, "models.example.test isn't responding (error 502)."), (429, 3, "models.example.test is turning requests away: too many at once, or the account is out of credit."), (504, 1, "models.example.test didn't answer in time.")])
    func anOutageNamesTheService(_ status: Int, _ requests: Int, _ message: String) async {
        let key = AIStub.register(FakeModel(refusal: (status, "nginx")))
        do {
            try await run(.scoring, .custom, key: key)
            Issue.record("accepted")
        } catch {
            #expect(error.localizedDescription == message)
            #expect((error as? AIServiceError)?.isTransient == true)
        }
        #expect(AIStub.sent(with: key).count == requests)
    }

    @Test func storedOutagesAreRecognised() {
        for reason in [AIServiceError.NoAnswerReason.down(500), .unreachable, .busy] {
            #expect(AIRetryState.isOutage(AIServiceError.noAnswer(service: "a.example.com", reason: reason).localizedDescription))
        }
        for other in [AIServiceError.noAnswer(service: "a", reason: .timedOut), .unauthorized, .apiError("[400] no"), .answerCutOff, .modelUnavailable(model: "m", service: "s"), .networkError(URLError(.timedOut))] {
            #expect(!AIRetryState.isOutage(other.localizedDescription))
        }
        #expect(!AIRetryState.isOutage(nil))
    }

    @Test func aFirstScoreLostToAnOutageIsDueAgain() {
        func job(_ message: String, daysOld: Double = 0, company: String = "Acme") -> JobApplication {
            let job = JobApplication(companyName: company, role: "Engineer", location: "", jobDescription: "Go", createdAt: Date().addingTimeInterval(-daysOld * 86_400))
            let failed = JobMatchAssessment(status: .failed)
            failed.lastErrorMessage = message
            job.matchAssessment = failed
            return job
        }
        #expect(JobMatchScoringService.isDueForFirstScore(job("API error: HTTP 502")))
        #expect(JobMatchScoringService.isWaitingAfterOutage(job("OpenAI isn't responding (error 502).")))
        #expect(!JobMatchScoringService.isDueForFirstScore(job("API error: [400] no")))
        #expect(!JobMatchScoringService.isWaitingAfterOutage(job("API error: HTTP 502", daysOld: 8)))
    }

    @Test func theRetryLogKeepsAndClearsEntries() throws {
        let name = "retry-log-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let log = AIRetryLog(defaults: defaults), id = UUID()
        #expect(log[id] == nil)
        log[id] = AIRetryState.after(AIServiceError.noAnswer(service: "a", reason: .timedOut), previous: nil)
        #expect(AIRetryLog(defaults: defaults)[id]?.timeouts == 1)
        log[id] = nil
        #expect(log[id] == nil)
    }

    @Test func aServiceThatKeepsRefusingIsGivenUpOn() async {
        // Names the limit each time and never accepts it.
        let key = AIStub.register(FakeModel(refusal: (400, "Unsupported parameter: 'max_tokens' or 'max_completion_tokens'")))
        await #expect(throws: AIServiceError.self) { try await run(.scoring, .custom, key: key) }
        let sent = AIStub.sent(with: key)
        #expect(sent.count == 2)

        let vague = AIStub.register(FakeModel(refusal: (400, "max_tokens is too large")))
        await #expect(throws: AIServiceError.self) { try await run(.scoring, .custom, key: vague) }
        #expect(limits(vague) == [25_000, 16_384, 8_192, 4_096])
    }

    // MARK: Memory, names and context

    @Test func whatWorkedIsRememberedPerServiceAndModel() async throws {
        let rules = FakeModel(acceptedLimitNames: ["max_completion_tokens"], maxOutput: 4_096, onlyDefaultTemperature: true)
        let model = "house-model-\(UUID().uuidString)"
        let first = AIStub.register(rules), second = AIStub.register(rules), other = AIStub.register(rules)
        try await run(.scoring, .custom, key: first, model: model)
        try await run(.reading, .custom, key: second, model: model)
        #expect(AIStub.sent(with: first).count == 4)
        #expect(AIStub.sent(with: second).count == 1)
        try await run(.scoring, .custom, key: other)
        #expect(AIStub.sent(with: other).count == 4)
    }

    @Test func aFailedRequestTeachesNothing() async throws {
        let model = "house-model-\(UUID().uuidString)"
        let failing = AIStub.register(FakeModel(refusal: (400, "max_tokens is too large")))
        _ = try? await run(.scoring, .custom, key: failing, model: model)
        let fine = AIStub.register(FakeModel())
        try await run(.scoring, .custom, key: fine, model: model)
        #expect(limits(fine) == [AIRequestSender.roomForThinking])
    }

    @Test(arguments: ["gpt-6.2-sol", "openai/gpt-5-mini", "o4-mini", "claude-sonnet-5-6"])
    func knownNamesAvoidTheFirstRefusal(_ model: String) async throws {
        let names: Set<String> = model.contains("claude") ? ["max_tokens"] : ["max_completion_tokens"]
        let key = AIStub.register(FakeModel(acceptedLimitNames: names, onlyDefaultTemperature: true))
        try await run(.scoring, .custom, key: key, model: model)
        #expect(AIStub.sent(with: key).count == 1)
    }

    @Test func olderNamesKeepTheirTemperature() {
        for model in ["gpt-4o", "gpt-4.1", "gpt-35-turbo", "llama-4"] {
            #expect(!AIModelFit.expected(format: .chatCompletions, host: "models.example.test", model: model).omitsTemperature)
        }
    }

    @Test func aSharedWindowIsFittedButNotRemembered() async throws {
        let model = "small-\(UUID().uuidString)"
        let long = AIStub.register(FakeModel(context: (8_192, 2_000)))
        try await run(.scoring, .custom, key: long, model: model)
        #expect(limits(long) == [25_000, 8_192 - 2_000 - 64])
        let short = AIStub.register(FakeModel(context: (8_192, 500)))
        try await run(.scoring, .custom, key: short, model: model)
        #expect(limits(short) == [25_000, 8_192 - 500 - 64])
        // With no useful room left, the refusal stands.
        let full = AIStub.register(FakeModel(context: (8_192, 8_000)))
        await #expect(throws: AIServiceError.self) { try await run(.scoring, .custom, key: full, model: model) }
        #expect(AIStub.sent(with: full).count == 1)
    }

    @Test func webSearchesAreCorrectedToo() async throws {
        for provider in [AIProvider.openAI, .anthropic, .gemini] {
            let key = AIStub.register(FakeModel(maxOutput: 8_192))
            _ = try await AICompletionClient.groundedWebSearch(provider: provider, apiKey: key, model: "m-\(UUID().uuidString)", query: "Acme", maxTokens: 900)
            #expect(limits(key) == [AIRequestSender.roomForThinking, 8_192])
            let cut = AIStub.register(FakeModel(isCutOff: true))
            do {
                _ = try await AICompletionClient.groundedWebSearch(provider: provider, apiKey: cut, model: "m-\(UUID().uuidString)", query: "Acme")
                Issue.record("a cut-off search was accepted")
            } catch AIServiceError.answerCutOff {}
        }
    }

    // MARK: Reading what services say

    static let ceilingMessages: [(String, Int)] = [
        ("max_tokens is too large: 25000. This model supports at most 16384 completion tokens, whereas you provided 25000.", 16_384),
        ("max_tokens: 25000 > 8192, which is the maximum allowed number of output tokens for claude-3-5-haiku-20241022", 8_192),
        ("maxOutputTokens value of 25000 but the supported range is from 1 (inclusive) to 8193 (exclusive).", 8_192),
        ("Invalid 'max_output_tokens': integer above maximum value. Expected a value <= 32,768, but got 40000 instead.", 32_768),
        ("Range of max_tokens should be [1, 4096]", 4_096),
        ("max_tokens must be less than or equal to 4096", 4_096),
        ("max_tokens must be between 1 and 8192 for gpt-4-1106-preview", 8_192),
        ("`max_tokens` must be less than 4097", 4_096)
    ]

    @Test(arguments: ceilingMessages)
    func ceilingsAreRead(_ message: String, _ expected: Int) {
        #expect(AIModelFit.ceiling(in: message, below: 40_000) == expected)
    }

    static let windowMessages: [(String, Int)] = [
        ("input length and `max_tokens` exceed context limit: 190000 + 25000 > 200000, decrease input length or `max_tokens` and try again", 9_936),
        ("'max_tokens' or 'max_completion_tokens' is too large: 25000. This model's maximum context length is 8192 tokens and your request has 1200 input tokens (25000 > 8192 - 1200).", 6_928),
        ("`inputs` tokens + `max_new_tokens` must be <= 4096. Given: 1000 `inputs` tokens and 25000 `max_new_tokens`", 3_032)
    ]

    @Test(arguments: windowMessages)
    func roomInASharedWindowIsRead(_ message: String, _ expected: Int) {
        #expect(AIModelFit.roomInContext(message, limit: 25_000) == expected)
    }

    @Test func proxiesOwnErrorFormatsAreRead() {
        let fastAPI = AIRefusal(status: 422, data: Data(#"{"detail": [{"loc": ["body", "max_completion_tokens"], "msg": "Extra inputs are not permitted"}]}"#.utf8))
        #expect(fastAPI.parameter == "max_completion_tokens")
        let request = AIRequestBody(["max_completion_tokens": 25_000], format: .chatCompletions)
        #expect(AIModelFit.correction(for: fastAPI, to: request, model: "m", fit: AIModelFit())?.fit.limitName == "max_tokens")
        #expect(AIRefusal(status: 400, data: Data("oops".utf8)).message == "")
    }

    @Test func builtInListsHoldNoShutDownModel() {
        let gone = ["gpt-5", "gpt-5-mini", "o4-mini", "gpt-4o", "gpt-4.1", "claude-sonnet-4-5", "claude-opus-4-1", "gemini-2.0-flash"]
        for provider in AIProvider.allCases { #expect(Set(provider.defaultModels).isDisjoint(with: gone)) }
    }
}
