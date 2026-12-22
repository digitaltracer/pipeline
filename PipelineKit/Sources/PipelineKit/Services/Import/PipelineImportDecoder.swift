import Foundation

public struct PipelineImportIssue: Sendable, Equatable, CustomStringConvertible {
    public let path: String
    public let message: String

    public init(path: String, message: String) {
        self.path = path
        self.message = message
    }

    public var description: String { path.isEmpty ? message : "\(path): \(message)" }
}

public struct PipelineImportDecodingError: LocalizedError, Sendable, Equatable {
    public let issues: [PipelineImportIssue]

    public var errorDescription: String? {
        (["This Pipeline import can't be used:"] + issues.map { "- \($0)" }).joined(separator: "\n")
    }
}

public struct PipelineImportDecodingOptions: Sendable {
    /// The user's own statuses, accepted besides the built-in ones.
    public var customStatuses: [String]
    public var calendar: Calendar

    public init(customStatuses: [String] = [], calendar: Calendar = .current) {
        self.customStatuses = customStatuses
        self.calendar = calendar
    }
}

/// Reads an import strictly: unknown fields and bad values are refused with a path and a reason, never dropped.
public enum PipelineImportDecoder {
    static let maxTextLength = 2_000
    static let maxDescriptionLength = 30_000
    static let maxEvidenceLength = 500

    /// The fields each object accepts. The Skill's JSON schema is tested against these.
    static let rootKeys: Set<String> = ["pipelineImport", "source", "items"]
    static let sourceKeys: Set<String> = ["kind", "ref", "url", "receivedAt"]
    static let matchKeys: Set<String> = ["applicationID", "jobURL", "company", "role", "contactEmail"]
    static let salaryKeys: Set<String> = ["min", "max", "currency"]
    static let commonItemKeys: Set<String> = ["type", "key", "match", "evidence"]

    static func itemKeys(for type: PipelineImportItemType) -> Set<String> {
        let own: Set<String>
        switch type {
        case .application:
            own = [
                "company", "role", "location", "jobURL", "jobDescription", "salary", "platform",
                "jobSource", "postedAt", "deadline", "applyQueue"
            ]
        case .status: own = ["status", "occurredAt"]
        case .interview: own = ["stage", "scheduledAt", "durationMinutes", "with", "location", "notes"]
        case .contact: own = ["fullName", "email", "phone", "title", "linkedInURL", "role"]
        case .activity: own = ["kind", "occurredAt", "subject", "summary", "contactEmail", "contactName"]
        case .followUp: own = ["date"]
        case .task: own = ["title", "dueDate", "notes"]
        case .offer: own = ["currency", "base", "bonus", "equity", "paidTimeOff", "remotePolicy"]
        }
        return commonItemKeys.union(own)
    }

    /// Accepts the JSON alone or inside a reply with prose or a code fence around it.
    public static func decode(
        text: String,
        options: PipelineImportDecodingOptions = PipelineImportDecodingOptions()
    ) throws -> PipelineImport {
        guard let object = AIJSONObjectExtractor.object(from: text) else {
            throw PipelineImportDecodingError(issues: [
                PipelineImportIssue(path: "", message: "No JSON object was found. Send one object that starts with \"pipelineImport\": 1.")
            ])
        }
        return try decode(object: object, options: options)
    }

