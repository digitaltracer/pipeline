import Foundation

public struct AshbyBoardClient: JobBoardClient {
    private struct BoardResponse: Decodable {
        let jobs: LossyDecodableList<Job>
    }

    private struct Job: Decodable {
        struct Compensation: Decodable {
            let compensationTierSummary: String?
            let scrapeableCompensationSalarySummary: String?
        }

        let id: String
        let title: String
        let jobUrl: String
        let location: String?
        let descriptionPlain: String?
        let descriptionHtml: String?
        let publishedAt: String?
        let isListed: Bool?
        let compensation: Compensation?
    }

    private let http: JobBoardHTTPClient

    public init(http: JobBoardHTTPClient = JobBoardHTTPClient()) {
        self.http = http
    }

    public func fetchPostings(for reference: JobBoardReference) async throws -> JobBoardFetchResult {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.ashbyhq.com"
        components.path = "/posting-api/job-board/\(reference.slug)"
        components.queryItems = [URLQueryItem(name: "includeCompensation", value: "true")]

        let response = try await http.decode(BoardResponse.self, from: components)
        let postings = response.jobs.elements
            .filter { $0.isListed != false }
            .map { payload(from: $0, reference: reference) }

        return JobBoardFetchResult(postings: postings, isComplete: response.jobs.skippedCount == 0)
    }

    private func payload(from job: Job, reference: JobBoardReference) -> DiscoveredPostingPayload {
        let htmlDescription = job.descriptionHtml.map(JobBoardText.plainText(fromHTML:))
        let description = JobBoardText.nonEmpty(job.descriptionPlain) ?? htmlDescription ?? ""
        let compensation = JobBoardText.nonEmpty(job.compensation?.compensationTierSummary)
            ?? JobBoardText.nonEmpty(job.compensation?.scrapeableCompensationSalarySummary)

        return DiscoveredPostingPayload(
            provider: .ashby,
            boardKey: reference.key,
            postingID: job.id,
            url: job.jobUrl,
            title: job.title.trimmingCharacters(in: .whitespacesAndNewlines),
            locationText: JobBoardText.nonEmpty(job.location),
            descriptionText: description,
            postedAt: JobBoardDates.iso8601(job.publishedAt),
            compensationText: compensation
        )
    }
}
