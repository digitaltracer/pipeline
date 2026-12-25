import Foundation
import SwiftData
import Testing
@testable import PipelineKit

private final class RoutedTransport: @unchecked Sendable {
    typealias Responder = (URLComponents) -> (status: Int, body: String)

    private let lock = NSLock()
    private let responder: Responder
    private var requested: [URLComponents] = []

    init(_ responder: @escaping Responder) {
        self.responder = responder
    }

    var requests: [URLComponents] {
        lock.withLock { requested }
    }

    var detailRequestCount: Int {
        requests.filter { !$0.path.hasSuffix("/postings") }.count
    }

    var transport: JobBoardTransport {
        { [self] request in
            let url = try #require(request.url)
            let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
            lock.withLock { requested.append(components) }
            let (status, body) = responder(components)
            let response = try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
            return (Data(body.utf8), response)
        }
    }

    var http: JobBoardHTTPClient { JobBoardHTTPClient(transport: transport) }
}

private extension URLComponents {
    func value(_ name: String) -> String? {
        queryItems?.first { $0.name == name }?.value
    }
}

// MARK: - Workable

private let workableFixture = """
{
  "name": "Hugging Face",
  "description": "<p>The AI community building the future.</p>",
  "jobs": [
    {
      "title": " Low-level Senior Software Engineer, Xet Storage - EMEA Remote ",
      "shortcode": "F4C096B22E",
      "code": "",
      "employment_type": "Full-time",
      "telecommuting": true,
      "department": "Product",
      "url": "https://apply.workable.com/j/F4C096B22E",
      "shortlink": "https://apply.workable.com/j/F4C096B22E",
      "application_url": "https://apply.workable.com/j/F4C096B22E/apply",
      "published_on": "2026-07-30",
      "created_at": "2026-07-29",
      "country": "France",
      "city": "Paris",
      "state": "Île-de-France",
      "education": "Master's Degree",
      "experience": "Mid-Senior level",
      "function": "Engineering",
      "industry": "Computer Software",
      "locations": [{"country": "France", "countryCode": "FR", "city": "Paris", "region": "Île-de-France", "hidden": true}],
      "description": "<p></p><p>At Hugging Face, we're on a journey to democratize good AI &amp; open science.</p><p><strong>About the role</strong></p><ul><li>Rust</li><li>Storage</li></ul>"
    },
    {
      "title": "Developer Advocate",
      "shortcode": "A1B2C3D4E5",
      "telecommuting": false,
      "url": "https://apply.workable.com/j/A1B2C3D4E5",
      "created_at": "2026-09-01",
      "country": "United States",
      "city": "New York",
      "state": "",
      "locations": []
    },
    {
      "shortcode": "BROKEN0001"
    }
  ]
}
"""

@Test func workableClientParsesWidgetWithDetails() async throws {
    let stub = RoutedTransport { components in
        components.path == "/api/v1/widget/accounts/huggingface" ? (200, workableFixture) : (404, "")
    }
    let reference = JobBoardReference(provider: .workable, slug: "huggingface")

    let result = try await WorkableBoardClient(http: stub.http).fetchPostings(for: reference)

    let request = try #require(stub.requests.first)
    #expect(request.host == "apply.workable.com")
    #expect(request.value("details") == "true")
    #expect(stub.requests.count == 1)

    #expect(!result.isComplete)
    #expect(result.companyName == "Hugging Face")
    #expect(result.postings.map(\.postingID) == ["F4C096B22E", "A1B2C3D4E5"])

    let first = try #require(result.postings.first)
    #expect(first.provider == .workable)
    #expect(first.sourceKey == "workable:huggingface:F4C096B22E")
    #expect(first.title == "Low-level Senior Software Engineer, Xet Storage - EMEA Remote")
    #expect(first.url == "https://apply.workable.com/j/F4C096B22E")
    #expect(first.companyName == "Hugging Face")
    #expect(first.locationText == "Remote (Paris, Île-de-France, France)")
    #expect(first.descriptionText == "At Hugging Face, we're on a journey to democratize good AI & open science.\n\nAbout the role\n\n• Rust\n• Storage")
    #expect(first.postedAt == Date(timeIntervalSince1970: 1_785_369_600))

    let second = try #require(result.postings.last)
    #expect(second.locationText == "New York, United States")
    #expect(second.descriptionText.isEmpty)
    #expect(second.postedAt == Date(timeIntervalSince1970: 1_788_220_800))
}

