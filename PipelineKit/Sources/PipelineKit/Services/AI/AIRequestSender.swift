import Foundation

/// Sends every AI request in the app. A model that refuses a request only because of its output limit or temperature
/// gets the corrected request; every other refusal is passed on after one try.
enum AIRequestSender {
    enum Format {
        /// OpenAI's chat API, also spoken by the Custom provider.
        case chatCompletions
        /// OpenAI's Responses API, used for web search.
        case responses
        case anthropicMessages
        case gemini
    }

    /// Thinking counts toward the output limit on current models, so a smaller limit can run out before any answer.
    /// It is a ceiling: only what the model writes is billed.
    static let roomForThinking = 25_000
    static let maxCorrections = 4
    /// The answer arrives in one piece, so nothing is received while the model thinks.
    static let timeout: TimeInterval = 180

    static func send(
        url: String,
        headers: [String: String],
        body: [String: Any],
        format: Format,
        model: String,
        serviceName: String
    ) async throws -> [String: Any] {
        guard let requestURL = URL(string: url) else { throw AIServiceError.invalidURL }
        let service = displayName(ofHost: requestURL.host ?? "")
        let key = "\(url)|\(model)"
        var fit = AIModelFit.remembered(for: key) ?? AIModelFit.expected(format: format, host: requestURL.host ?? "", model: model)
        var lasting = fit
        var sent: Set<Data> = []
        var refusal: AIRefusal?

        for _ in 0...maxCorrections {
            let request = AIRequestBody(body, format: format).fitted(to: fit)
            let data = try JSONSerialization.data(withJSONObject: request.json, options: [.sortedKeys])
            guard sent.insert(data).inserted else { break }
            do {
                let answer = try await AIRequestRetry.withRetry {
                    try await post(data, to: requestURL, headers: headers, service: service, serviceName: serviceName)
                }
                AIModelFit.remember(lasting, for: key)
                guard !isCutOff(answer, format: format) else { throw AIServiceError.answerCutOff }
                return answer
            } catch let refused as AIRefusal {
                refusal = refused
                if refused.isAboutModel(model) {
                    throw AIServiceError.modelUnavailable(model: model, service: service)
                }
                guard let correction = AIModelFit.correction(for: refused, to: request, model: model, fit: fit) else { break }
                AIParseDebugLogger.warning("\(serviceName): adjusting the request after HTTP \(refused.status).")
                fit = correction.fit
                // A limit worked out from this request's own length says nothing about the next one.
                let knownCeiling = lasting.maxOutput
                lasting = fit
                if !correction.isLasting { lasting.maxOutput = knownCeiling }
            }
        }
        throw refusal?.error ?? AIServiceError.invalidResponse
    }

    /// The provider's name, or the custom domain's own address.
    private static func displayName(ofHost host: String) -> String {
        switch host {
        case "api.openai.com": return AIProvider.openAI.rawValue
        case "api.anthropic.com": return AIProvider.anthropic.rawValue
        case "generativelanguage.googleapis.com": return AIProvider.gemini.rawValue
        default: return host
        }
    }

    /// Whether the output limit ended the answer.
    static func isCutOff(_ answer: [String: Any], format: Format) -> Bool {
        switch format {
        case .chatCompletions:
            return (answer["choices"] as? [[String: Any]])?.first?["finish_reason"] as? String == "length"
        case .responses:
            return answer["status"] as? String == "incomplete"
                && (answer["incomplete_details"] as? [String: Any])?["reason"] as? String == "max_output_tokens"
        case .anthropicMessages:
            return ["max_tokens", "model_context_window_exceeded"].contains(answer["stop_reason"] as? String ?? "")
        case .gemini:
            return (answer["candidates"] as? [[String: Any]])?.first?["finishReason"] as? String == "MAX_TOKENS"
        }
    }

    /// This device has no connection, which says nothing about the service.
    private static let offlineCodes: Set<URLError.Code> = [
        .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff, .callIsActive, .cancelled
    ]

