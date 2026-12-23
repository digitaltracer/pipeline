import Foundation

/// What the user shared, written down before anything is read or looked up.
public struct SharedJobCapture: Codable, Equatable, Identifiable, Sendable {
    /// Also the id of the application it becomes, so the same capture can't be saved twice.
    public let id: UUID
    public var url: String?
    /// Text the other app handed over: a page's text from Safari, a selection or a message.
    public var text: String?
    public var createdAt: Date

    public init(id: UUID = UUID(), url: String? = nil, text: String? = nil, createdAt: Date = Date()) {
        self.id = id
        self.url = url
        self.text = text
        self.createdAt = createdAt
    }
}

/// The fields read from a posting. An empty company or role means the posting didn't say.
public struct SharedJobDetails: Codable, Equatable, Sendable {
    public var company: String
    public var role: String
    public var location: String
    public var description: String
    public var salaryMin: Int?
    public var salaryMax: Int?
    public var currency: Currency

    public init(
        company: String = "", role: String = "", location: String = "", description: String = "",
        salaryMin: Int? = nil, salaryMax: Int? = nil, currency: Currency = .usd
    ) {
        self.company = company
        self.role = role
        self.location = location
        self.description = description
        self.salaryMin = salaryMin
        self.salaryMax = salaryMax
        self.currency = currency
    }
}

/// One AI request, kept so the app can add it to AI spend.
public struct SharedJobAICall: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var feature: AIUsageFeature
    public var providerID: String
    public var model: String
    public var usage: AIUsageMetrics?
    public var errorMessage: String?
    public var startedAt: Date
    public var finishedAt: Date
}

/// What reading a capture gave. Saved after the details, and again once there is a score.
public struct SharedJobReading: Codable, Equatable, Sendable {
    public enum Outcome: String, Codable, Sendable {
        case read
        /// The page is blocked, or holds no job posting. It isn't fetched again.
        case unreadable
        /// The AI call failed. The app tries again when no answer came (`retry`), never after a refusal.
        case failed
    }

    static let refused = 3

    public var outcome: Outcome
    public var details: SharedJobDetails?
    public var score: JobMatchAssessmentDraft?
    public var resumeRevisionID: UUID?
    public var calls: [SharedJobAICall]
    /// `refused` after a refusal. Earlier versions counted outages here too, up to the same number.
    var failedAttempts: Int
    /// Set while the AI service gives no answer: when to try again and what to say. With details present, the score waits.
    public var retry: AIRetryState?
    /// Why the last AI call failed. With details present, it is the scoring that failed.
    public var problem: String?
    /// The fetched page after a failed AI call, so the link isn't fetched twice.
    public var pageText: String?

    /// How far the reading got; the app applies each step once.
    var step: Int {
        switch outcome {
        case .failed:
            if let retry { return retry.isExhausted ? 2 : 0 }
            return failedAttempts >= Self.refused && !AIRetryState.isOutage(problem) ? 2 : 0
        case .unreadable: return 1
        case .read: return score == nil && problem == nil ? 1 : 2
        }
    }

    public init(
        outcome: Outcome, details: SharedJobDetails? = nil, score: JobMatchAssessmentDraft? = nil,
        resumeRevisionID: UUID? = nil, calls: [SharedJobAICall] = [], failedAttempts: Int = 0, problem: String? = nil,
        retry: AIRetryState? = nil, pageText: String? = nil
    ) {
        self.retry = retry
        self.problem = problem
        self.failedAttempts = failedAttempts
        self.pageText = pageText
        self.outcome = outcome
        self.details = details
        self.score = score
        self.resumeRevisionID = resumeRevisionID
        self.calls = calls
    }
}

/// The app's note that a capture is in the store.
public struct SharedJobReceipt: Codable, Equatable, Sendable {
    public var applicationID: UUID
    /// False when the job was already tracked, so Undo leaves that application alone.
    public var isOwnApplication: Bool
    /// The application as this capture left it; a different one means the user changed it.
    public var fingerprint: String
    public var savedAt: Date
    /// The last `SharedJobReading.step` put into the application.
    public var appliedStep: Int
}

/// The search cycle that saving a shared job created or reopened, kept so Undo can put it back.
struct SharedJobCycleChange: Codable, Equatable {
    var cycleID: UUID
    /// False when the cycle is new.
    var wasReopened: Bool
    var previousEndDate: Date?
    var changedAt: Date
}

/// Captures from the share panel, one folder each in the app group. Every file has one writer, so the panel and
/// the app can stop at any point, or run together, without overwriting each other.
public struct SharedJobQueue: Sendable {
    /// How long the app leaves a capture alone after the panel last said it is reading.
    public static let readingLease: TimeInterval = 45
    /// Kept after saving so Undo still works in a panel left open.
    static let keptAfterSaving: TimeInterval = 24 * 60 * 60