@Test func workableMissingAccountIsNotFoundAndValidationUsesAccountName() async throws {
    let stub = RoutedTransport { components in
        components.path == "/api/v1/widget/accounts/huggingface" ? (200, workableFixture) : (404, "")
    }
    let clients = JobBoardClients(http: stub.http)

    await #expect(throws: JobBoardFetchError.self) {
        try await clients.workable.fetchPostings(for: JobBoardReference(provider: .workable, slug: "missing"))
    }

    let validation = try await JobBoardValidator(clients: clients).validate(JobBoardReference(provider: .workable, slug: "huggingface"))
    #expect(validation.companyName == "Hugging Face")
    #expect(validation.companyNameIsFromBoard == true)
    #expect(validation.reportsCompanyName)
    #expect(validation.jobCount == 2)
}

// MARK: - SmartRecruiters

private let grab = JobBoardReference(provider: .smartRecruiters, slug: "Grab")
private let releasedA = "2026-09-25T12:39:54.781Z"
private let releasedB = "2026-09-26T08:00:00.000Z"

private func srItem(_ id: String, name: String = "Lead Software Engineer, Backend", released: String = releasedA) -> String {
    """
    {"id": "\(id)", "name": "\(name)", "uuid": "u-\(id)", "refNumber": "REF\(id)",
     "company": {"identifier": "Grab", "name": "Grab"}, "releasedDate": "\(released)",
     "location": {"city": "Bangalore", "country": "in", "remote": false, "hybrid": false, "fullLocation": "Bangalore, , India"},
     "typeOfEmployment": {"id": "permanent", "label": "Full-time"}, "visibility": "PUBLIC",
     "ref": "https://api.smartrecruiters.com/v1/companies/Grab/postings/\(id)"}
    """
}

private func srList(_ items: [String], totalFound: Int? = nil, offset: Int = 0) -> String {
    """
    {"offset": \(offset), "limit": 100, "totalFound": \(totalFound ?? items.count), "content": [\(items.joined(separator: ","))]}
    """
}

private func srDetail(_ id: String) -> String {
    """
    {"id": "\(id)", "name": "Lead Software Engineer, Backend",
     "postingUrl": "https://jobs.smartrecruiters.com/Grab/\(id)-lead-software-engineer-backend",
     "applyUrl": "https://jobs.smartrecruiters.com/Grab/\(id)-lead-software-engineer-backend?oga=true",
     "active": true,
     "jobAd": {"sections": {
       "companyDescription": {"title": "Company Description", "text": "<p>Grab is Southeast Asia's superapp.</p>"},
       "jobDescription": {"title": "Job Description", "text": "<p><strong>Get to Know the Team</strong></p><p>The Lending team builds loan products.</p>"},
       "qualifications": {"title": "Qualifications", "text": "<ul><li>Go</li><li>Kafka</li></ul>"},
       "additionalInformation": {"title": "Additional Information", "text": ""}
     }}}
    """
}

/// Serves `items` from the list endpoint in pages of 100, and a detail for each ID in `detailIDs`.
private func srStub(_ items: [String], detailIDs: Set<String>) -> RoutedTransport {
    RoutedTransport { components in
        if components.path == "/v1/companies/Grab/postings" {
            let offset = Int(components.value("offset") ?? "0") ?? 0
            let limit = Int(components.value("limit") ?? "100") ?? 100
            let page = Array(items.dropFirst(offset).prefix(limit))
            return (200, srList(page, totalFound: items.count, offset: offset))
        }
        let id = components.path.split(separator: "/").last.map(String.init) ?? ""
        return detailIDs.contains(id) ? (200, srDetail(id)) : (404, "")
    }
}

