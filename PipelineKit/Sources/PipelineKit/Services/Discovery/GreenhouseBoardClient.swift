import Foundation

public struct GreenhouseBoardClient: JobBoardClient {
    private struct JobsResponse: Decodable {
        let jobs: LossyDecodableList<Job>
    }

    private struct Job: Decodable {
        struct Location: Decodable {
            let name: String?
        }

        let id: Int
        let title: String
        let absoluteURL: String
        let location: Location?
        let content: String?
        let updatedAt: String?
        let firstPublished: String?
        let companyName: String?

        enum CodingKeys: String, CodingKey {
            case id
            case title
            case absoluteURL = "absolute_url"
            case location
            case content
            case updatedAt = "updated_at"
            case firstPublished = "first_published"
            case companyName = "company_name"
        }
    }

    private struct BoardResponse: Decodable {
        let name: String?
    }

    private let http: JobBoardHTTPClient

    public init(http: JobBoardHTTPClient = JobBoardHTTPClient()) {
        self.http = http
    }

    public func fetchPostings(for reference: JobBoardReference) async throws -> JobBoardFetchResult {
        var components = Self.boardComponents(slug: reference.slug)
        components.path += "/jobs"
        components.queryItems = [URLQueryItem(name: "content", value: "true")]

        let response = try await http.decode(JobsResponse.self, from: components)
        let postings = response.jobs.elements.map { job in
            DiscoveredPostingPayload(
                provider: .greenhouse,
                boardKey: reference.key,
                postingID: String(job.id),
                url: job.absoluteURL,
                title: job.title.trimmingCharacters(in: .whitespacesAndNewlines),
                companyName: JobBoardText.nonEmpty(job.companyName),
                locationText: JobBoardText.nonEmpty(job.location?.name),
                // Greenhouse HTML-escapes the markup itself, so unescape before stripping tags.
                descriptionText: job.content.map { JobBoardText.plainText(fromHTML: JobBoardText.decodeEntities($0)) } ?? "",
                postedAt: JobBoardDates.iso8601(job.firstPublished),
                updatedAt: JobBoardDates.iso8601(job.updatedAt)
            )
        }

        return JobBoardFetchResult(
            postings: postings,
            companyName: postings.lazy.compactMap(\.companyName).first,
            isComplete: response.jobs.skippedCount == 0
        )
    }

    public func fetchBoardCompanyName(for reference: JobBoardReference) async throws -> String? {
        let response = try await http.decode(BoardResponse.self, from: Self.boardComponents(slug: reference.slug))
        return JobBoardText.nonEmpty(response.name)
    }

    private static func boardComponents(slug: String) -> URLComponents {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "boards-api.greenhouse.io"
        components.path = "/v1/boards/\(slug)"
        return components
    }
}
