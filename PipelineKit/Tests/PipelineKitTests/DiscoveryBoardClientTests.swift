import Foundation
import Testing
@testable import PipelineKit

private final class StubBoardTransport: @unchecked Sendable {
    typealias Route = (status: Int, body: String, headers: [String: String])

    private let lock = NSLock()
    private let routes: [String: Route]
    private var requested: [URL] = []

    /// Routes are keyed by `host + path`, optionally with `?query` for an exact query match.
    init(_ routes: [String: Route]) {
        self.routes = routes
    }

    var requestedURLs: [URL] {
        lock.lock()
        defer { lock.unlock() }
        return requested
    }

    var transport: JobBoardTransport {
        { [self] request in
            let url = try #require(request.url)
            lock.withLock { requested.append(url) }

            let base = (url.host ?? "") + url.path
            let route = routes[base + "?" + (url.query ?? "")] ?? routes[base] ?? (404, "", [:])
            let response = try #require(HTTPURLResponse(
                url: url,
                statusCode: route.status,
                httpVersion: nil,
                headerFields: route.headers
            ))
            return (Data(route.body.utf8), response)
        }
    }

    func clients(maxResponseBytes: Int = JobBoardHTTPClient.defaultMaxResponseBytes, leverPageSize: Int = 100) -> JobBoardClients {
        let http = JobBoardHTTPClient(transport: transport, maxResponseBytes: maxResponseBytes)
        return JobBoardClients(
            greenhouse: GreenhouseBoardClient(http: http),
            lever: LeverBoardClient(http: http, pageSize: leverPageSize),
            ashby: AshbyBoardClient(http: http),
            workable: WorkableBoardClient(http: http),
            smartRecruiters: SmartRecruitersBoardClient(http: http)
        )
    }
}

private func ok(_ body: String) -> StubBoardTransport.Route {
    (200, body, ["Content-Type": "application/json"])
}

private func fetchError(_ body: () async throws -> Void) async -> JobBoardFetchError? {
    do {
        try await body()
        return nil
    } catch let error as JobBoardFetchError {
        return error
    } catch {
        return nil
    }
}

private func leverPosting(_ id: String) -> String {
    """
    {"id":"\(id)","text":"Role \(id)","hostedUrl":"https://jobs.lever.co/acme/\(id)","categories":{"location":"Bengaluru"},"descriptionPlain":"About \(id)","lists":[],"additionalPlain":"","createdAt":1787543704191}
    """
}

private let greenhouseJobsFixture = """
{
  "jobs": [
    {
      "id": 8172487,
      "title": " Backend Engineer ",
      "absolute_url": "https://boards.greenhouse.io/acme/jobs/8172487",
      "location": {"name": "Dublin"},
      "content": "&lt;h2&gt;About &amp;amp; us&lt;/h2&gt;&lt;p&gt;We build &lt;strong&gt;payments&lt;/strong&gt;.&lt;/p&gt;&lt;ul&gt;&lt;li&gt;Swift&lt;/li&gt;&lt;li&gt;Go&lt;/li&gt;&lt;/ul&gt;",
      "updated_at": "2026-09-25T16:45:00-04:00",
      "first_published": "2026-09-03T13:30:34-04:00",
      "company_name": "Acme Payments"
    },
    {
      "id": 42,
      "title": "Designer",
      "absolute_url": "https://boards.greenhouse.io/acme/jobs/42",
      "location": null,
      "updated_at": "2026-09-20T10:00:00Z",
      "company_name": "Acme Payments"
    }
  ],
  "meta": {"total": 2}
}
"""

// MARK: - Provider parsing