@Test func smartRecruitersClientPagesListAndMapsDetails() async throws {
    let ids = (1...150).map { String(744000151842000 + $0) }
    let stub = srStub(ids.map { srItem($0) }, detailIDs: Set(ids))

    let result = try await SmartRecruitersBoardClient(http: stub.http, maxDetailFetches: 200).fetchPostings(for: grab)

    let listRequests = stub.requests.filter { $0.path.hasSuffix("/postings") }
    #expect(listRequests.map { $0.value("offset") } == ["0", "100"])
    #expect(listRequests.allSatisfy { $0.value("limit") == "100" && $0.host == "api.smartrecruiters.com" })
    #expect(stub.detailRequestCount == 150)
    #expect(result.isComplete)
    #expect(result.companyName == "Grab")
    #expect(result.postings.count == 150)

    let first = try #require(result.postings.first)
    #expect(first.provider == .smartRecruiters)
    #expect(first.sourceKey == "smartrecruiters:grab:744000151842001")
    #expect(first.url == "https://jobs.smartrecruiters.com/Grab/744000151842001-lead-software-engineer-backend")
    #expect(first.companyName == "Grab")
    #expect(first.locationText == "Bangalore, India")
    #expect(first.postedAt == JobBoardDates.iso8601(releasedA))
    #expect(first.descriptionText == """
    Company Description
    Grab is Southeast Asia's superapp.

    Job Description
    Get to Know the Team

    The Lending team builds loan products.

    Qualifications
    • Go
    • Kafka
    """)
}

@Test func smartRecruitersBoundsDetailCallsAndMarksScanIncomplete() async throws {
    let ids = (1...60).map { "p\($0)" }
    let stub = srStub(ids.map { srItem($0) }, detailIDs: Set(ids))

    let result = try await SmartRecruitersBoardClient(http: stub.http).fetchPostings(for: grab)

    #expect(SmartRecruitersBoardClient.defaultMaxDetailFetches == 50)
    #expect(stub.detailRequestCount == 50)
    #expect(result.postings.count == 50)
    #expect(!result.isComplete)
}

@Test func smartRecruitersFetchesDetailsOnlyForNewOrChangedPostings() async throws {
    let items = [srItem("same"), srItem("rereleased", released: releasedB), srItem("retitled", name: "Staff Engineer"), srItem("blank"), srItem("new")]
    let stub = srStub(items, detailIDs: ["same", "rereleased", "retitled", "blank", "new"])
    func stored(_ id: String, description: String = "Stored description.") -> DiscoveredPostingPayload {
        DiscoveredPostingPayload(
            provider: .smartRecruiters, boardKey: grab.key, postingID: id,
            url: "https://jobs.smartrecruiters.com/Grab/\(id)-stored", title: "Lead Software Engineer, Backend",
            descriptionText: description, postedAt: JobBoardDates.iso8601(releasedA)
        )
    }
    let known = ["same": stored("same"), "rereleased": stored("rereleased"), "retitled": stored("retitled"), "blank": stored("blank", description: "")]

    let result = try await SmartRecruitersBoardClient(http: stub.http).fetchPostings(for: grab, known: known)

    let detailIDs = stub.requests.filter { !$0.path.hasSuffix("/postings") }.compactMap { $0.path.split(separator: "/").last.map(String.init) }
    #expect(detailIDs == ["rereleased", "retitled", "blank", "new"])
    #expect(result.isComplete)
    let same = try #require(result.postings.first { $0.postingID == "same" })
    #expect(same.descriptionText == "Stored description.")
    #expect(same.url == "https://jobs.smartrecruiters.com/Grab/same-stored")
    #expect(result.postings.first { $0.postingID == "new" }?.descriptionText.hasPrefix("Company Description") == true)
}

@Test func smartRecruitersPastTheBoundKeepsKnownPostingsAndSkipsNewOnes() async throws {
    let items = [srItem("known", released: releasedB), srItem("new")]
    let stub = srStub(items, detailIDs: ["known", "new"])
    let known = ["known": DiscoveredPostingPayload(
        provider: .smartRecruiters, boardKey: grab.key, postingID: "known", url: "https://jobs.smartrecruiters.com/Grab/known",
        title: "Lead Software Engineer, Backend", descriptionText: "Stored.", postedAt: JobBoardDates.iso8601(releasedA)
    )]

    let result = try await SmartRecruitersBoardClient(http: stub.http, maxDetailFetches: 0).fetchPostings(for: grab, known: known)

    #expect(stub.detailRequestCount == 0)
    #expect(result.postings.map(\.postingID) == ["known"])
    #expect(result.postings.first?.descriptionText == "Stored.")
    #expect(!result.isComplete)
}

@Test func smartRecruitersSummariesSkipDetailsAndEmptyBoardIsValid() async throws {
    let stub = srStub([srItem("a"), srItem("b", name: "Product Manager")], detailIDs: [])
    let clients = JobBoardClients(http: stub.http)

    let validation = try await JobBoardValidator(clients: clients).validate(grab)
    #expect(stub.detailRequestCount == 0)
    #expect(validation.companyName == "Grab")
    #expect(validation.reportsCompanyName)
    #expect(validation.sampleTitles == ["Lead Software Engineer, Backend", "Product Manager"])

    let empty = RoutedTransport { _ in (200, srList([])) }
    let unknown = try await JobBoardValidator(clients: JobBoardClients(http: empty.http))
        .validate(JobBoardReference(provider: .smartRecruiters, slug: "NoSuchCompany"))
    #expect(unknown.jobCount == 0)
    #expect(unknown.companyName == "NoSuchCompany")
    #expect(!unknown.reportsCompanyName)
    #expect(!JobBoardProvider.smartRecruiters.reportsUnknownBoards)
    #expect(JobBoardProvider.workable.reportsUnknownBoards)
}

@Test func smartRecruitersLocationTextDropsBlankPartsAndNotesWorkMode() {
    typealias Location = SmartRecruitersBoardClient.Location
    #expect(SmartRecruitersBoardClient.locationText(from: Location(city: "Bangalore", region: nil, country: "in", fullLocation: "Bangalore, , India", remote: false, hybrid: false)) == "Bangalore, India")
    #expect(SmartRecruitersBoardClient.locationText(from: Location(city: "Warsaw", region: nil, country: "pl", fullLocation: "Warsaw, Poland", remote: true, hybrid: false)) == "Warsaw, Poland (Remote)")
    #expect(SmartRecruitersBoardClient.locationText(from: Location(city: "Austin", region: "TX", country: "us", fullLocation: nil, remote: false, hybrid: true)) == "Austin, TX, us (Hybrid)")
    #expect(SmartRecruitersBoardClient.locationText(from: Location(city: nil, region: nil, country: nil, fullLocation: " , ", remote: true, hybrid: nil)) == "Remote")
}

// MARK: - In a discovery run

@MainActor
@Test func discoveryRunNeverCountsPostingsUnfetchedPastTheBoundAsMissing() async throws {
    let container = try DiscoveryContainer.makeModelContainer(inMemory: true)
    let context = container.mainContext
    var now = Date(timeIntervalSince1970: 1_790_000_000)

    func run(_ items: [String], maxDetailFetches: Int) async {
        let stub = srStub(items, detailIDs: ["a", "b", "c"])
        let http = stub.http
        now = now.addingTimeInterval(3_600)
        _ = await DiscoveryService.run(
            boards: [WatchedBoard(reference: grab, companyName: "Grab")],
            profile: DiscoverySearchProfile(),
            preferences: JobMatchPreferences(),
            savedSourceKeys: [],
            discoveryContext: context,
            now: now,
            clients: JobBoardClients(
                greenhouse: GreenhouseBoardClient(http: http),
                lever: LeverBoardClient(http: http),
                ashby: AshbyBoardClient(http: http),
                workable: WorkableBoardClient(http: http),
                smartRecruiters: SmartRecruitersBoardClient(http: http, maxDetailFetches: maxDetailFetches)
            )
        )
    }
    func job(_ id: String) throws -> DiscoveredJob {
        try #require(try context.fetch(FetchDescriptor<DiscoveredJob>()).first { $0.postingID == id })
    }

    await run([srItem("a"), srItem("b")], maxDetailFetches: 50)
    #expect(try job("a").descriptionText.hasPrefix("Company Description"))

    // "b" is gone from the list, but a new posting past the bound makes the scan incomplete.
    await run([srItem("a"), srItem("c")], maxDetailFetches: 0)
    await run([srItem("a"), srItem("c")], maxDetailFetches: 0)
    #expect(try job("b").consecutiveMisses == 0)
    #expect(try job("b").isOpen)
    #expect(try context.fetch(FetchDescriptor<DiscoveredJob>()).contains { $0.postingID == "c" } == false)

    // Once details fit, the scan is complete and misses count again.
    await run([srItem("a"), srItem("c")], maxDetailFetches: 50)
    #expect(try job("b").consecutiveMisses == 1)
    #expect(try job("c").isOpen)
}
