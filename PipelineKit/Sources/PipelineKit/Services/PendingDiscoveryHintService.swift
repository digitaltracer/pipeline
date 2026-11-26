import Foundation

/// One job from a job-alert email, sent by the browser extension for the Discover inbox.
public struct PendingDiscoveryHint: Codable, Equatable, Sendable {
    /// Alert source → display name; each source's links must be on its own domain.
    public static let sourceNames: [String: String] = [
        "linkedin": "LinkedIn alert",
        "naukri": "Naukri alert",
        "indeed": "Indeed alert"
    ]
    private static let sourceDomains: [String: String] = [
        "linkedin": "linkedin.com",
        "naukri": "naukri.com",
        "indeed": "indeed.com"
    ]
    private static let maxFieldLength = 300
    private static let maxURLLength = 2048

    public var source: String
    public var postingID: String
    public var url: String
    public var title: String?
    public var company: String?
    public var location: String?
    public var receivedAt: Date?

    public init(
        source: String,
        postingID: String,
        url: String,
        title: String? = nil,
        company: String? = nil,
        location: String? = nil,
        receivedAt: Date? = nil
    ) {
        self.source = source
        self.postingID = postingID
        self.url = url
        self.title = title
        self.company = company
        self.location = location
        self.receivedAt = receivedAt
    }

    /// Validates one job from an extension message; nil when the source, ID or link isn't trustworthy.
    public init?(dictionary: [String: Any], receivedAt: Date) {
        guard let source = (dictionary["source"] as? String)?.lowercased(),
              let domain = Self.sourceDomains[source],
              let postingID = Self.cleaned(dictionary["postingID"]),
              postingID.range(of: "^[A-Za-z0-9_-]{1,120}$", options: .regularExpression) != nil,
              let url = Self.cleaned(dictionary["url"]), url.count <= Self.maxURLLength,
              let components = URLComponents(string: url),
              let scheme = components.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = components.host, URLHelpers.hostMatches(host, domain: domain)
        else {
            return nil
        }
        self.init(
            source: source,
            postingID: postingID,
            url: url,
            title: Self.cleaned(dictionary["title"]),
            company: Self.cleaned(dictionary["company"]),
            location: Self.cleaned(dictionary["location"]),
            receivedAt: receivedAt
        )
    }

    public var boardKey: String { "alert:\(source)" }
    public var sourceKey: String { "\(boardKey):\(postingID)" }
    public var sourceName: String { Self.sourceNames[source] ?? "Job alert" }

    /// Only the fields the email showed; the description stays empty and scoring treats it as unknown.
    public var discoveryPayload: DiscoveredPostingPayload {
        DiscoveredPostingPayload(
            provider: nil,
            origin: .alert,
            sourceName: sourceName,
            boardKey: boardKey,
            postingID: postingID,
            url: url,
            title: title ?? "",
            companyName: company,
            locationText: location,
            descriptionText: "",
            descriptionIsSnippet: true
        )
    }

    private static func cleaned(_ value: Any?) -> String? {
        guard let text = JobBoardText.nonEmpty(value as? String) else { return nil }
        return String(text.prefix(maxFieldLength))
    }
}

public enum PendingDiscoveryHintError: LocalizedError, Equatable {
    case storageUnavailable
    case tooManyHints(limit: Int)
    case noJobs

    public var errorDescription: String? {
        switch self {
        case .storageUnavailable:
            return "Pipeline shared storage is unavailable."
        case .tooManyHints(let limit):
            return "Pipeline already has \(limit) alert jobs waiting. Open Pipeline so Discover can import them, then send this alert again."
        case .noJobs:
            return "No job links were found in this alert."
        }
    }
}

/// App-group queue of job-alert hints; the app drains it into the discovery store.
public enum PendingDiscoveryHintService {
    private static let hintsKey = "PendingDiscoveryHintService.hints"
    public static let maxHintCount = 500

    public static var sharedDefaults: UserDefaults? {
        UserDefaults(suiteName: SharedContainer.appGroupID)
    }

    /// Replaces hints with the same source key and refuses, keeping what's queued, when the batch would pass the cap.
    @discardableResult
    public static func enqueue(_ newHints: [PendingDiscoveryHint], in defaults: UserDefaults? = sharedDefaults) throws -> Int {
        guard !newHints.isEmpty else { throw PendingDiscoveryHintError.noJobs }
        guard let defaults else { throw PendingDiscoveryHintError.storageUnavailable }

        var batch: [PendingDiscoveryHint] = []
        var batchKeys = Set<String>()
        for hint in newHints.reversed() where batchKeys.insert(hint.sourceKey).inserted {
            batch.insert(hint, at: 0)
        }

        var hints = loadAll(in: defaults)
        hints.removeAll { batchKeys.contains($0.sourceKey) }
        hints.append(contentsOf: batch)

        guard hints.count <= maxHintCount else {
            throw PendingDiscoveryHintError.tooManyHints(limit: maxHintCount)
        }
        defaults.set(try JSONEncoder().encode(hints), forKey: hintsKey)
        return hints.count
    }

    public static func loadAll(in defaults: UserDefaults? = sharedDefaults) -> [PendingDiscoveryHint] {
        guard let defaults, let data = defaults.data(forKey: hintsKey) else { return [] }
        return (try? JSONDecoder().decode([PendingDiscoveryHint].self, from: data)) ?? []
    }

    /// Re-reads storage so hints queued while the app was importing survive.
    public static func remove(sourceKeys: Set<String>, in defaults: UserDefaults? = sharedDefaults) {
        guard let defaults, !sourceKeys.isEmpty else { return }
        var hints = loadAll(in: defaults)
        hints.removeAll { sourceKeys.contains($0.sourceKey) }
        if let data = try? JSONEncoder().encode(hints) {
            defaults.set(data, forKey: hintsKey)
        }
    }

    /// Handles the extension's `alert-import` message for both the Chrome native host and the Safari handler.
    public static func importResponse(
        for message: [String: Any],
        now: Date = Date(),
        in defaults: UserDefaults? = sharedDefaults
    ) -> [String: Any] {
        let jobs = message["jobs"] as? [[String: Any]] ?? []
        let hints = jobs.compactMap { PendingDiscoveryHint(dictionary: $0, receivedAt: now) }
        do {
            let queued = try enqueue(hints, in: defaults)
            return ["success": true, "imported": hints.count, "skipped": jobs.count - hints.count, "queued": queued]
        } catch {
            return ["success": false, "error": error.localizedDescription]
        }
    }
}