@Test func greenhouseClientParsesJobsAndUnescapesContent() async throws {
    let stub = StubBoardTransport([
        "boards-api.greenhouse.io/v1/boards/acme/jobs?content=true": ok(greenhouseJobsFixture)
    ])
    let reference = JobBoardReference(provider: .greenhouse, slug: "acme")

    let result = try await stub.clients().greenhouse.fetchPostings(for: reference)

    #expect(result.isComplete)
    #expect(result.companyName == "Acme Payments")
    #expect(result.postings.count == 2)

    let first = try #require(result.postings.first)
    #expect(first.provider == .greenhouse)
    #expect(first.boardKey == "greenhouse:acme")
    #expect(first.postingID == "8172487")
    #expect(first.sourceKey == "greenhouse:acme:8172487")
    #expect(first.title == "Backend Engineer")
    #expect(first.url == "https://boards.greenhouse.io/acme/jobs/8172487")
    #expect(first.locationText == "Dublin")
    #expect(first.descriptionText == "About & us\n\nWe build payments.\n\n• Swift\n• Go")
    #expect(first.postedAt == ISO8601DateFormatter().date(from: "2026-09-03T17:30:34Z"))
    #expect(first.updatedAt == ISO8601DateFormatter().date(from: "2026-09-25T20:45:00Z"))

    let second = result.postings[1]
    #expect(second.postedAt == nil)
    #expect(second.updatedAt != nil)
    #expect(second.locationText == nil)
    #expect(second.descriptionText.isEmpty)
}

