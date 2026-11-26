import Foundation

/// Workable's public careers widget; `details=true` includes each job's description, and one response lists every job.
public struct WorkableBoardClient: JobBoardClient {
    private struct AccountResponse: Decodable {
        let name: String?
        let jobs: LossyDecodableList<Job>
    }

    private struct Job: Decodable {
        let shortcode: String
        let title: String
        let url: String
        let city: String?
        let state: String?
        let country: String?
        let telecommuting: Bool?
        let description: String?
        let publishedOn: String?
        let createdAt: String?

        enum CodingKeys: String, CodingKey {
            case shortcode
            case title
            case url
            case city
            case state
            case country
            case telecommuting
            case description
            case publishedOn = "published_on"
            case createdAt = "created_at"
        }
    }

    private let http: JobBoardHTTPClient

    public init(http: JobBoardHTTPClient = JobBoardHTTPClient()) {
        self.http = http
    }

    public func fetchPostings(for reference: JobBoardReference) async throws -> JobBoardFetchResult {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "apply.workable.com"
        components.path = "/api/v1/widget/accounts/\(reference.slug)"
        components.queryItems = [URLQueryItem(name: "details", value: "true")]

        let response = try await http.decode(AccountResponse.self, from: components)
        let companyName = JobBoardText.nonEmpty(response.name)
        let postings = response.jobs.elements.map { payload(from: $0, companyName: companyName, reference: reference) }

        return JobBoardFetchResult(
            postings: postings,
            companyName: companyName,
            isComplete: response.jobs.skippedCount == 0
        )
    }

    private func payload(from job: Job, companyName: String?, reference: JobBoardReference) -> DiscoveredPostingPayload {
        DiscoveredPostingPayload(
            provider: .workable,
            boardKey: reference.key,
            postingID: job.shortcode,
            url: job.url,
            title: job.title.trimmingCharacters(in: .whitespacesAndNewlines),
            companyName: companyName,
            locationText: Self.locationText(city: job.city, state: job.state, country: job.country, remote: job.telecommuting == true),
            descriptionText: job.description.map(JobBoardText.plainText(fromHTML:)) ?? "",
            postedAt: JobBoardDates.isoDay(job.publishedOn) ?? JobBoardDates.isoDay(job.createdAt)
        )
    }

    static func locationText(city: String?, state: String?, country: String?, remote: Bool) -> String? {
        let place = [city, state, country].compactMap(JobBoardText.nonEmpty).joined(separator: ", ")
        guard remote else { return JobBoardText.nonEmpty(place) }
        return place.isEmpty ? "Remote" : "Remote (\(place))"
    }
}
