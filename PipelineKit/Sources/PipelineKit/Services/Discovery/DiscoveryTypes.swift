import Foundation

public enum JobBoardProvider: String, Codable, CaseIterable, Identifiable, Sendable {
    case greenhouse
    case lever
    case ashby
    case workable
    case smartRecruiters = "smartrecruiters"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .greenhouse:
            return "Greenhouse"
        case .lever:
            return "Lever"
        case .ashby:
            return "Ashby"
        case .workable:
            return "Workable"
        case .smartRecruiters:
            return "SmartRecruiters"
        }
    }

    /// False for SmartRecruiters, which answers an unknown company ID with an empty board instead of not-found.
    public var reportsUnknownBoards: Bool {
        self != .smartRecruiters
    }
}

public enum JobBoardRegion: String, Codable, CaseIterable, Identifiable, Sendable {
    case global
    case eu

    public var id: String { rawValue }
}

public struct JobBoardReference: Codable, Hashable, Sendable {
    public let provider: JobBoardProvider
    public let slug: String
    public let region: JobBoardRegion

    public init(provider: JobBoardProvider, slug: String, region: JobBoardRegion = .global) {
        self.provider = provider
        self.slug = slug
        // Only Lever has a regional host.
        self.region = provider == .lever ? region : .global
    }

    public var key: String {
        let prefix = region == .eu ? "\(provider.rawValue)-eu" : provider.rawValue
        return "\(prefix):\(slug.lowercased())"
    }
}

public struct DiscoveredPostingPayload: Hashable, Sendable {
    /// Nil for search and alert postings, which don't come from a company board.
    public let provider: JobBoardProvider?
    public let origin: DiscoveryOrigin
    public let sourceName: String?
    public let attributionURL: String?
    public let boardKey: String
    public let postingID: String
    public let url: String
    public let title: String
    public let companyName: String?
    public let locationText: String?
    public let descriptionText: String
    /// True when the source only gives an excerpt, so text-based scoring stays neutral on misses.
    public let descriptionIsSnippet: Bool
    public let postedAt: Date?
    public let updatedAt: Date?
    public let compensationText: String?

    public init(
        provider: JobBoardProvider?,
        origin: DiscoveryOrigin = .board,
        sourceName: String? = nil,
        attributionURL: String? = nil,
        boardKey: String,
        postingID: String,
        url: String,
        title: String,
        companyName: String? = nil,
        locationText: String? = nil,
        descriptionText: String,
        descriptionIsSnippet: Bool = false,
        postedAt: Date? = nil,
        updatedAt: Date? = nil,
        compensationText: String? = nil
    ) {
        self.provider = provider
        self.origin = origin
        self.sourceName = sourceName
        self.attributionURL = attributionURL
        self.boardKey = boardKey
        self.postingID = postingID
        self.url = url
        self.title = title
        self.companyName = companyName
        self.locationText = locationText
        self.descriptionText = descriptionText
        self.descriptionIsSnippet = descriptionIsSnippet
        self.postedAt = postedAt
        self.updatedAt = updatedAt
        self.compensationText = compensationText
    }

    public var sourceKey: String { "\(boardKey):\(postingID)" }
}

public struct JobBoardFetchResult: Hashable, Sendable {
    public let postings: [DiscoveredPostingPayload]
    public let companyName: String?
    public let isComplete: Bool

    public init(postings: [DiscoveredPostingPayload], companyName: String? = nil, isComplete: Bool) {
        self.postings = postings
        self.companyName = companyName
        self.isComplete = isComplete
    }
}

public enum JobBoardFetchError: Error, LocalizedError {
    case notFound
    case rateLimited(retryAfter: TimeInterval?)
    case server(status: Int)
    case invalidResponse
    case transport(Error)
    case responseTooLarge

    public var errorDescription: String? {
        switch self {
        case .notFound:
            return "Job board not found."
        case .rateLimited:
            return "The job board is rate limiting requests."
        case .server(let status):
            return "The job board returned HTTP \(status)."
        case .invalidResponse:
            return "The job board returned an unexpected response."
        case .transport(let error):
            return error.localizedDescription
        case .responseTooLarge:
            return "The job board response was too large."
        }
    }
}

public protocol JobBoardClient: Sendable {
    func fetchPostings(for reference: JobBoardReference) async throws -> JobBoardFetchResult
    /// `known` maps posting ID to this board's stored posting, so a client that needs per-posting detail calls can skip unchanged ones.
    func fetchPostings(for reference: JobBoardReference, known: [String: DiscoveredPostingPayload]) async throws -> JobBoardFetchResult
    /// Titles and counts without per-posting detail calls, for validating a board.
    func fetchPostingSummaries(for reference: JobBoardReference) async throws -> JobBoardFetchResult
    func fetchBoardCompanyName(for reference: JobBoardReference) async throws -> String?
}

public extension JobBoardClient {
    func fetchPostings(for reference: JobBoardReference, known: [String: DiscoveredPostingPayload]) async throws -> JobBoardFetchResult {
        try await fetchPostings(for: reference)
    }

    func fetchPostingSummaries(for reference: JobBoardReference) async throws -> JobBoardFetchResult {
        try await fetchPostings(for: reference)
    }

    func fetchBoardCompanyName(for reference: JobBoardReference) async throws -> String? {
        nil
    }
}

public struct JobBoardClients: Sendable {
    public var greenhouse: any JobBoardClient
    public var lever: any JobBoardClient
    public var ashby: any JobBoardClient
    public var workable: any JobBoardClient
    public var smartRecruiters: any JobBoardClient

    public init(
        greenhouse: any JobBoardClient,
        lever: any JobBoardClient,
        ashby: any JobBoardClient,
        workable: any JobBoardClient = WorkableBoardClient(),
        smartRecruiters: any JobBoardClient = SmartRecruitersBoardClient()
    ) {
        self.greenhouse = greenhouse
        self.lever = lever
        self.ashby = ashby
        self.workable = workable
        self.smartRecruiters = smartRecruiters
    }

    public init(http: JobBoardHTTPClient = JobBoardHTTPClient()) {
        self.init(
            greenhouse: GreenhouseBoardClient(http: http),
            lever: LeverBoardClient(http: http),
            ashby: AshbyBoardClient(http: http),
            workable: WorkableBoardClient(http: http),
            smartRecruiters: SmartRecruitersBoardClient(http: http)
        )
    }

    public func client(for provider: JobBoardProvider) -> any JobBoardClient {
        switch provider {
        case .greenhouse:
            return greenhouse
        case .lever:
            return lever
        case .ashby:
            return ashby
        case .workable:
            return workable
        case .smartRecruiters:
            return smartRecruiters
        }
    }
}