    public static func decode(
        data: Data,
        options: PipelineImportDecodingOptions = PipelineImportDecodingOptions()
    ) throws -> PipelineImport {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw PipelineImportDecodingError(issues: [
                PipelineImportIssue(path: "", message: "The data isn't a JSON object.")
            ])
        }
        return try decode(object: object, options: options)
    }

    public static func decode(
        object: [String: Any],
        options: PipelineImportDecodingOptions = PipelineImportDecodingOptions()
    ) throws -> PipelineImport {
        let log = IssueLog()
        let root = ObjectReader(values: object, path: "", log: log, calendar: options.calendar)
        root.checkKeys(rootKeys)

        if let version = root.int("pipelineImport", required: true), version != PipelineImport.currentVersion {
            log.add("pipelineImport", "must be \(PipelineImport.currentVersion); this version of Pipeline reads version \(PipelineImport.currentVersion) only.")
        }

        let source = root.object("source", required: true).flatMap(decodeSource)
        let itemReaders = root.objectArray("items", required: true)
        if itemReaders.isEmpty, root.has("items") {
            log.add("items", "is empty. Send at least one item.")
        }
        if itemReaders.count > PipelineImport.maxItems {
            log.add("items", "has \(itemReaders.count) items; send at most \(PipelineImport.maxItems) per import.")
        }
        let items = itemReaders.prefix(PipelineImport.maxItems).compactMap { decodeItem($0, options: options) }

        guard log.issues.isEmpty, let source else {
            throw PipelineImportDecodingError(issues: log.issues)
        }
        return PipelineImport(source: source, items: items)
    }

    // MARK: - Parts

    private static func decodeSource(_ reader: ObjectReader) -> PipelineImportSource? {
        reader.checkKeys(sourceKeys)
        let kind = reader.enumValue("kind", required: true, allowed: PipelineImportSource.Kind.allCases.map(\.rawValue))
            .flatMap(PipelineImportSource.Kind.init(rawValue:))
        let ref = reader.string("ref", required: true, maxLength: 500)
        let url = reader.string("url", maxLength: maxTextLength)
        let receivedAt = reader.date("receivedAt")?.date
        guard let kind, let ref else { return nil }
        return PipelineImportSource(kind: kind, ref: ref, url: url, receivedAt: receivedAt)
    }

    private static func decodeMatch(_ reader: ObjectReader) -> PipelineImportMatch {
        reader.checkKeys(matchKeys)
        var applicationID: UUID?
        if let raw = reader.string("applicationID", maxLength: 100) {
            applicationID = UUID(uuidString: raw)
            if applicationID == nil {
                reader.log.add(reader.childPath("applicationID"), "isn't an application id. Use one returned by find_applications, or leave it out.")
            }
        }
        let match = PipelineImportMatch(
            applicationID: applicationID,
            jobURL: reader.string("jobURL", maxLength: maxTextLength),
            company: reader.string("company", maxLength: 200),
            role: reader.string("role", maxLength: 300),
            contactEmail: reader.email("contactEmail")
        )
        if match.role != nil, match.company == nil, match.jobURL == nil, match.applicationID == nil {
            reader.log.add(reader.path, "names a role without a company. Add the company.")
        }
        return match
    }

    private static func decodeItem(_ reader: ObjectReader, options: PipelineImportDecodingOptions) -> PipelineImportItem? {
        guard let typeName = reader.enumValue("type", required: true, allowed: PipelineImportItemType.allCases.map(\.rawValue)),
              let type = PipelineImportItemType(rawValue: typeName)
        else {
            return nil
        }

        let key = reader.string("key", maxLength: 200)
        let match = reader.object("match").map(decodeMatch) ?? PipelineImportMatch()
        let evidence = reader.string("evidence", maxLength: maxEvidenceLength)
        let calendar = options.calendar

        func requireMatch() {
            if match.isEmpty {
                reader.log.add(reader.childPath("match"), "is needed so Pipeline knows which application this is about: give jobURL, company and role, or contactEmail.")
            }
        }

        reader.checkKeys(itemKeys(for: type))
        let payload: PipelineImportItem.Payload?
        switch type {
        case .application:
            var fields = PipelineImportItem.ApplicationFields(
                company: reader.string("company", maxLength: 200),
                role: reader.string("role", maxLength: 300),
                location: reader.string("location", maxLength: 300),
                jobURL: reader.string("jobURL", maxLength: maxTextLength),
                jobDescription: reader.string("jobDescription", maxLength: maxDescriptionLength),
                platform: reader.string("platform", maxLength: 100),
                postedAt: reader.date("postedAt").map { PipelineImportDate.resolved($0, defaultHour: 12, calendar: calendar) },
                deadline: reader.date("deadline").map { PipelineImportDate.resolved($0, defaultHour: 12, calendar: calendar) },
                applyQueue: reader.bool("applyQueue")
            )
            if let jobSource = reader.enumValue("jobSource", allowed: ["agent", "hr", "jobPortal", "companyWebsite", "referral"]) {
                fields.jobSource = jobSourceValue(jobSource)
            }
            if let salary = reader.object("salary") {
                salary.checkKeys(salaryKeys)
                fields.salaryMin = salary.int("min", range: 0...100_000_000)
                fields.salaryMax = salary.int("max", range: 0...100_000_000)
                fields.currency = salary.enumValue("currency", allowed: Currency.allCases.map(\.rawValue))
                    .flatMap(Currency.init(rawValue:))
                if let low = fields.salaryMin, let high = fields.salaryMax, low > high {
                    salary.log.add(salary.path, "has min above max.")
                }
            }
            if match.isEmpty, fields.jobURL == nil, fields.company == nil {
                reader.log.add(reader.path, "needs a company and role, or a jobURL.")
            }
            payload = .application(fields)

        case .status:
            requireMatch()
            let status = reader.string("status", required: true, maxLength: 100).flatMap {
                statusValue($0, customStatuses: options.customStatuses, reader: reader)
            }
            let occurredAt = reader.date("occurredAt").map { PipelineImportDate.resolved($0, defaultHour: 12, calendar: calendar) }
            payload = status.map { .status($0, occurredAt: occurredAt) }

        case .interview:
            requireMatch()
            let scheduled = reader.date("scheduledAt", required: true)
            if let scheduled, !scheduled.hasTime {
                reader.log.add(reader.childPath("scheduledAt"), "needs a time, like 2026-12-11T15:00.")
            }
            let stage = reader.string("stage", maxLength: 60).map(stageValue)
            let fields = scheduled.map {
                PipelineImportItem.InterviewFields(
                    stage: stage,
                    scheduledAt: $0.date,
                    durationMinutes: reader.int("durationMinutes", range: 5...720),
                    with: reader.stringArray("with", maxCount: 20, maxLength: 200),
                    location: reader.string("location", maxLength: maxTextLength),
                    notes: reader.string("notes", maxLength: maxTextLength)
                )
            }
            payload = fields.map { .interview($0) }

        case .contact:
            requireMatch()
            let fullName = reader.string("fullName", required: true, maxLength: 200)
            let role = reader.enumValue("role", allowed: ["recruiter", "hiringManager", "interviewer", "referrer", "other"])
                .map(ContactRole.init(rawValue:)) ?? .other
            let fields = fullName.map {
                PipelineImportItem.ContactFields(
                    fullName: $0,
                    email: reader.email("email"),
                    phone: reader.string("phone", maxLength: 50),
                    title: reader.string("title", maxLength: 200),
                    linkedInURL: reader.string("linkedInURL", maxLength: maxTextLength),
                    role: role
                )
            }
            payload = fields.map { .contact($0) }

        case .activity:
            requireMatch()
            let kind = reader.enumValue("kind", required: true, allowed: ["email", "call", "text", "note"])
                .map(ApplicationActivityKind.init(rawValue:))
            let occurredAt = reader.date("occurredAt", required: true)
                .map { PipelineImportDate.resolved($0, defaultHour: 12, calendar: calendar) }
            let subject = reader.string("subject", maxLength: 500)
            let summary = reader.string("summary", maxLength: maxTextLength)
            if kind == .email, subject == nil, summary == nil {
                reader.log.add(reader.path, "needs a subject or a summary.")
            } else if let kind, kind != .email, summary == nil {
                reader.log.add(reader.childPath("summary"), "is required for a \(kind.rawValue).")
            }
            if kind != .email, subject != nil {
                reader.log.add(reader.childPath("subject"), "is only for emails. Put it in the summary.")
            }
            if let kind, let occurredAt {
                payload = .activity(PipelineImportItem.ActivityFields(
                    kind: kind,
                    occurredAt: occurredAt,
                    subject: subject,
                    summary: summary,
                    contactEmail: reader.email("contactEmail"),
                    contactName: reader.string("contactName", maxLength: 200)
                ))
            } else {
                payload = nil
            }

        case .followUp:
            requireMatch()
            if !reader.has("date") {
                reader.log.add(reader.childPath("date"), "is required. Use null to clear the follow-up date.")
                payload = nil
            } else if reader.isNull("date") {
                payload = .followUp(nil)
            } else {
                payload = reader.date("date", required: true)
                    .map { .followUp(PipelineImportDate.resolved($0, defaultHour: 9, calendar: calendar)) }
            }

        case .task:
            requireMatch()
            let title = reader.string("title", required: true, maxLength: 300)
            let dueDate = reader.date("dueDate").map { PipelineImportDate.resolved($0, defaultHour: 9, calendar: calendar) }
            let notes = reader.string("notes", maxLength: maxTextLength)
            payload = title.map { .task(PipelineImportItem.TaskFields(title: $0, dueDate: dueDate, notes: notes)) }

        case .offer:
            requireMatch()
            let fields = PipelineImportItem.OfferFields(
                currency: reader.enumValue("currency", allowed: Currency.allCases.map(\.rawValue)).flatMap(Currency.init(rawValue:)),
                base: reader.int("base", range: 0...100_000_000),
                bonus: reader.int("bonus", range: 0...100_000_000),
                equity: reader.int("equity", range: 0...1_000_000_000),
                paidTimeOff: reader.string("paidTimeOff", maxLength: 300),
                remotePolicy: reader.string("remotePolicy", maxLength: 300)
            )
            if fields.base == nil, fields.bonus == nil, fields.equity == nil,
               fields.paidTimeOff == nil, fields.remotePolicy == nil {
                reader.log.add(reader.path, "has no offer details. Give base, bonus, equity, paidTimeOff or remotePolicy.")
            }
            payload = .offer(fields)
        }

        if (type == .status || type == .interview || type == .offer), evidence == nil {
            reader.log.add(reader.childPath("evidence"), "is required for \(type == .status ? "a" : "an") \(type.rawValue): quote the line from the source it came from.")
        }

        return payload.map { PipelineImportItem(key: key, match: match, payload: $0, evidence: evidence) }
    }

    // MARK: - Values

    private static func statusValue(_ raw: String, customStatuses: [String], reader: ObjectReader) -> ApplicationStatus? {
        let builtIn = ["saved", "applied", "interviewing", "offered", "rejected", "archived"]
        let folded = PipelineImportText.folded(raw)
        if builtIn.contains(folded) {
            return ApplicationStatus(rawValue: folded)
        }
        if let custom = customStatuses.first(where: { PipelineImportText.folded($0) == folded }) {
            return .custom(custom)
        }
        let allowed = (builtIn + customStatuses).joined(separator: ", ")
        reader.log.add(reader.childPath("status"), "\"\(raw)\" isn't a status in Pipeline. Use one of: \(allowed).")
        return nil
    }

    private static func stageValue(_ raw: String) -> InterviewStage {
        let identifiers: [String: InterviewStage] = [
            "phonescreen": .phoneScreen,
            "technicalround1": .technicalRound1,
            "technicalround2": .technicalRound2,
            "designchallenge": .designChallenge,
            "systemdesign": .systemDesign,
            "hrround": .hrRound,
            "finalround": .finalRound,
            "offerextended": .offerExtended
        ]
        return identifiers[raw.lowercased()] ?? InterviewStage(rawValue: raw)
    }

    private static func jobSourceValue(_ identifier: String) -> Source {
        switch identifier {
        case "agent": return .agent
        case "hr": return .hr
        case "companyWebsite": return .companyWebsite
        case "referral": return .referral
        default: return .jobPortal
        }
    }
}