@Test func leverClientParsesPostingAndBuildsPlainDescription() async throws {
    let body = """
    [{
      "id": "fa6c100a",
      "text": "Area Collections Manager",
      "hostedUrl": "https://jobs.lever.co/cred/fa6c100a",
      "categories": {"location": "bengaluru", "team": "collections"},
      "descriptionPlain": "Prefr is a digital lending platform.",
      "lists": [{"text": "What you will do:", "content": "<li>Own collections</li><li>Manage agencies</li>"}],
      "additionalPlain": "Equal opportunity employer.",
      "createdAt": 1787543704191
    }]
    """
    let stub = StubBoardTransport(["api.lever.co/v0/postings/cred": ok(body)])
    let reference = JobBoardReference(provider: .lever, slug: "cred")

    let result = try await stub.clients().lever.fetchPostings(for: reference)

    #expect(result.isComplete)
    let posting = try #require(result.postings.first)
    #expect(posting.sourceKey == "lever:cred:fa6c100a")
    #expect(posting.title == "Area Collections Manager")
    #expect(posting.url == "https://jobs.lever.co/cred/fa6c100a")
    #expect(posting.locationText == "bengaluru")
    #expect(posting.descriptionText == """
    Prefr is a digital lending platform.

    What you will do:
    • Own collections
    • Manage agencies

    Equal opportunity employer.
    """)
    #expect(posting.postedAt == Date(timeIntervalSince1970: 1_787_543_704.191))
    #expect(stub.requestedURLs.first?.query == "mode=json&skip=0&limit=100")
}

@Test func ashbyClientParsesJobsWithCompensationAndExcludesUnlisted() async throws {
    let body = """
    {
      "apiVersion": "1",
      "jobs": [
        {
          "id": "34413f8d",
          "title": " Security Engineer, Cloud",
          "location": "New York, NY (HQ)",
          "isListed": true,
          "jobUrl": "https://jobs.ashbyhq.com/ramp/34413f8d",
          "descriptionPlain": "ABOUT RAMP\\n\\nRamp builds finance software.",
          "publishedAt": "2026-04-07T17:12:35.753+00:00",
          "compensation": {
            "compensationTierSummary": "$211.4K – $290.6K • Offers Equity",
            "scrapeableCompensationSalarySummary": "$211.4K - $290.6K"
          }
        },
        {
          "id": "hidden-1",
          "title": "Confidential Role",
          "location": "Remote",
          "isListed": false,
          "jobUrl": "https://jobs.ashbyhq.com/ramp/hidden-1",
          "descriptionPlain": "Not public."
        },
        {
          "id": "html-only",
          "title": "Designer",
          "jobUrl": "https://jobs.ashbyhq.com/ramp/html-only",
          "descriptionHtml": "<p>Design things</p>"
        }
      ]
    }
    """
    let stub = StubBoardTransport([
        "api.ashbyhq.com/posting-api/job-board/ramp?includeCompensation=true": ok(body)
    ])
    let reference = JobBoardReference(provider: .ashby, slug: "ramp")

    let result = try await stub.clients().ashby.fetchPostings(for: reference)

    #expect(result.isComplete)
    #expect(result.postings.map(\.postingID) == ["34413f8d", "html-only"])

    let first = result.postings[0]
    #expect(first.sourceKey == "ashby:ramp:34413f8d")
    #expect(first.title == "Security Engineer, Cloud")
    #expect(first.locationText == "New York, NY (HQ)")
    #expect(first.descriptionText == "ABOUT RAMP\n\nRamp builds finance software.")
    #expect(first.compensationText == "$211.4K – $290.6K • Offers Equity")
    #expect(first.postedAt != nil)

    #expect(result.postings[1].descriptionText == "Design things")
    #expect(result.postings[1].compensationText == nil)
}

@Test func boardClientsSkipMalformedJobsAndMarkScanIncomplete() async throws {
    let stub = StubBoardTransport([
        "boards-api.greenhouse.io/v1/boards/acme/jobs": ok("""
        {"jobs": [
          {"id": 1, "title": "Valid", "absolute_url": "https://boards.greenhouse.io/acme/jobs/1"},
          {"id": "not-a-number", "title": "Broken"},
          null,
          {"id": 2, "title": "Also valid", "absolute_url": "https://boards.greenhouse.io/acme/jobs/2"}
        ]}
        """),
        "api.ashbyhq.com/posting-api/job-board/acme": ok("""
        {"jobs": [
          {"id": "a", "title": "Valid", "jobUrl": "https://jobs.ashbyhq.com/acme/a"},
          {"title": "Missing id and URL"}
        ]}
        """),
        "api.lever.co/v0/postings/acme?mode=json&skip=0&limit=2": ok("[\(leverPosting("a")),{\"id\":\"b\"}]"),
        "api.lever.co/v0/postings/acme?mode=json&skip=2&limit=2": ok("[\(leverPosting("c"))]")
    ])
    let clients = stub.clients(leverPageSize: 2)

    let greenhouse = try await clients.greenhouse.fetchPostings(for: JobBoardReference(provider: .greenhouse, slug: "acme"))
    #expect(greenhouse.postings.map(\.postingID) == ["1", "2"])
    #expect(!greenhouse.isComplete)

    let ashby = try await clients.ashby.fetchPostings(for: JobBoardReference(provider: .ashby, slug: "acme"))
    #expect(ashby.postings.map(\.postingID) == ["a"])
    #expect(!ashby.isComplete)

    // The skipped posting still counts toward the page size, so paging continues.
    let lever = try await clients.lever.fetchPostings(for: JobBoardReference(provider: .lever, slug: "acme"))
    #expect(lever.postings.map(\.postingID) == ["a", "c"])
    #expect(!lever.isComplete)
}

// MARK: - Lever paging and region

@Test func leverClientPagesUntilShortPage() async throws {
    let stub = StubBoardTransport([
        "api.lever.co/v0/postings/acme?mode=json&skip=0&limit=2": ok("[\(leverPosting("a")),\(leverPosting("b"))]"),
        "api.lever.co/v0/postings/acme?mode=json&skip=2&limit=2": ok("[\(leverPosting("c"))]")
    ])

    let result = try await stub.clients(leverPageSize: 2).lever
        .fetchPostings(for: JobBoardReference(provider: .lever, slug: "acme"))

    #expect(result.isComplete)
    #expect(result.postings.map(\.postingID) == ["a", "b", "c"])
    #expect(stub.requestedURLs.count == 2)
}

@Test func leverClientMarksScanIncompleteWhenLaterPageFails() async throws {
    let stub = StubBoardTransport([
        "api.lever.co/v0/postings/acme?mode=json&skip=0&limit=2": ok("[\(leverPosting("a")),\(leverPosting("b"))]"),
        "api.lever.co/v0/postings/acme?mode=json&skip=2&limit=2": (500, "", [:])
    ])

    let result = try await stub.clients(leverPageSize: 2).lever
        .fetchPostings(for: JobBoardReference(provider: .lever, slug: "acme"))

    #expect(!result.isComplete)
    #expect(result.postings.map(\.postingID) == ["a", "b"])
}

@Test func leverClientUsesEUHostForEURegion() async throws {
    let stub = StubBoardTransport(["api.eu.lever.co/v0/postings/acme": ok("[\(leverPosting("a"))]")])
    let reference = JobBoardReference(provider: .lever, slug: "acme", region: .eu)

    let result = try await stub.clients().lever.fetchPostings(for: reference)

    #expect(reference.key == "lever-eu:acme")
    #expect(result.postings.first?.sourceKey == "lever-eu:acme:a")
    #expect(stub.requestedURLs.first?.host == "api.eu.lever.co")
}

// MARK: - Errors and limits

@Test func boardClientMapsHTTPErrors() async {
    let reference = JobBoardReference(provider: .ashby, slug: "acme")
    let path = "api.ashbyhq.com/posting-api/job-board/acme"

    let notFound = await fetchError {
        _ = try await StubBoardTransport([path: (404, "", [:])]).clients().ashby.fetchPostings(for: reference)
    }
    guard case .notFound = notFound else {
        Issue.record("Expected notFound, got \(String(describing: notFound))")
        return
    }

    let rateLimited = await fetchError {
        _ = try await StubBoardTransport([path: (429, "", ["Retry-After": "30"])]).clients().ashby.fetchPostings(for: reference)
    }
    guard case .rateLimited(let retryAfter) = rateLimited else {
        Issue.record("Expected rateLimited, got \(String(describing: rateLimited))")
        return
    }
    #expect(retryAfter == 30)

    let server = await fetchError {
        _ = try await StubBoardTransport([path: (500, "", [:])]).clients().ashby.fetchPostings(for: reference)
    }
    guard case .server(let status) = server else {
        Issue.record("Expected server, got \(String(describing: server))")
        return
    }
    #expect(status == 500)

    let invalid = await fetchError {
        _ = try await StubBoardTransport([path: ok("{\"jobs\": \"nope\"")]).clients().ashby.fetchPostings(for: reference)
    }
    guard case .invalidResponse = invalid else {
        Issue.record("Expected invalidResponse, got \(String(describing: invalid))")
        return
    }

    let wrongShape = await fetchError {
        _ = try await StubBoardTransport([path: ok("{\"jobs\": \"nope\"}")]).clients().ashby.fetchPostings(for: reference)
    }
    guard case .invalidResponse = wrongShape else {
        Issue.record("Expected invalidResponse, got \(String(describing: wrongShape))")
        return
    }
}

@Test func boardClientWrapsTransportFailures() async {
    let http = JobBoardHTTPClient(transport: { _ in throw URLError(.notConnectedToInternet) })
    let error = await fetchError {
        _ = try await AshbyBoardClient(http: http).fetchPostings(for: JobBoardReference(provider: .ashby, slug: "acme"))
    }
    guard case .transport(let underlying) = error else {
        Issue.record("Expected transport, got \(String(describing: error))")
        return
    }
    #expect((underlying as? URLError)?.code == .notConnectedToInternet)
}

@Test func boardClientRejectsOversizedResponse() async {
    let padding = String(repeating: " ", count: 2_048)
    let stub = StubBoardTransport(["api.ashbyhq.com/posting-api/job-board/acme": ok("{\"jobs\": []\(padding)}")])

    let error = await fetchError {
        _ = try await stub.clients(maxResponseBytes: 1_024).ashby
            .fetchPostings(for: JobBoardReference(provider: .ashby, slug: "acme"))
    }
    guard case .responseTooLarge = error else {
        Issue.record("Expected responseTooLarge, got \(String(describing: error))")
        return
    }
}

// MARK: - URL detection

@Test func jobBoardURLParserRecognizesBoardPatterns() {
    let greenhouse = { (slug: String) in JobBoardReference(provider: .greenhouse, slug: slug) }
    let cases: [(String, JobBoardReference?)] = [
        ("https://boards.greenhouse.io/acme", greenhouse("acme")),
        ("https://boards.greenhouse.io/acme/jobs/12345", greenhouse("acme")),
        ("https://boards.greenhouse.io/acme/jobs/12345?gh_src=abc", greenhouse("acme")),
        ("https://job-boards.greenhouse.io/acme", greenhouse("acme")),
        ("https://job-boards.greenhouse.io/acme/jobs/12345", greenhouse("acme")),
        ("https://boards.greenhouse.io/embed/job_board?for=acme", greenhouse("acme")),
        ("https://boards.greenhouse.io/embed/job_app?for=acme&token=12345", greenhouse("acme")),
        ("HTTPS://Boards.Greenhouse.IO/Embed/Job_Board?FOR=acme", greenhouse("acme")),
        ("https://jobs.lever.co/cred", JobBoardReference(provider: .lever, slug: "cred")),
        ("https://jobs.lever.co/cred/fa6c100a-0fe0-4892-a8a3-8d2169d5005e", JobBoardReference(provider: .lever, slug: "cred")),
        ("jobs.lever.co/cred?lever-source=linkedin", JobBoardReference(provider: .lever, slug: "cred")),
        ("https://JOBS.LEVER.CO/cred", JobBoardReference(provider: .lever, slug: "cred")),
        ("https://jobs.eu.lever.co/acme", JobBoardReference(provider: .lever, slug: "acme", region: .eu)),
        ("https://jobs.eu.lever.co/acme/123", JobBoardReference(provider: .lever, slug: "acme", region: .eu)),
        ("https://jobs.ashbyhq.com/ramp", JobBoardReference(provider: .ashby, slug: "ramp")),
        ("https://jobs.ashbyhq.com/ramp/34413f8d?utm_source=x", JobBoardReference(provider: .ashby, slug: "ramp")),
        ("https://Jobs.AshbyHQ.com/ramp", JobBoardReference(provider: .ashby, slug: "ramp")),
        ("https://apply.workable.com/huggingface", JobBoardReference(provider: .workable, slug: "huggingface")),
        ("https://apply.workable.com/huggingface/", JobBoardReference(provider: .workable, slug: "huggingface")),
        ("https://apply.workable.com/practicetek/j/406A3A0710", JobBoardReference(provider: .workable, slug: "practicetek")),
        ("https://apply.workable.com/HuggingFace/j/F4C096B22E/apply", JobBoardReference(provider: .workable, slug: "huggingface")),
        ("https://huggingface.workable.com/", JobBoardReference(provider: .workable, slug: "huggingface")),
        ("https://jobs.smartrecruiters.com/Grab/744000151842122-lead-software-engineer-backend", JobBoardReference(provider: .smartRecruiters, slug: "Grab")),
        ("https://careers.smartrecruiters.com/AWIEngineering", JobBoardReference(provider: .smartRecruiters, slug: "AWIEngineering")),
        ("https://careers.smartrecruiters.com/Grab?search=engineering", JobBoardReference(provider: .smartRecruiters, slug: "Grab"))
    ]

    for (url, expected) in cases {
        let match = JobBoardURLParser.parse(url)
        #expect(match?.reference == expected, "\(url)")
        #expect(match?.needsConfirmation == false, "\(url)")
    }
}

@Test func jobBoardURLParserFlagsGreenhouseJobIDOnCustomDomain() {
    for url in ["https://careers.acme.com/jobs?gh_jid=12345", "https://acme.com/open-roles/?GH_JID=12345"] {
        let match = JobBoardURLParser.parse(url)
        #expect(match?.reference == nil, "\(url)")
        #expect(match?.needsConfirmation == true, "\(url)")
        #expect(match?.reason == .greenhouseBoardNameRequired, "\(url)")
    }
}

@Test func jobBoardURLParserIgnoresUnrelatedURLs() {
    for url in [
        "",
        "https://www.linkedin.com/jobs/view/123",
        "https://boards.greenhouse.io/",
        "https://boards.greenhouse.io/embed/job_board",
        "https://jobs.lever.co/",
        "https://evil-lever.co/acme",
        "https://jobs.lever.co.evil.io/acme",
        "https://apply.workable.com/",
        "https://apply.workable.com/j/A48787EB04",
        "https://jobs.workable.com/search?query=ios",
        "https://www.workable.com/pricing",
        "https://huggingface.workable.com.evil.io/",
        "https://jobs.smartrecruiters.com/",
        "https://jobs.smartrecruiters.com/external-referrals/company/Grab/publication/b0b84f82",
        "https://smartrecruiters.com.evil.io/Grab"
    ] {
        #expect(JobBoardURLParser.parse(url) == nil, "\(url)")
    }
}

// MARK: - Validation

@Test func jobBoardValidatorAcceptsEmptyBoard() async throws {
    let stub = StubBoardTransport([
        "boards-api.greenhouse.io/v1/boards/acme/jobs": ok("{\"jobs\": [], \"meta\": {\"total\": 0}}"),
        "boards-api.greenhouse.io/v1/boards/acme": ok("{\"name\": \"Acme\", \"content\": \"\"}"),
        "api.lever.co/v0/postings/quiet": ok("[]")
    ])
    let validator = JobBoardValidator(clients: stub.clients())

    let greenhouse = try await validator.validate(JobBoardReference(provider: .greenhouse, slug: "acme"))
    #expect(greenhouse.jobCount == 0)
    #expect(greenhouse.sampleTitles.isEmpty)
    #expect(greenhouse.companyName == "Acme")

    let lever = try await validator.validate(JobBoardReference(provider: .lever, slug: "quiet"))
    #expect(lever.jobCount == 0)
    #expect(lever.companyName == "quiet")
}

@Test func jobBoardValidatorUsesBoardCompanyNameOverSlug() async throws {
    let jobs = (1...7).map { index in
        """
        {"id": \(index), "title": "Role \(index)", "absolute_url": "https://boards.greenhouse.io/acmeinc/jobs/\(index)"}
        """
    }
    let stub = StubBoardTransport([
        "boards-api.greenhouse.io/v1/boards/acmeinc/jobs": ok("{\"jobs\": [\(jobs.joined(separator: ","))]}"),
        "boards-api.greenhouse.io/v1/boards/acmeinc": ok("{\"name\": \"Prefr by Acme\", \"content\": \"\"}")
    ])
    let reference = JobBoardReference(provider: .greenhouse, slug: "acmeinc")

    let validation = try await JobBoardValidator(clients: stub.clients()).validate(reference)

    #expect(validation.reference == reference)
    #expect(validation.companyName == "Prefr by Acme")
    #expect(validation.jobCount == 7)
    #expect(validation.sampleTitles == ["Role 1", "Role 2", "Role 3", "Role 4", "Role 5"])
}

@Test func jobBoardValidatorReportsMissingBoardAsNotFound() async {
    let validator = JobBoardValidator(clients: StubBoardTransport([:]).clients())
    let error = await fetchError {
        _ = try await validator.validate(JobBoardReference(provider: .ashby, slug: "missing"))
    }
    guard case .notFound = error else {
        Issue.record("Expected notFound, got \(String(describing: error))")
        return
    }
}