    private static func post(
        _ body: Data, to url: URL, headers: [String: String], service: String, serviceName: String
    ) async throws -> [String: Any] {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        request.httpBody = body

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            AIParseDebugLogger.error("\(serviceName): network error: \(error.localizedDescription).")
            guard let code = (error as? URLError)?.code, !offlineCodes.contains(code) else { throw AIServiceError.networkError(error) }
            throw AIServiceError.noAnswer(service: service, reason: code == .timedOut ? .timedOut : .unreachable)
        }
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw AIServiceError.invalidResponse }
        AIParseDebugLogger.info("\(serviceName): HTTP \(status) bytes=\(data.count).")

        switch status {
        case 200:
            guard let answer = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw AIServiceError.parsingError("The AI service's reply was not JSON.")
            }
            return answer
        case 401, 403:
            throw AIServiceError.unauthorized
        case 429:
            throw AIServiceError.noAnswer(service: service, reason: .busy)
        case 408, 504, 524:
            // A gateway gave up waiting; the model behind it may have finished, and charged.
            throw AIServiceError.noAnswer(service: service, reason: .timedOut)
        case 500...:
            throw AIServiceError.noAnswer(service: service, reason: .down(status))
        default:
            let refusal = AIRefusal(status: status, data: data)
            AIParseDebugLogger.error("\(serviceName): API error status=\(status).")
            if [400, 404, 422].contains(status) { throw refusal }
            throw refusal.error
        }
    }
}

/// A request the service turned down, with what it said about why.
struct AIRefusal: Error {
    let status: Int
    let message: String
    /// The parameter at fault, when the service names it apart from the message.
    let parameter: String?
    let code: String?

    init(status: Int, message: String, parameter: String? = nil, code: String? = nil) {
        self.status = status
        self.message = message
        self.parameter = parameter
        self.code = code
    }

    /// Reads `{"error": {"message", "param"}}`, `{"message"}` and FastAPI's `{"detail": [{"loc", "msg"}]}`, which proxies use.
    init(status: Int, data: Data) {
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let error = json?["error"] as? [String: Any]
        let detail = (json?["detail"] as? [[String: Any]])?.first
        self.init(
            status: status,
            message: error?["message"] as? String ?? json?["error"] as? String ?? json?["message"] as? String
                ?? detail?["msg"] as? String ?? json?["detail"] as? String ?? "",
            parameter: error?["param"] as? String ?? (detail?["loc"] as? [Any])?.last as? String,
            code: error?["code"] as? String
        )
    }

    /// True when the service clearly says the model is missing or no longer offered. A bare 404, as from a wrong domain,
    /// says nothing about the model, and "not supported with this model" is about something else.
    func isAboutModel(_ model: String) -> Bool {
        guard [400, 404, 422].contains(status) else { return false }
        if code == "model_not_found" { return true }
        if let parameter, parameter != "model" { return false }
        let shortName = model.split(separator: "/").last.map(String.init) ?? model
        // Anthropic's whole message for an unknown model is "model: <name>".
        if status == 404, message.trimmingCharacters(in: .whitespaces) == "model: \(model)" { return true }
        let text = message.replacingOccurrences(of: model, with: "model").replacingOccurrences(of: shortName, with: "model")
        let missing = #"(does not exist|doesn't exist|(was |is )?not found|(is |are )?not (currently )?available|isn't available|(is )?unavailable|(is )?no longer (available|supported)|(has been|was|is) (deprecated|retired|decommissioned|discontinued|shut ?down|removed)|(is )?not a valid model|(is )?not supported)"#
        return [
            #"\bmodels?\W{1,8}((id|name|with|called|model|models)\W{1,8}){0,4}"# + missing,
            #"\b(invalid|unknown|unrecognized|no such|unsupported) model\b"#
        ].contains { text.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil }
    }

    /// Starts with the status code, which `AIServiceError.isRetryable` reads.
    var error: AIServiceError {
        .apiError(message.isEmpty ? "HTTP \(status)" : "[\(status)] \(message)")
    }
}

/// The two settings a correction can touch, wherever the format keeps them.
struct AIRequestBody {
    static let chatLimitNames = ["max_completion_tokens", "max_tokens"]
    static let limitNames = chatLimitNames + ["max_output_tokens", "maxOutputTokens", "max_new_tokens"]