// MARK: - Reading untyped JSON

private final class IssueLog {
    var issues: [PipelineImportIssue] = []

    func add(_ path: String, _ message: String) {
        issues.append(PipelineImportIssue(path: path, message: message))
    }
}

private struct ObjectReader {
    let values: [String: Any]
    let path: String
    let log: IssueLog
    let calendar: Calendar

    func childPath(_ key: String) -> String {
        path.isEmpty ? key : "\(path).\(key)"
    }

    func has(_ key: String) -> Bool { values[key] != nil }

    func isNull(_ key: String) -> Bool { values[key] is NSNull }

    func checkKeys(_ allowed: Set<String>) {
        for key in values.keys.sorted() where !allowed.contains(key) {
            log.add(childPath(key), "isn't a field here. Allowed: \(allowed.sorted().joined(separator: ", ")).")
        }
    }

    /// Nil when absent or null; refuses a value of the wrong type.
    private func present(_ key: String, required: Bool) -> Any? {
        guard let value = values[key], !(value is NSNull) else {
            if required { log.add(childPath(key), "is required.") }
            return nil
        }
        return value
    }

    func string(_ key: String, required: Bool = false, maxLength: Int) -> String? {
        guard let value = present(key, required: required) else { return nil }
        guard let text = value as? String else {
            log.add(childPath(key), "must be text.")
            return nil
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            if required { log.add(childPath(key), "is empty.") }
            return nil
        }
        if trimmed.count > maxLength {
            log.add(childPath(key), "is \(trimmed.count) characters; the limit is \(maxLength).")
            return nil
        }
        return trimmed
    }

