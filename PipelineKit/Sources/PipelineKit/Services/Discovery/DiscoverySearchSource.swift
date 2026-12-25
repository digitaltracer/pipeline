import Foundation

public struct DiscoverySearchResult: Hashable, Sendable {
    public let postings: [DiscoveredPostingPayload]
    public let isComplete: Bool
    /// Entries the source deliberately passed over, such as deleted or unparseable comments.
    public let skippedCount: Int

    public init(postings: [DiscoveredPostingPayload], isComplete: Bool, skippedCount: Int = 0) {
        self.postings = postings
        self.isComplete = isComplete
        self.skippedCount = skippedCount
    }
}

public enum DiscoverySearchSourceError: Error, LocalizedError, Equatable {
    case missingTargetTitle
    case noHiringThread
    /// Reported as a settings hint rather than a failure.
    case missingCredentials
    case credentialsRejected

    public var errorDescription: String? {
        switch self {
        case .missingTargetTitle:
            return "Add a target title in Settings > Search profile to search this source."
        case .noHiringThread:
            return "Couldn't find a recent \u{201C}Who is hiring?\u{201D} thread."
        case .missingCredentials:
            return "Add your app ID and key in Settings > Search profile to use this source."
        case .credentialsRejected:
            return "The app ID or key was rejected. Check them in Settings > Search profile."
        }
    }
}

/// A job feed or search API queried by the profile; its postings get origin `search` and never follow board rules.
public protocol DiscoverySearchSource: Sendable {
    /// Stable identifier; the pseudo board key is `search:<id>`.
    var id: String { get }
    var displayName: String { get }
    var attributionURL: URL { get }
    /// The shortest gap between fetches that the source's usage guidance allows.
    var minimumInterval: TimeInterval { get }

    func fetch(
        profile: DiscoverySearchProfile,
        preferences: JobMatchPreferences,
        transport: @escaping JobBoardTransport
    ) async throws -> DiscoverySearchResult
}

public extension DiscoverySearchSource {
    var boardKey: String { "search:\(id)" }
}

public enum DiscoverySearchSources {
    /// The shared transport allows the largest cap any source needs; each source's client enforces its own.
    public static let transportMaxResponseBytes = HackerNewsSearchSource.maxResponseBytes

    /// Source id → last successful fetch, shared by the app and the background runner.
    public static func lastFetchDates(in defaults: UserDefaults = DiscoverySharedState.defaults) -> [String: Date] {
        defaults.dictionary(forKey: Constants.UserDefaultsKeys.discoverySearchSourceLastFetchAt) as? [String: Date] ?? [:]
    }

    public static func recordFetches(_ sourceIDs: Set<String>, at date: Date, in defaults: UserDefaults = DiscoverySharedState.defaults) {
        guard !sourceIDs.isEmpty else { return }
        var dates = lastFetchDates(in: defaults)
        for id in sourceIDs {
            dates[id] = date
        }
        defaults.set(dates, forKey: Constants.UserDefaultsKeys.discoverySearchSourceLastFetchAt)
    }

    static func isDue(_ source: any DiscoverySearchSource, lastFetchedAt: Date?, now: Date) -> Bool {
        guard let lastFetchedAt else { return true }
        return now.timeIntervalSince(lastFetchedAt) >= source.minimumInterval
    }
}
