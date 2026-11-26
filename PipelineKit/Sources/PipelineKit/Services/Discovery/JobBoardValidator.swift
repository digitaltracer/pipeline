import Foundation

public struct JobBoardValidation: Codable, Equatable, Sendable {
    public let reference: JobBoardReference
    public let companyName: String
    public let jobCount: Int
    public let sampleTitles: [String]
    /// Nil in validations saved before this was recorded.
    public let companyNameIsFromBoard: Bool?

    public init(reference: JobBoardReference, companyName: String, jobCount: Int, sampleTitles: [String], companyNameIsFromBoard: Bool? = nil) {
        self.reference = reference
        self.companyName = companyName
        self.jobCount = jobCount
        self.sampleTitles = sampleTitles
        self.companyNameIsFromBoard = companyNameIsFromBoard
    }

    /// True when the board itself named its company, rather than the name falling back to the slug.
    public var reportsCompanyName: Bool {
        companyNameIsFromBoard ?? (reference.provider == .greenhouse)
    }
}

public struct JobBoardValidator: Sendable {
    public static let sampleTitleLimit = 5

    private let clients: JobBoardClients

    public init(clients: JobBoardClients = JobBoardClients()) {
        self.clients = clients
    }

    /// Throws `JobBoardFetchError.notFound` when the board doesn't exist; an empty board is still valid.
    public func validate(_ reference: JobBoardReference) async throws -> JobBoardValidation {
        let client = clients.client(for: reference.provider)
        let result = try await client.fetchPostingSummaries(for: reference)
        // The postings fetch already proved the board exists, so a failed name lookup isn't fatal.
        let boardName = try? await client.fetchBoardCompanyName(for: reference)
        let reportedName = JobBoardText.nonEmpty(boardName) ?? JobBoardText.nonEmpty(result.companyName)

        return JobBoardValidation(
            reference: reference,
            companyName: reportedName ?? reference.slug,
            jobCount: result.postings.count,
            sampleTitles: Array(result.postings.map(\.title).prefix(Self.sampleTitleLimit)),
            companyNameIsFromBoard: reportedName != nil
        )
    }
}