    private(set) var json: [String: Any]
    let format: AIRequestSender.Format

    init(_ json: [String: Any], format: AIRequestSender.Format) {
        self.json = json
        self.format = format
    }

    private var settings: [String: Any] {
        get { format == .gemini ? json["generationConfig"] as? [String: Any] ?? [:] : json }
        set { if format == .gemini { json["generationConfig"] = newValue } else { json = newValue } }
    }

    var limitName: String? { Self.limitNames.first { settings[$0] != nil } }
    var limit: Int? { limitName.flatMap { settings[$0] as? Int } }
    var hasTemperature: Bool { settings["temperature"] != nil }

    func fitted(to fit: AIModelFit) -> AIRequestBody {
        var body = self
        if let name = limitName, let limit {
            body.settings[name] = nil
            let newName = format == .chatCompletions ? fit.limitName ?? name : name
            body.settings[newName] = min(max(limit, AIRequestSender.roomForThinking), fit.maxOutput ?? .max)
        }
        if fit.omitsTemperature { body.settings["temperature"] = nil }
        return body
    }
}

/// What a model accepts, as far as is known.
struct AIModelFit: Equatable {
    /// The chat API's name for the output limit; nil keeps the request's own.
    var limitName: String?
    var maxOutput: Int?
    var omitsTemperature = false

    // MARK: Known and learnt

    private static let lock = NSLock()
    nonisolated(unsafe) private static var learnt: [String: AIModelFit] = [:]

    /// What worked for this address and model since the app started.
    static func remembered(for key: String) -> AIModelFit? { lock.withLock { learnt[key] } }
    static func remember(_ fit: AIModelFit, for key: String) { lock.withLock { learnt[key] = fit } }

