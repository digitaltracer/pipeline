import Foundation

/// An AI call that got no answer and waits for a better moment. An outage never uses up its tries; a timeout does,
/// because the service may already have charged for it.
public struct AIRetryState: Codable, Equatable, Sendable {
    static let maxTimeouts = 3
    static let longestPause: TimeInterval = 15 * 60
    /// Doubles with each try. The UI tour shortens it.
    nonisolated(unsafe) public static var firstPause: TimeInterval = 60

    var tries: Int
    var timeouts: Int
    var lastTryAt: Date
    /// What to tell the user while it waits.
    public var message: String

    /// Out of tries: from here on it is a failure like any other.
    public var isExhausted: Bool { timeouts >= Self.maxTimeouts }

    /// When the pause after the last try ends; nil when there is no next try.
    public var nextTryAt: Date? {
        isExhausted ? nil : lastTryAt.addingTimeInterval(min(Self.firstPause * pow(2, Double(min(tries, 10) - 1)), Self.longestPause))
    }

    public func isDue(now: Date = Date()) -> Bool {
        // A last try in the future means the clock was changed.
        nextTryAt.map { now >= $0 || now < lastTryAt } ?? false
    }

    /// Nil when the service did answer, so trying again would get the same answer.
    public static func after(_ error: Error, previous: AIRetryState?, now: Date = Date()) -> AIRetryState? {
        guard let error = error as? AIServiceError, error.isTransient else { return nil }
        var state = previous ?? AIRetryState(tries: 0, timeouts: 0, lastTryAt: now, message: "")
        state.tries += 1
        state.lastTryAt = now
        state.message = error.localizedDescription
        if error.isTimeout {
            state.timeouts += 1
            if state.isExhausted { state.message += " Pipeline tried \(maxTimeouts) times and stopped, because each try may have been charged." }
        }
        return state
    }

    /// Whether a stored failure was an outage. Versions before this one stored outages as permanent failures, as text only.
    public static func isOutage(_ message: String?) -> Bool {
        guard let message else { return false }
        if message.contains(AIServiceError.notResponding) || message.contains(AIServiceError.turningAway) { return true }
        if message.hasPrefix("Network error:") {
            // A timeout, which those versions stored by its number, may have been charged for.
            return !message.localizedCaseInsensitiveContains("timed out") && !message.contains("\(URLError.timedOut.rawValue)")
        }
        return message.hasPrefix("API error: HTTP 5") || message.hasPrefix("API error: [5") || message.hasPrefix("Rate limited.")
    }
}

/// Which jobs' first automatic scores are waiting, kept between launches on this device.
public struct AIRetryLog {
    private let defaults: UserDefaults
    private static let key = "matchScoringRetries"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public subscript(id: UUID) -> AIRetryState? {
        get { all[id.uuidString] }
        nonmutating set {
            var states = all
            states[id.uuidString] = newValue
            defaults.set(try? JSONEncoder().encode(states), forKey: Self.key)
        }
    }

    private var all: [String: AIRetryState] {
        defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([String: AIRetryState].self, from: $0) } ?? [:]
    }
}
