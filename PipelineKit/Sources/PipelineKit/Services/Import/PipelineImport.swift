import Foundation

/// A batch of records an assistant read from one source, such as an email, an invite or a job page.
public struct PipelineImport: Sendable, Equatable {
    public static let currentVersion = 1
    public static let maxItems = 50

    public var source: PipelineImportSource
    public var items: [PipelineImportItem]

    public init(source: PipelineImportSource, items: [PipelineImportItem]) {
        self.source = source
        self.items = items
    }
}

public struct PipelineImportSource: Sendable, Equatable {
    public enum Kind: String, Sendable, CaseIterable {
        case email
        case calendar
        case web
        case linkedin
        case other
    }

    public var kind: Kind
    public var ref: String
    public var url: String?
    public var receivedAt: Date?

    public init(kind: Kind, ref: String, url: String? = nil, receivedAt: Date? = nil) {
        self.kind = kind
        self.ref = ref
        self.url = url
        self.receivedAt = receivedAt
    }

    /// Receipts are stored under this, so the same message sent twice is recognised.
    public var key: String { "\(kind.rawValue):\(ref)" }
}

/// Keys an assistant can see in the source; never Pipeline's ids, except one returned by a read tool.
public struct PipelineImportMatch: Sendable, Equatable {
    public var applicationID: UUID?
    public var jobURL: String?
    public var company: String?
    public var role: String?
    public var contactEmail: String?

    public init(
        applicationID: UUID? = nil,
        jobURL: String? = nil,
        company: String? = nil,
        role: String? = nil,
        contactEmail: String? = nil
    ) {
        self.applicationID = applicationID
        self.jobURL = jobURL
        self.company = company
        self.role = role
        self.contactEmail = contactEmail
    }

    public var isEmpty: Bool {
        applicationID == nil && jobURL == nil && company == nil && role == nil && contactEmail == nil
    }

    /// Part of each receipt key, so one email that mentions two applications keeps both.
    var fingerprint: String {
        if let applicationID { return applicationID.uuidString.lowercased() }
        if let jobURL { return PipelineImportText.normalizedURL(jobURL) }
        if let company {
            return [CompanyProfile.normalizedName(from: company), PipelineImportText.folded(role ?? "")]
                .joined(separator: "|")
        }
        return contactEmail.map(PipelineImportText.folded) ?? ""
    }
}

public enum PipelineImportItemType: String, Sendable, CaseIterable {
    case application
    case status
    case interview
    case contact
    case activity
    case followUp
    case task
    case offer
}

public struct PipelineImportItem: Sendable, Equatable {
    public struct ApplicationFields: Sendable, Equatable {
        public var company: String?
        public var role: String?
        public var location: String?
        public var jobURL: String?
        public var jobDescription: String?
        public var salaryMin: Int?
        public var salaryMax: Int?
        public var currency: Currency?
        public var platform: String?
        public var jobSource: Source?
        public var postedAt: Date?
        public var deadline: Date?
        public var applyQueue: Bool?

        public init(
            company: String? = nil,
            role: String? = nil,
            location: String? = nil,
            jobURL: String? = nil,
            jobDescription: String? = nil,
            salaryMin: Int? = nil,
            salaryMax: Int? = nil,
            currency: Currency? = nil,
            platform: String? = nil,
            jobSource: Source? = nil,
            postedAt: Date? = nil,
            deadline: Date? = nil,
            applyQueue: Bool? = nil
        ) {
            self.company = company
            self.role = role
            self.location = location
            self.jobURL = jobURL
            self.jobDescription = jobDescription
            self.salaryMin = salaryMin
            self.salaryMax = salaryMax
            self.currency = currency
            self.platform = platform
            self.jobSource = jobSource
            self.postedAt = postedAt
            self.deadline = deadline
            self.applyQueue = applyQueue
        }
    }

    public struct InterviewFields: Sendable, Equatable {
        public var stage: InterviewStage?
        public var scheduledAt: Date
        public var durationMinutes: Int?
        public var with: [String]
        public var location: String?
        public var notes: String?

        public init(
            stage: InterviewStage? = nil,
            scheduledAt: Date,
            durationMinutes: Int? = nil,
            with: [String] = [],
            location: String? = nil,
            notes: String? = nil
        ) {
            self.stage = stage
            self.scheduledAt = scheduledAt
            self.durationMinutes = durationMinutes
            self.with = with
            self.location = location
            self.notes = notes
        }
    }

    public struct ContactFields: Sendable, Equatable {
        public var fullName: String
        public var email: String?
        public var phone: String?
        public var title: String?
        public var linkedInURL: String?
        public var role: ContactRole

        public init(
            fullName: String,
            email: String? = nil,
            phone: String? = nil,
            title: String? = nil,
            linkedInURL: String? = nil,
            role: ContactRole = .other
        ) {
            self.fullName = fullName
            self.email = email
            self.phone = phone
            self.title = title
            self.linkedInURL = linkedInURL
            self.role = role
        }
    }

    public struct ActivityFields: Sendable, Equatable {
        public var kind: ApplicationActivityKind
        public var occurredAt: Date
        public var subject: String?
        public var summary: String?
        public var contactEmail: String?
        public var contactName: String?

        public init(
            kind: ApplicationActivityKind,
            occurredAt: Date,
            subject: String? = nil,
            summary: String? = nil,
            contactEmail: String? = nil,
            contactName: String? = nil
        ) {
            self.kind = kind
            self.occurredAt = occurredAt
            self.subject = subject
            self.summary = summary
            self.contactEmail = contactEmail
            self.contactName = contactName
        }
    }

