import Foundation

/// Remote OK's public feed; its terms require naming Remote OK and linking to the posting on remoteok.com.
public struct RemoteOKSearchSource: DiscoverySearchSource {
    /// The feed opens with a legal-notice object, which is dropped rather than counted as malformed.
    private enum Entry: Decodable {
        case notice
        case job(Job)

        private enum NoticeKeys: String, CodingKey {
            case legal
        }

        init(from decoder: Decoder) throws {
            if let container = try? decoder.container(keyedBy: NoticeKeys.self), container.contains(.legal) {
                self = .notice
            } else {
                self = .job(try Job(from: decoder))
            }
        }
    }

    private struct Job: Decodable {
        let id: String
        let position: String
        let company: String?
        let location: String?
        let description: String?
        let date: String?
        let epoch: Double?
        let url: String
        let salaryMin: Int?
        let salaryMax: Int?

        enum CodingKeys: String, CodingKey {
            case id
            case position
            case company
            case location
            case description
            case date
            case epoch
            case url
            case salaryMin = "salary_min"
            case salaryMax = "salary_max"
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            if let text = try? container.decode(String.self, forKey: .id) {
                id = text
            } else {
                id = String(try container.decode(Int.self, forKey: .id))
            }
            position = try container.decode(String.self, forKey: .position)
            company = try container.decodeIfPresent(String.self, forKey: .company)
            location = try container.decodeIfPresent(String.self, forKey: .location)
            description = try container.decodeIfPresent(String.self, forKey: .description)
            date = try container.decodeIfPresent(String.self, forKey: .date)
            epoch = try? container.decodeIfPresent(Double.self, forKey: .epoch)
            url = try container.decode(String.self, forKey: .url)
            salaryMin = try? container.decodeIfPresent(Int.self, forKey: .salaryMin)
            salaryMax = try? container.decodeIfPresent(Int.self, forKey: .salaryMax)
        }
    }

    public let id = "remoteok"
    public let displayName = "Remote OK"
    public let attributionURL = URL(string: "https://remoteok.com")!
    /// Remote OK publishes no fetch limit, so this matches Remotive's guidance.
    public let minimumInterval: TimeInterval = 6 * 60 * 60

    public init() {}

    /// The feed has no query parameters, so postings are narrowed by the profile's titles here.
    public func fetch(
        profile: DiscoverySearchProfile,
        preferences: JobMatchPreferences,
        transport: @escaping JobBoardTransport
    ) async throws -> DiscoverySearchResult {
        guard profile.targetTitles.contains(where: { JobBoardText.nonEmpty($0) != nil }) else {
            throw DiscoverySearchSourceError.missingTargetTitle
        }

        var components = URLComponents()
        components.scheme = "https"
        components.host = "remoteok.com"
        components.path = "/api"

        let entries = try await JobBoardHTTPClient(transport: transport).decode(LossyDecodableList<Entry>.self, from: components)
        let postings = entries.elements
            .compactMap { entry -> Job? in
                if case .job(let job) = entry { return job }
                return nil
            }
            .map(posting(from:))
            .filter { DiscoveryFilter.passesTitle($0.title, profile: profile) }
        return DiscoverySearchResult(postings: postings, isComplete: entries.skippedCount == 0)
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
            title: job.position.trimmingCharacters(in: .whitespacesAndNewlines),
            companyName: JobBoardText.nonEmpty(job.company),
            locationText: JobBoardText.nonEmpty(job.location),
            descriptionText: job.description.map(JobBoardText.plainText(fromHTML:)) ?? "",
            postedAt: JobBoardDates.iso8601(job.date) ?? job.epoch.map(Date.init(timeIntervalSince1970:)),
            compensationText: Self.compensation(min: job.salaryMin, max: job.salaryMax)
        )
    }

    /// Remote OK reports zero when a salary is unknown; amounts are USD a year.
    static func compensation(min: Int?, max: Int?) -> String? {
        let low = min.flatMap { $0 > 0 ? $0 : nil }
        let high = max.flatMap { $0 > 0 ? $0 : nil }
        let format: (Int) -> String = { "$" + $0.formatted(.number.grouping(.automatic).locale(Locale(identifier: "en_US"))) }
        switch (low, high) {
        case let (low?, high?) where high > low:
            return "\(format(low))–\(format(high))"
        case let (low?, _):
            return format(low)
        case let (nil, high?):
            return "Up to \(format(high))"
        default:
            return nil
        }
    }
}