    func email(_ key: String) -> String? {
        guard let value = string(key, maxLength: 320) else { return nil }
        guard value.range(of: #"^[^@\s]+@[^@\s]+\.[^@\s]+$"#, options: .regularExpression) != nil else {
            log.add(childPath(key), "\"\(value)\" isn't an email address.")
            return nil
        }
        return value.lowercased()
    }

    func enumValue(_ key: String, required: Bool = false, allowed: [String]) -> String? {
        guard let raw = string(key, required: required, maxLength: 100) else { return nil }
        if let found = allowed.first(where: { $0.caseInsensitiveCompare(raw) == .orderedSame }) {
            return found
        }
        log.add(childPath(key), "\"\(raw)\" isn't allowed. Use one of: \(allowed.joined(separator: ", ")).")
        return nil
    }

    func int(_ key: String, required: Bool = false, range: ClosedRange<Int>? = nil) -> Int? {
        guard let value = present(key, required: required) else { return nil }
        guard let number = value as? NSNumber, !Self.isBool(number),
              number.doubleValue.rounded() == number.doubleValue,
              abs(number.doubleValue) < 1e15
        else {
            log.add(childPath(key), "must be a whole number, like 150000.")
            return nil
        }
        let integer = number.intValue
        if let range, !range.contains(integer) {
            log.add(childPath(key), "must be between \(range.lowerBound) and \(range.upperBound).")
            return nil
        }
        return integer
    }

