import Foundation

/// SmartRecruiters' public Posting API. Its list has no descriptions, so each new or changed posting needs one detail call.
public struct SmartRecruitersBoardClient: JobBoardClient {
    public static let pageSize = 100
    static let maxPages = 50
    /// Detail calls per board per run; postings past the bound wait for a later run.
    public static let defaultMaxDetailFetches = 50

    private struct ListResponse: Decodable {
        let totalFound: Int?
        let content: LossyDecodableList<ListItem>
    }

    private struct ListItem: Decodable {
        struct Company: Decodable {
            let name: String?
        }

        let id: String
        let name: String
        let releasedDate: String?
        let company: Company?
        let location: Location?
    }

    struct Location: Decodable {
        let city: String?
        let region: String?
        let country: String?
        let fullLocation: String?
        let remote: Bool?
        let hybrid: Bool?
    }

    private struct Detail: Decodable {
        struct JobAd: Decodable {
            let sections: Sections?
        }

        struct Sections: Decodable {
            let companyDescription: Section?
            let jobDescription: Section?
            let qualifications: Section?
            let additionalInformation: Section?
        }

        struct Section: Decodable {
            let title: String?
            let text: String?
        }

        let postingUrl: String?
        let jobAd: JobAd?
    }

    private let http: JobBoardHTTPClient
    private let maxDetailFetches: Int

    public init(http: JobBoardHTTPClient = JobBoardHTTPClient(), maxDetailFetches: Int = SmartRecruitersBoardClient.defaultMaxDetailFetches) {
        self.http = http
        self.maxDetailFetches = max(0, maxDetailFetches)
    }

    public func fetchPostings(for reference: JobBoardReference) async throws -> JobBoardFetchResult {
        try await fetchPostings(for: reference, known: [:])
    }

    /// Unchanged postings reuse the stored description. A posting that needs details but is past the bound is left out if new,
    /// or kept with its stored text if known, and either way the scan is marked incomplete so nothing is counted as missing.
    public func fetchPostings(for reference: JobBoardReference, known: [String: DiscoveredPostingPayload]) async throws -> JobBoardFetchResult {
        let listing = try await fetchListing(for: reference)
        var isComplete = listing.isComplete
        var detailFetches = 0
        var postings: [DiscoveredPostingPayload] = []

        for item in listing.items {
            let stored = known[item.id]
            let summary = payload(from: item, reference: reference, url: stored?.url, descriptionText: stored?.descriptionText ?? "")
            guard Self.needsDetail(summary, stored: stored) else {
                postings.append(summary)
                continue
            }
            guard detailFetches < maxDetailFetches else {
                isComplete = false
                if stored != nil {
                    postings.append(summary)
                }
                continue
            }

            detailFetches += 1
            do {
                let detail = try await http.decode(Detail.self, from: components(for: reference, path: "/postings/\(item.id)"))
                postings.append(payload(
                    from: item,
                    reference: reference,
                    url: JobBoardText.nonEmpty(detail.postingUrl) ?? stored?.url,
                    descriptionText: Self.descriptionText(from: detail.jobAd?.sections)
                ))
            } catch {
                isComplete = false
                if stored != nil {
                    postings.append(summary)
                }
            }
        }

        return JobBoardFetchResult(postings: postings, companyName: listing.companyName, isComplete: isComplete)
    }

    public func fetchPostingSummaries(for reference: JobBoardReference) async throws -> JobBoardFetchResult {
        let listing = try await fetchListing(for: reference)
        let postings = listing.items.map { payload(from: $0, reference: reference, url: nil, descriptionText: "") }
        return JobBoardFetchResult(postings: postings, companyName: listing.companyName, isComplete: listing.isComplete)
    }

    /// New, retitled or re-released postings, or ones stored without a description, need a detail call.
    static func needsDetail(_ summary: DiscoveredPostingPayload, stored: DiscoveredPostingPayload?) -> Bool {
        guard let stored, !stored.descriptionText.isEmpty, stored.title == summary.title else { return true }
        switch (stored.postedAt, summary.postedAt) {
        case let (storedDate?, listedDate?):
            return abs(storedDate.timeIntervalSince(listedDate)) >= 1
        case (nil, nil):
            return false
        default:
            return true
        }
    }