    private enum File: String {
        case capture = "capture.json"      // panel
        case working = "working.json"      // panel
        case reading = "reading.json"      // panel, or the app once the panel's lease is over
        case undo = "undo"                 // panel
        case saved = "saved.json"          // app
    }

    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    /// Nil when the app group isn't available, which a wrongly signed build causes.
    public static var shared: SharedJobQueue? {
        #if DEBUG && targetEnvironment(simulator)
        if let tour = SharePanelTour.current { return SharedJobQueue(root: tour.queueRoot) }
        #endif
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SharedContainer.appGroupID)
            .map { SharedJobQueue(root: $0.appendingPathComponent("SharedJobs", isDirectory: true)) }
    }

    // MARK: - Panel

    public func save(_ capture: SharedJobCapture) throws {
        try FileManager.default.createDirectory(at: folder(capture.id), withIntermediateDirectories: true)
        try write(capture, .capture, capture.id)
    }

    public func markReading(_ id: UUID, now: Date = Date()) {
        try? write(now, .working, id)
    }

    public func stopReading(_ id: UUID) {
        try? FileManager.default.removeItem(at: url(.working, id))
    }

    public func markUndone(_ id: UUID) throws {
        try Data().write(to: url(.undo, id), options: .atomic)
    }

    // MARK: - Both

    public func saveReading(_ reading: SharedJobReading, for id: UUID) throws {
        try write(reading, .reading, id)
    }

    /// Oldest first. A folder without a readable capture was stopped before anything was saved.
    public func captures() -> [SharedJobCapture] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return folders
            .compactMap { UUID(uuidString: $0.lastPathComponent) }
            .compactMap { read(SharedJobCapture.self, .capture, $0) }
            .sorted { $0.createdAt < $1.createdAt }
    }

    public func reading(for id: UUID) -> SharedJobReading? { read(SharedJobReading.self, .reading, id) }
    public func receipt(for id: UUID) -> SharedJobReceipt? { read(SharedJobReceipt.self, .saved, id) }
    public func isUndone(_ id: UUID) -> Bool { FileManager.default.fileExists(atPath: url(.undo, id).path) }

    /// True while a panel is reading this capture, so the app doesn't pay for the same job at the same time.
    public func isBeingRead(_ id: UUID, now: Date = Date()) -> Bool {
        guard let last = read(Date.self, .working, id) else { return false }
        return abs(now.timeIntervalSince(last)) < Self.readingLease
    }

    /// An earlier capture of the same link that the app hasn't saved yet. Once it has, only the store knows whether
    /// the job is still tracked: the user may have deleted it since.
    public func earlierCapture(ofSameLinkAs capture: SharedJobCapture) -> SharedJobCapture? {
        guard let link = DiscoveryURLCanonicalizer.canonical(capture.url) else { return nil }
        return captures().first { other in
            other.id != capture.id && !isUndone(other.id) && receipt(for: other.id) == nil
                && DiscoveryURLCanonicalizer.canonical(other.url) == link
        }
    }

    // MARK: - App

    func markSaved(_ receipt: SharedJobReceipt, for id: UUID) throws {
        try write(receipt, .saved, id)
    }

    private var cycleChangeURL: URL { root.appendingPathComponent("cycle.json") }

    /// One for the whole queue, since jobs shared later join the same cycle.
    var cycleChange: SharedJobCycleChange? {
        guard let data = try? Data(contentsOf: cycleChangeURL) else { return nil }
        return try? JSONDecoder().decode(SharedJobCycleChange.self, from: data)
    }

    func setCycleChange(_ change: SharedJobCycleChange?) throws {
        guard let change else {
            try? FileManager.default.removeItem(at: cycleChangeURL)
            return
        }
        try JSONEncoder().encode(change).write(to: cycleChangeURL, options: .atomic)
    }

    func holds(_ id: UUID) -> Bool { FileManager.default.fileExists(atPath: url(.capture, id).path) }

    func remove(_ id: UUID) {
        try? FileManager.default.removeItem(at: folder(id))
    }

    // MARK: - Files

    private func folder(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }
    private func url(_ file: File, _ id: UUID) -> URL { folder(id).appendingPathComponent(file.rawValue) }

    private func write<Value: Encodable>(_ value: Value, _ file: File, _ id: UUID) throws {
        try JSONEncoder().encode([value]).write(to: url(file, id), options: .atomic)
    }

    private func read<Value: Decodable>(_ type: Value.Type, _ file: File, _ id: UUID) -> Value? {
        guard let data = try? Data(contentsOf: url(file, id)) else { return nil }
        return try? JSONDecoder().decode([Value].self, from: data).first
    }
}
