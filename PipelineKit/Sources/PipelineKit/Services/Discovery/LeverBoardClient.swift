import Foundation

public struct LeverBoardClient: JobBoardClient {
    public static let defaultPageSize = 100
    static let maxPages = 50

    private struct Posting: Decodable {
        struct Categories: Decodable {
            let location: String?
        }

        struct ListSection: Decodable {
            let text: String?
            let content: String?
        }

        let id: String
        let text: String
        let hostedUrl: String
        let categories: Categories?
        let description: String?
        let descriptionPlain: String?
        let lists: [ListSection]?
        let additionalPlain: String?
        let createdAt: Double?
    }

    private let http: JobBoardHTTPClient
    private let pageSize: Int

    public init(http: JobBoardHTTPClient = JobBoardHTTPClient(), pageSize: Int = LeverBoardClient.defaultPageSize) {
        self.http = http
        self.pageSize = max(1, pageSize)
    }

    public func fetchPostings(for reference: JobBoardReference) async throws -> JobBoardFetchResult {
        var postings: [DiscoveredPostingPayload] = []
        var skippedAny = false
        var skip = 0

        for pageIndex in 0..<Self.maxPages {
            let page: LossyDecodableList<Posting>
            do {
                page = try await http.decode(LossyDecodableList<Posting>.self, from: pageComponents(for: reference, skip: skip))
            } catch {
                // A failed first page is a failed fetch; a later failure leaves a partial scan.
                guard pageIndex > 0 else { throw error }
                return JobBoardFetchResult(postings: postings, isComplete: false)
            }

            postings += page.elements.map { payload(from: $0, reference: reference) }
            skippedAny = skippedAny || page.skippedCount > 0
            if page.decodedCount < pageSize {
                return JobBoardFetchResult(postings: postings, isComplete: !skippedAny)
            }
            skip += pageSize
        }

        return JobBoardFetchResult(postings: postings, isComplete: false)
    }

    private func pageComponents(for reference: JobBoardReference, skip: Int) -> URLComponents {
        var components = URLComponents()
        components.scheme = "https"
        components.host = reference.region == .eu ? "api.eu.lever.co" : "api.lever.co"
        components.path = "/v0/postings/\(reference.slug)"
        components.queryItems = [
            URLQueryItem(name: "mode", value: "json"),
            URLQueryItem(name: "skip", value: String(skip)),
            URLQueryItem(name: "limit", value: String(pageSize))
        ]
        return components
    }

    private func payload(from posting: Posting, reference: JobBoardReference) -> DiscoveredPostingPayload {
        DiscoveredPostingPayload(
            provider: .lever,
            boardKey: reference.key,
            postingID: posting.id,
            url: posting.hostedUrl,
            title: posting.text.trimmingCharacters(in: .whitespacesAndNewlines),
            locationText: JobBoardText.nonEmpty(posting.categories?.location),
            descriptionText: descriptionText(for: posting),
            postedAt: posting.createdAt.map { Date(timeIntervalSince1970: $0 / 1000) }
        )
    }

    private func descriptionText(for posting: Posting) -> String {
        var sections: [String] = []

        if let plain = JobBoardText.nonEmpty(posting.descriptionPlain)
            ?? JobBoardText.nonEmpty(posting.description.map(JobBoardText.plainText(fromHTML:))) {
            sections.append(plain)
        }

        for list in posting.lists ?? [] {
            let block = [
                JobBoardText.nonEmpty(list.text),
                JobBoardText.nonEmpty(list.content.map(JobBoardText.plainText(fromHTML:)))
            ]
            .compactMap { $0 }
            .joined(separator: "\n")
            if !block.isEmpty {
                sections.append(block)
            }
        }

        if let additional = JobBoardText.nonEmpty(posting.additionalPlain) {
            sections.append(additional)
        }

        return sections.joined(separator: "\n\n")
    }
}