    // MARK: - Listing

    private struct Listing {
        let items: [ListItem]
        let companyName: String?
        let isComplete: Bool
    }

    private func fetchListing(for reference: JobBoardReference) async throws -> Listing {
        var items: [ListItem] = []
        var skippedAny = false
        var offset = 0

        for pageIndex in 0..<Self.maxPages {
            var pageComponents = components(for: reference, path: "/postings")
            pageComponents.queryItems = [
                URLQueryItem(name: "limit", value: String(Self.pageSize)),
                URLQueryItem(name: "offset", value: String(offset))
            ]

            let page: ListResponse
            do {
                page = try await http.decode(ListResponse.self, from: pageComponents)
            } catch {
                // A failed first page is a failed fetch; a later failure leaves a partial scan.
                guard pageIndex > 0 else { throw error }
                return Listing(items: items, companyName: Self.companyName(in: items), isComplete: false)
            }

            items += page.content.elements
            skippedAny = skippedAny || page.content.skippedCount > 0
            offset += page.content.decodedCount
            let reachedTotal = page.totalFound.map { offset >= $0 } ?? false
            if page.content.decodedCount < Self.pageSize || reachedTotal {
                return Listing(items: items, companyName: Self.companyName(in: items), isComplete: !skippedAny)
            }
        }

        return Listing(items: items, companyName: Self.companyName(in: items), isComplete: false)
    }

    private static func companyName(in items: [ListItem]) -> String? {
        items.lazy.compactMap { JobBoardText.nonEmpty($0.company?.name) }.first
    }

    private func components(for reference: JobBoardReference, path: String) -> URLComponents {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.smartrecruiters.com"
        components.path = "/v1/companies/\(reference.slug)\(path)"
        return components
    }

    // MARK: - Mapping

    private func payload(from item: ListItem, reference: JobBoardReference, url: String?, descriptionText: String) -> DiscoveredPostingPayload {
        DiscoveredPostingPayload(
            provider: .smartRecruiters,
            boardKey: reference.key,
            postingID: item.id,
            url: url ?? "https://jobs.smartrecruiters.com/\(reference.slug)/\(item.id)",
            title: item.name.trimmingCharacters(in: .whitespacesAndNewlines),
            companyName: JobBoardText.nonEmpty(item.company?.name),
            locationText: item.location.flatMap(Self.locationText(from:)),
            descriptionText: descriptionText,
            postedAt: JobBoardDates.iso8601(item.releasedDate)
        )
    }

    /// `fullLocation` can hold blank parts such as "Bangalore, , India".
    static func locationText(from location: Location) -> String? {
        let place = (location.fullLocation ?? [location.city, location.region, location.country].compactMap { $0 }.joined(separator: ","))
            .split(separator: ",")
            .compactMap { JobBoardText.nonEmpty(String($0)) }
            .joined(separator: ", ")
        let mode = location.remote == true ? "Remote" : location.hybrid == true ? "Hybrid" : nil
        switch (JobBoardText.nonEmpty(place), mode) {
        case let (place?, mode?):
            return "\(place) (\(mode))"
        case let (place?, nil):
            return place
        case let (nil, mode?):
            return mode
        case (nil, nil):
            return nil
        }
    }

    private static func descriptionText(from sections: Detail.Sections?) -> String {
        guard let sections else { return "" }
        return [sections.companyDescription, sections.jobDescription, sections.qualifications, sections.additionalInformation]
            .compactMap { section -> String? in
                guard let body = JobBoardText.nonEmpty(section?.text.map(JobBoardText.plainText(fromHTML:))) else { return nil }
                return [JobBoardText.nonEmpty(section?.title), body].compactMap { $0 }.joined(separator: "\n")
            }
            .joined(separator: "\n\n")
    }
}
