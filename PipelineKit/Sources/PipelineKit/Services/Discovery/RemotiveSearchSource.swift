import Foundation

/// Remotive's public feed; its terms require naming Remotive and linking to the posting on remotive.com.
public struct RemotiveSearchSource: DiscoverySearchSource {
    private struct Response: Decodable {
        let jobs: LossyDecodableList<Job>
    }

    private struct Job: Decodable {
        let id: String
        let url: String
        let title: String
        let companyName: String?
        let location: String?
        let description: String?
        let publicationDate: String?
        let salary: String?

        enum CodingKeys: String, CodingKey {
            case id
            case url
            case title
            case companyName = "company_name"
            case location = "candidate_required_location"
            case description
            case publicationDate = "publication_date"
            case salary
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            if let number = try? container.decode(Int.self, forKey: .id) {
                id = String(number)
            } else {
                id = try container.decode(String.self, forKey: .id)
            }
            url = try container.decode(String.self, forKey: .url)
            title = try container.decode(String.self, forKey: .title)
            companyName = try container.decodeIfPresent(String.self, forKey: .companyName)
            location = try container.decodeIfPresent(String.self, forKey: .location)
            description = try container.decodeIfPresent(String.self, forKey: .description)
            publicationDate = try container.decodeIfPresent(String.self, forKey: .publicationDate)
            salary = try? container.decodeIfPresent(String.self, forKey: .salary)
        }
    }

    public let id = "remotive"
    public let displayName = "Remotive"
    public let attributionURL = URL(string: "https://remotive.com")!
    /// Remotive asks for at most 4 fetches a day.
    public let minimumInterval: TimeInterval = 6 * 60 * 60

    public init() {}

    public func fetch(
        profile: DiscoverySearchProfile,
        preferences: JobMatchPreferences,
        transport: @escaping JobBoardTransport
    ) async throws -> DiscoverySearchResult {
        guard let term = profile.targetTitles.lazy.compactMap(JobBoardText.nonEmpty).first else {
            throw DiscoverySearchSourceError.missingTargetTitle
        }

        var components = URLComponents()
        components.scheme = "https"
        components.host = "remotive.com"
        components.path = "/api/remote-jobs"
        components.queryItems = [URLQueryItem(name: "search", value: term)]

        let response = try await JobBoardHTTPClient(transport: transport).decode(Response.self, from: components)
        return DiscoverySearchResult(
            postings: response.jobs.elements.map(posting(from:)),
            isComplete: response.jobs.skippedCount == 0
        )
    }

    private func posting(from job: Job) -> DiscoveredPostingPayload {
        DiscoveredPostingPayload(
            provider: nil,
            origin: .search,
            sourceName: displayName,
            attributionURL: job.url,
            boardKey: boardKey,
            postingID: job.id,
            url: job.url,
            title: job.title.trimmingCharacters(in: .whitespacesAndNewlines),
            companyName: JobBoardText.nonEmpty(job.companyName),
            locationText: JobBoardText.nonEmpty(job.location),
            descriptionText: job.description.map(JobBoardText.plainText(fromHTML:)) ?? "",
            postedAt: JobBoardDates.iso8601AssumingUTC(job.publicationDate),
            compensationText: JobBoardText.nonEmpty(job.salary)
        )
    }
}