    public struct TaskFields: Sendable, Equatable {
        public var title: String
        public var dueDate: Date?
        public var notes: String?

        public init(title: String, dueDate: Date? = nil, notes: String? = nil) {
            self.title = title
            self.dueDate = dueDate
            self.notes = notes
        }
    }

    public struct OfferFields: Sendable, Equatable {
        public var currency: Currency?
        public var base: Int?
        public var bonus: Int?
        public var equity: Int?
        public var paidTimeOff: String?
        public var remotePolicy: String?

        public init(
            currency: Currency? = nil,
            base: Int? = nil,
            bonus: Int? = nil,
            equity: Int? = nil,
            paidTimeOff: String? = nil,
            remotePolicy: String? = nil
        ) {
            self.currency = currency
            self.base = base
            self.bonus = bonus
            self.equity = equity
            self.paidTimeOff = paidTimeOff
            self.remotePolicy = remotePolicy
        }
    }

    public enum Payload: Sendable, Equatable {
        case application(ApplicationFields)
        case status(ApplicationStatus, occurredAt: Date?)
        case interview(InterviewFields)
        case contact(ContactFields)
        case activity(ActivityFields)
        /// Nil clears the follow-up date.
        case followUp(Date?)
        case task(TaskFields)
        case offer(OfferFields)
    }

    /// Chosen by the sender to name this item within its source; overrides the derived receipt key.
    public var key: String?
    public var match: PipelineImportMatch
    public var payload: Payload
    public var evidence: String?

    public init(key: String? = nil, match: PipelineImportMatch = PipelineImportMatch(), payload: Payload, evidence: String? = nil) {
        self.key = key
        self.match = match
        self.payload = payload
        self.evidence = evidence
    }

    public var type: PipelineImportItemType {
        switch payload {
        case .application: return .application
        case .status: return .status
        case .interview: return .interview
        case .contact: return .contact
        case .activity: return .activity
        case .followUp: return .followUp
        case .task: return .task
        case .offer: return .offer
        }
    }

    /// An application item matches on its own URL, company and role when it names no match.
    public var effectiveMatch: PipelineImportMatch {
        guard match.isEmpty, case .application(let fields) = payload else { return match }
        return PipelineImportMatch(jobURL: fields.jobURL, company: fields.company, role: fields.role)
    }

    /// The same item read from the same source twice gets the same key, even if the wording differs.
    public var receiptKey: String {
        if let key { return "key:\(key)" }
        let detail: String
        switch payload {
        case .application, .followUp, .offer:
            detail = ""
        case .status(let status, _):
            detail = PipelineImportText.folded(status.rawValue)
        case .interview(let fields):
            detail = PipelineImportDate.minuteStamp(fields.scheduledAt)
        case .contact(let fields):
            detail = fields.email.map(PipelineImportText.folded) ?? PipelineImportText.folded(fields.fullName)
        case .activity(let fields):
            detail = fields.kind.rawValue
        case .task(let fields):
            detail = PipelineImportText.folded(fields.title)
        }
        return [type.rawValue, detail, effectiveMatch.fingerprint].joined(separator: ":")
    }
}

enum PipelineImportText {
    static func folded(_ value: String) -> String {
        value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
    }

    static func normalizedURL(_ value: String) -> String {
        var trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        return trimmed
    }
}

/// Dates arrive as the user's local day (2026-12-11) or local time (2026-12-11T15:00).
public enum PipelineImportDate {
    public struct Parsed: Sendable, Equatable {
        public let date: Date
        public let hasTime: Bool
    }

    public static func parse(_ raw: String, calendar: Calendar = .current) -> Parsed? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)

        if value.hasSuffix("Z") || value.range(of: #"[+-]\d{2}:?\d{2}$"#, options: .regularExpression) != nil {
            // Models often leave out the seconds, which the ISO formatter requires.
            let withSeconds = value.replacingOccurrences(
                of: #"(T\d{2}:\d{2})(Z|[+-]\d{2}:?\d{2})$"#, with: "$1:00$2", options: .regularExpression
            )
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime]
            if let date = formatter.date(from: withSeconds) { return Parsed(date: date, hasTime: true) }
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = formatter.date(from: value) { return Parsed(date: date, hasTime: true) }
            return nil
        }

        let pattern = #"^(\d{4})-(\d{2})-(\d{2})(?:[T ](\d{2}):(\d{2})(?::(\d{2}))?)?$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value))
        else { return nil }

        func component(_ index: Int) -> Int? {
            guard let range = Range(match.range(at: index), in: value) else { return nil }
            return Int(value[range])
        }

        var components = DateComponents()
        components.calendar = calendar
        components.timeZone = calendar.timeZone
        components.year = component(1)
        components.month = component(2)
        components.day = component(3)
        let hour = component(4)
        components.hour = hour ?? 0
        components.minute = component(5) ?? 0
        components.second = component(6) ?? 0

        guard components.isValidDate(in: calendar), let date = calendar.date(from: components) else { return nil }
        return Parsed(date: date, hasTime: hour != nil)
    }

    /// A date-only value placed at a fixed hour, so it lands on the intended day in any time zone the app shows it in.
    static func resolved(_ parsed: Parsed, defaultHour: Int, calendar: Calendar) -> Date {
        guard !parsed.hasTime else { return parsed.date }
        return calendar.date(bySettingHour: defaultHour, minute: 0, second: 0, of: parsed.date) ?? parsed.date
    }

    static func minuteStamp(_ date: Date) -> String {
        String(Int(date.timeIntervalSince1970 / 60))
    }
}
