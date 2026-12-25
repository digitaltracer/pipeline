import CryptoKit
import Foundation
import SwiftData

/// A posting found on a watched board, a search source or a job alert. Lives only in the on-device discovery store, never in the synced one.
@Model
public final class DiscoveredJob {
    @Attribute(.unique) public var sourceKey: String = ""
    public private(set) var providerRawValue: String = JobBoardProvider.greenhouse.rawValue
    public private(set) var originRawValue: String = DiscoveryOrigin.board.rawValue
    public var sourceName: String?
    public var attributionURL: String?
    /// Pseudo key such as `search:remotive` for postings that don't come from a board.
    public var boardKey: String = ""
    public var postingID: String = ""

    public var url: String = ""
    public var title: String = ""
    public var companyName: String?
    public var locationText: String?
    public var descriptionText: String = ""
    public var descriptionIsSnippet: Bool = false
    public var postedAt: Date?
    public var compensationText: String?
    public var contentHash: String = ""

    public var firstSeenAt: Date = Date()
    public var lastSeenAt: Date = Date()
    public var closedAt: Date?
    public var consecutiveMisses: Int = 0

    public private(set) var stateRawValue: String = DiscoveredJobState.new.rawValue
    public var localScore: Int = 0
    public private(set) var eligibilityRawValue: String = DiscoveryEligibility.unknown.rawValue

    public var watchedCompanyID: UUID?
    public var savedApplicationID: UUID?
    /// Set by cross-source dedupe to the posting this one repeats.
    public var duplicateOfSourceKey: String?

    public init(
        payload: DiscoveredPostingPayload,
        watchedCompanyID: UUID? = nil,
        state: DiscoveredJobState = .new,
        eligibility: DiscoveryEligibility = .unknown,
        localScore: Int = 0,
        seenAt: Date = Date()
    ) {
        self.sourceKey = payload.sourceKey
        self.providerRawValue = payload.provider?.rawValue ?? ""
        self.originRawValue = payload.origin.rawValue
        self.sourceName = payload.sourceName
        self.attributionURL = payload.attributionURL
        self.boardKey = payload.boardKey
        self.postingID = payload.postingID
        self.url = payload.url
        self.title = payload.title
        self.companyName = payload.companyName
        self.locationText = payload.locationText
        self.descriptionText = payload.descriptionText
        self.descriptionIsSnippet = payload.descriptionIsSnippet
        self.postedAt = payload.postedAt
        self.compensationText = payload.compensationText
        self.contentHash = Self.makeContentHash(for: payload)
        self.firstSeenAt = seenAt
        self.lastSeenAt = seenAt
        self.stateRawValue = state.rawValue
        self.localScore = localScore
        self.eligibilityRawValue = eligibility.rawValue
        self.watchedCompanyID = watchedCompanyID
    }

    public var provider: JobBoardProvider? {
        JobBoardProvider(rawValue: providerRawValue)
    }

    public var origin: DiscoveryOrigin {
        DiscoveryOrigin(rawValue: originRawValue) ?? .board
    }

    public var state: DiscoveredJobState {
        get { DiscoveredJobState(rawValue: stateRawValue) ?? .new }
        set { stateRawValue = newValue.rawValue }
    }

    public var eligibility: DiscoveryEligibility {
        get { DiscoveryEligibility(rawValue: eligibilityRawValue) ?? .unknown }
        set { eligibilityRawValue = newValue.rawValue }
    }

    public var isOpen: Bool {
        closedAt == nil
    }

    public var payload: DiscoveredPostingPayload? {
        if origin == .board && provider == nil {
            return nil
        }
        return DiscoveredPostingPayload(
            provider: provider,
            origin: origin,
            sourceName: sourceName,
            attributionURL: attributionURL,
            boardKey: boardKey,
            postingID: postingID,
            url: url,
            title: title,
            companyName: companyName,
            locationText: locationText,
            descriptionText: descriptionText,
            descriptionIsSnippet: descriptionIsSnippet,
            postedAt: postedAt,
            compensationText: compensationText
        )
    }

    /// Refreshes the posting fields from a newer fetch; returns true when the content hash changed.
    @discardableResult
    public func updateContent(from payload: DiscoveredPostingPayload) -> Bool {
        url = payload.url
        title = payload.title
        companyName = payload.companyName
        locationText = payload.locationText
        descriptionText = payload.descriptionText
        descriptionIsSnippet = payload.descriptionIsSnippet
        postedAt = payload.postedAt
        compensationText = payload.compensationText
        sourceName = payload.sourceName
        attributionURL = payload.attributionURL

        let newHash = Self.makeContentHash(for: payload)
        guard newHash != contentHash else { return false }
        contentHash = newHash
        return true
    }

    /// SHA-256 over title, location and description; the separator keeps field boundaries unambiguous.
    public static func makeContentHash(for payload: DiscoveredPostingPayload) -> String {
        let joined = [payload.title, payload.locationText ?? "", payload.descriptionText].joined(separator: "\u{1F}")
        let digest = SHA256.hash(data: Data(joined.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