    /// A first guess that saves a refusal. Names only hint; the service's own answer decides.
    static func expected(format: AIRequestSender.Format, host: String, model: String) -> AIModelFit {
        guard format == .chatCompletions else { return AIModelFit() }
        let name = (model.split(separator: "/").last.map(String.init) ?? model).lowercased()
        let isReasoning = name.range(of: #"^(o\d|gpt-([5-9]|1\d)(\D|$))"#, options: .regularExpression) != nil
        return AIModelFit(
            limitName: host == "api.openai.com" || isReasoning ? "max_completion_tokens" : nil,
            omitsTemperature: isReasoning || name.contains("claude")
        )
    }

    // MARK: Correcting

    /// Nil unless the refusal clearly names the limit or the temperature that was sent.
    static func correction(
        for refusal: AIRefusal, to request: AIRequestBody, model: String, fit: AIModelFit
    ) -> (fit: AIModelFit, isLasting: Bool)? {
        guard refusal.status != 404 else { return nil }
        let message = refusal.message.replacingOccurrences(of: model, with: "")
        var fit = fit

        let isAboutLimit = AIRequestBody.limitNames.contains(refusal.parameter ?? "")
        if request.hasTemperature, !isAboutLimit, refusal.parameter == "temperature" || rejectsTemperature(message) {
            fit.omitsTemperature = true
            return (fit, true)
        }

        guard let name = request.limitName, let limit = request.limit else { return nil }
        let named = AIRequestBody.limitNames.filter { containsWord($0, in: message) }
        let quotesLimit = numbers(in: message).contains(limit) && matches(#"completion|output"#, message)
        guard isAboutLimit || !named.isEmpty || quotesLimit else { return nil }

        if matches("context|inputs", message) {
            if let room = roomInContext(message, limit: limit) {
                fit.maxOutput = room
                return (fit, false)
            }
            if matches("context", message) { return nil }
        }
        if let ceiling = ceiling(in: message, below: limit) {
            fit.maxOutput = ceiling
            return (fit, true)
        }
        if request.format == .chatCompletions, matches(#"unsupported|not support|unknown|unrecogni[sz]ed|unexpected|extra|not permitted|not allowed|deprecated|required|missing|use '"#, message) {
            let other = named.first { $0 != name && AIRequestBody.chatLimitNames.contains($0) }
                ?? AIRequestBody.chatLimitNames.first { $0 != name }
            fit.limitName = other
            return (fit, true)
        }
        if matches(#"too (large|high|big)|exceed|maximum|above|greater|out of range|invalid"#, message),
           let smaller = [16_384, 8_192, 4_096].first(where: { $0 < limit }) {
            fit.maxOutput = smaller
            return (fit, true)
        }
        return nil
    }

    private static func rejectsTemperature(_ message: String) -> Bool {
        containsWord("temperature", in: message)
            && matches(#"support|only|must|range|invalid|deprecated|permitted|allowed|unknown|unrecogni[sz]ed|unexpected|extra|cannot|default"#, message)
    }

    /// The largest output the message says the model allows.
    static func ceiling(in message: String, below limit: Int) -> Int? {
        let text = AIRequestBody.limitNames.reduce(message) { $0.replacingOccurrences(of: $1, with: "limit") }
        let patterns = [
            #"(?:at most|up to|less than or equal to|<=|≤|no more than|not exceed|cannot exceed|maximum(?: allowed)?(?: value)?(?: of| is)?:?)\s*\#(number)"#,
            #"\d\s*>\s*\#(number)"#,
            #"\#(number),? which is the maximum"#,
            #"\bto \#(number)(?: \(exclusive\))"#,
            #"less than \#(number)"#,
            #"between \d+ and \#(number)"#,
            #"\[\s*\d+\s*,\s*\#(number)\s*\]"#,
            #"\#(number) (?:completion|output) tokens"#
        ]
        for (index, pattern) in patterns.enumerated() {
            guard let value = firstNumber(pattern, in: text), value >= 64, value < limit else { continue }
            let isExclusive = index == 3 || index == 4
            return isExclusive ? value - 1 : value
        }
        let smaller = Set(numbers(in: text).filter { $0 >= 256 && $0 < limit })
        return smaller.count == 1 && matches("large|high|maximum|exceed|range|above|greater|less", text) ? smaller.first : nil
    }

    /// What the input leaves free, when the refusal is about input and output together. Too little left isn't corrected.
    static func roomInContext(_ message: String, limit: Int) -> Int? {
        var context = firstNumber(#"context (?:length|window|size|limit)[^0-9]{0,40}\#(number)"#, in: message)
        var input = firstNumber(#"\#(number) (?:tokens )?(?:input tokens|in the messages|in the input|in your prompt|from the input|`?inputs`?)"#, in: message)
        if let sum = pair(#"\#(number) \+ \d+ > \#(number)"#, in: message) { (input, context) = (sum.0, sum.1) }
        context = context ?? firstNumber(#"(?:<=|at most|exceed) \#(number)"#, in: message)
        guard let context, let input else { return nil }
        let room = context - input - 64
        return room >= 1_000 && room < limit ? room : nil
    }

    // MARK: Reading numbers

    /// Not part of a name such as gpt-4-1106 or a version such as 4.7.
    private static let number = #"(?<![\w.-])(\d[\d,]*)(?![\d,]*[A-Za-z_-]|\.\d)"#

    private static func numbers(in text: String) -> [Int] { captures(number, in: text).compactMap { value($0.first) } }
    private static func firstNumber(_ pattern: String, in text: String) -> Int? { value(captures(pattern, in: text).first?.first) }

    private static func pair(_ pattern: String, in text: String) -> (Int, Int)? {
        guard let found = captures(pattern, in: text).first, found.count == 2, let a = value(found[0]), let b = value(found[1]) else { return nil }
        return (a, b)
    }

    private static func value(_ text: String?) -> Int? { text.flatMap { Int($0.replacingOccurrences(of: ",", with: "")) } }

    private static func containsWord(_ word: String, in text: String) -> Bool { matches(#"(?<!\w)\#(word)(?!\w)"#, text) }

    private static func matches(_ pattern: String, _ text: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func captures(_ pattern: String, in text: String) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { match in
            (1..<match.numberOfRanges).compactMap { Range(match.range(at: $0), in: text).map { String(text[$0]) } }
        }
    }
}