    func bool(_ key: String) -> Bool? {
        guard let value = present(key, required: false) else { return nil }
        guard let number = value as? NSNumber, Self.isBool(number) else {
            log.add(childPath(key), "must be true or false.")
            return nil
        }
        return number.boolValue
    }

    func date(_ key: String, required: Bool = false) -> PipelineImportDate.Parsed? {
        guard let raw = string(key, required: required, maxLength: 40) else { return nil }
        guard let parsed = PipelineImportDate.parse(raw, calendar: calendar) else {
            log.add(childPath(key), "\"\(raw)\" isn't a date. Use the user's local day, like 2026-12-11, or local time, like 2026-12-11T15:00.")
            return nil
        }
        return parsed
    }

    func object(_ key: String, required: Bool = false) -> ObjectReader? {
        guard let value = present(key, required: required) else { return nil }
        guard let dictionary = value as? [String: Any] else {
            log.add(childPath(key), "must be an object.")
            return nil
        }
        return ObjectReader(values: dictionary, path: childPath(key), log: log, calendar: calendar)
    }

    func objectArray(_ key: String, required: Bool = false) -> [ObjectReader] {
        guard let value = present(key, required: required) else { return [] }
        guard let array = value as? [Any] else {
            log.add(childPath(key), "must be a list.")
            return []
        }
        return array.enumerated().compactMap { index, element in
            let elementPath = "\(childPath(key))[\(index)]"
            guard let dictionary = element as? [String: Any] else {
                log.add(elementPath, "must be an object.")
                return nil
            }
            return ObjectReader(values: dictionary, path: elementPath, log: log, calendar: calendar)
        }
    }

    func stringArray(_ key: String, maxCount: Int, maxLength: Int) -> [String] {
        guard let value = present(key, required: false) else { return [] }
        guard let array = value as? [Any], array.allSatisfy({ $0 is String }) else {
            log.add(childPath(key), "must be a list of text.")
            return []
        }
        let strings = array.compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if strings.count > maxCount {
            log.add(childPath(key), "has \(strings.count) entries; the limit is \(maxCount).")
            return []
        }
        if strings.contains(where: { $0.count > maxLength }) {
            log.add(childPath(key), "has an entry over \(maxLength) characters.")
            return []
        }
        return strings
    }

    private static func isBool(_ number: NSNumber) -> Bool {
        CFGetTypeID(number) == CFBooleanGetTypeID()
    }
}
