import Foundation
import SwiftData
import Testing
@testable import PipelineKit

@Test func companyLinkingBackfillsSharedProfilesByNormalizedName() throws {
    let container = try makeCompanyContainer()
    let context = ModelContext(container)

    let first = JobApplication(
        companyName: "OpenAI",
        role: "iOS Engineer",
        location: "San Francisco"
    )
    let second = JobApplication(
        companyName: "OpenAI, Inc.",
        role: "Platform Engineer",
        location: "Remote"
    )

    context.insert(first)
    context.insert(second)
    try context.save()

    let linkedCount = try CompanyLinkingService.backfillApplicationsIfNeeded(in: context)
    let companies = try context.fetch(FetchDescriptor<CompanyProfile>())

    #expect(linkedCount == 2)
    #expect(companies.count == 1)
    #expect(first.company?.id == second.company?.id)
    #expect(first.companyName == "OpenAI")
    #expect(second.companyName == "OpenAI, Inc.")
}

@Test func companyResearchApplyPersistsSourcesAndSalarySnapshots() throws {
    let container = try makeCompanyContainer()
    let context = ModelContext(container)

    let company = CompanyProfile(
        name: "Anthropic",
        userRating: 5,
        notesMarkdown: "Manual notes should stay untouched."
    )
    context.insert(company)
    try context.save()

    let result = CompanyResearchResult(
        websiteURL: "https://anthropic.com",
        linkedInURL: nil,
        glassdoorURL: nil,
        levelsFYIURL: nil,
        teamBlindURL: nil,
        industry: "AI Research",
        sizeBand: .enterprise,
        headquarters: "San Francisco, CA",
        summary: "Anthropic builds frontier AI systems with a strong safety focus.",
        sources: [
            CompanyResearchSourcePayload(
                title: "Company Website",
                urlString: "https://anthropic.com",
                sourceKind: .companyWebsite,
                fetchStatus: .fetched,
                contentExcerpt: "Anthropic builds reliable AI systems.",
                fetchedText: "Anthropic builds reliable AI systems.",
                errorMessage: nil,
                orderIndex: 0
            ),
            CompanyResearchSourcePayload(
                title: "Glassdoor Search",
                urlString: "https://www.google.com/search?q=anthropic+glassdoor",
                sourceKind: .search,
                fetchStatus: .failed,
                contentExcerpt: nil,
                fetchedText: nil,
                errorMessage: "Blocked",
                orderIndex: 1
            )
        ],
        salaryFindings: [
            CompanyResearchSalaryFinding(
                roleTitle: "Research Engineer",
                location: "San Francisco",
                sourceName: "Levels.fyi",
                sourceURLString: "https://www.levels.fyi",
                notes: "Estimated band",
                confidenceNotes: "Best-effort estimate",
                currency: .usd,
                seniority: .staff,
                minBaseCompensation: 220_000,
                maxBaseCompensation: 260_000,
                minTotalCompensation: 260_000,
                maxTotalCompensation: 340_000
            )
        ],
        usage: AIUsageMetrics(promptTokens: 100, completionTokens: 50, totalTokens: 150),
        rawResponseText: "{\"summary\":\"Anthropic...\"}"
    )

    let snapshot = try CompanyResearchService.applyResearchResult(
        result,
        to: company,
        provider: .openAI,
        model: "gpt-5-mini",
        applicationID: nil,
        requestStatus: .succeeded,
        startedAt: Date(timeIntervalSinceReferenceDate: 100),
        finishedAt: Date(timeIntervalSinceReferenceDate: 120),
        in: context
    )

    #expect(snapshot.requestStatus == AIUsageRequestStatus.succeeded)
    #expect(company.notesMarkdown == "Manual notes should stay untouched.")
    #expect(company.lastResearchSummary?.contains("Anthropic builds frontier AI systems") == true)
    #expect(company.industry == "AI Research")
    #expect(company.sizeBand == CompanySizeBand.enterprise)
    #expect(company.sortedResearchSources.count == 2)
    #expect(company.sortedSalarySnapshots.count == 1)
    #expect(company.sortedSalarySnapshots.first?.sourceName == "Levels.fyi")
    #expect(company.sortedSalarySnapshots.first?.seniority == .staff)
}

@Test func companyResearchValidationRejectsSearchInterstitialPages() {
    let company = CompanyProfile(name: "Moloco")
    let validation = CompanyResearchService.validateEvidence(
        text: CompanyResearchService.normalizeEvidenceText(
            "Google Search Please click here if you are not redirected within a few seconds. Send feedback."
        ),
        company: company,
        sourceKind: .search,
        requestedURLString: "https://www.google.com/search?q=moloco",
        resolvedURLString: "https://www.google.com/search?q=moloco",
        acquisitionMethod: .urlSession,
        fallbackTitle: "Company Search"
    )

    #expect(validation.validationStatus == .invalid)
    #expect(validation.fetchStatus == .invalid)
}

@Test func companyResearchValidationMarksLinkedInLoginWallsBlocked() {
    let company = CompanyProfile(name: "Moloco")
    let validation = CompanyResearchService.validateEvidence(
        text: CompanyResearchService.normalizeEvidenceText(
            "Join LinkedIn Sign in to view more about Moloco and open jobs."
        ),
        company: company,
        sourceKind: .linkedIn,
        requestedURLString: "https://www.linkedin.com/company/moloco",
        resolvedURLString: "https://www.linkedin.com/company/moloco",
        acquisitionMethod: .urlSession,
        fallbackTitle: "LinkedIn"
    )

    #expect(validation.validationStatus == .blocked)
    #expect(validation.fetchStatus == .blocked)
}

@Test func companyResearchRunStatusReturnsPartialForMixedEvidence() {
    let runStatus = CompanyResearchService.runStatus(
        for: [
            CompanyResearchSourcePayload(
                title: "Company Website",
                urlString: "https://moloco.com",
                sourceKind: .companyWebsite,
                fetchStatus: .verified,
                contentExcerpt: "Moloco builds machine learning advertising products.",
                fetchedText: "Moloco builds machine learning advertising products for app marketers.",
                errorMessage: nil,
                orderIndex: 0,
                resolvedURLString: "https://moloco.com",
                validationStatus: .verified,
                acquisitionMethod: .urlSession,
                validationReason: "Validated company-specific evidence.",
                confidence: .high
            ),
            CompanyResearchSourcePayload(
                title: "LinkedIn",
                urlString: "https://www.linkedin.com/company/moloco",
                sourceKind: .linkedIn,
                fetchStatus: .blocked,
                contentExcerpt: nil,
                fetchedText: nil,
                errorMessage: "HTTP 999",
                orderIndex: 1,
                resolvedURLString: nil,
                validationStatus: .blocked,
                acquisitionMethod: .urlSession,
                validationReason: "The source appears blocked, gated, or anti-bot protected.",
                confidence: .low
            )
        ],
        summary: "Moloco is an ad-tech company focused on machine learning."
    )

    #expect(runStatus == .partial)
}

@Test func companyResearchRunStatusFailsWithoutVerifiedEvidence() {
    let runStatus = CompanyResearchService.runStatus(
        for: [
            CompanyResearchSourcePayload(
                title: "Company Search",
                urlString: "https://www.google.com/search?q=moloco",
                sourceKind: .search,
                fetchStatus: .invalid,
                contentExcerpt: nil,
                fetchedText: nil,
                errorMessage: "Search interstitial",
                orderIndex: 0,
                resolvedURLString: nil,
                validationStatus: .invalid,
                acquisitionMethod: .urlSession,
                validationReason: "Search results or redirect page, not a usable source page.",
                confidence: .low
            )
        ],
        summary: nil
    )

    #expect(runStatus == .failed)
}

private let uncitedResearchAnswer = """
UNCITED-ANSWER Acme is a fast-growing enterprise software company headquartered in Springfield with roughly 2,000 employees, \
strong engineering culture, generous compensation, and a recently announced expansion into three new markets.
"""

private struct StubResearchSearchProvider: CompanyResearchSearchProviding {
    let response: AIWebSearchResponse

    func groundedWebSearch(
        provider: AIProvider,
        apiKey: String,
        model: String,
        query: String,
        systemPrompt: String?,
        domains: [String],
        maxTokens: Int
    ) async throws -> AIWebSearchResponse {
        response
    }
}

@Test func companyResearchDropsUncitedSearchAnswers() async {
    let company = CompanyProfile(name: "Acme", websiteURL: "https://acme.com")
    let search = await CompanyResearchService.collectProviderSearchPayloads(
        provider: .openAI,
        apiKey: "test",
        model: "test",
        company: company,
        application: nil,
        via: StubResearchSearchProvider(response: AIWebSearchResponse(text: uncitedResearchAnswer, citations: [])),
        startIndex: 1
    )

    #expect(search.payloads.isEmpty)
    #expect(search.uncitedIntentCount > 0)

    let website = CompanyResearchSourcePayload(
        title: "Company Website",
        urlString: "https://acme.com",
        sourceKind: .companyWebsite,
        fetchStatus: .verified,
        contentExcerpt: "Acme builds workflow software.",
        fetchedText: "Acme builds workflow software for operations teams.",
        errorMessage: nil,
        orderIndex: 0,
        validationStatus: .verified,
        acquisitionMethod: .urlSession,
        confidence: .high
    )
    let prompt = CompanyResearchService.makePrompt(
        company: company,
        application: nil,
        sources: ([website] + search.payloads).filter(\.synthesisEligible)
    )
    #expect(prompt.contains("Acme builds workflow software for operations teams."))
    #expect(!prompt.contains("UNCITED-ANSWER"))

    let withVerifiedSource = CompanyResearchService.runStatus(
        for: [website],
        summary: "Acme builds workflow software.",
        hasUnsuccessfulSearchIntents: true
    )
    #expect(withVerifiedSource == .partial)

    let withNothingElse = CompanyResearchService.runStatus(
        for: search.payloads,
        summary: "Acme builds workflow software.",
        hasUnsuccessfulSearchIntents: true
    )
    #expect(withNothingElse == .failed)
}

@Test func companyResearchCitationExcerptExcludesModelAnswer() async {
    let company = CompanyProfile(name: "Acme", websiteURL: "https://acme.com")
    let snippet = "Acme builds workflow automation software used by operations teams at mid-size companies, and Acme publishes its engineering blog and open roles on its careers page."
    let search = await CompanyResearchService.collectProviderSearchPayloads(
        provider: .openAI,
        apiKey: "test",
        model: "test",
        company: company,
        application: nil,
        via: StubResearchSearchProvider(response: AIWebSearchResponse(
            text: uncitedResearchAnswer,
            citations: [AIWebSearchCitation(title: "About Acme", urlString: "https://www.acme.com/about", snippet: snippet)]
        )),
        startIndex: 0
    )

    #expect(!search.payloads.isEmpty)
    #expect(search.uncitedIntentCount == 0)
    for payload in search.payloads {
        #expect(payload.fetchedText == snippet)
        #expect(payload.contentExcerpt?.contains("UNCITED-ANSWER") == false)
        #expect(payload.validationStatus == .verified)
        #expect(payload.confidence == .high)
    }
}

@Test func companyResearchHostMatchingRequiresExactHostOrSubdomain() {
    #expect(CompanyResearchService.hostMatches("acme.com", domain: "acme.com"))
    #expect(CompanyResearchService.hostMatches("jobs.acme.com", domain: "acme.com"))
    #expect(!CompanyResearchService.hostMatches("evilacme.com", domain: "acme.com"))
    #expect(!CompanyResearchService.hostMatches("acme.com.evil.io", domain: "acme.com"))

    #expect(CompanyResearchService.inferSourceKind(from: "https://www.linkedin.com/company/acme", fallback: .search) == .linkedIn)
    #expect(CompanyResearchService.inferSourceKind(from: "https://notlinkedin.com/company/acme", fallback: .search) == .search)
    #expect(CompanyResearchService.inferSourceKind(from: "https://glassdoor.com.evil.io/acme", fallback: .search) == .search)
}

@Test func companyResearchValidationRejectsProviderSearchWithoutCitationURL() {
    let company = CompanyProfile(name: "Acme", websiteURL: "https://acme.com")
    let validation = CompanyResearchService.validateEvidence(
        text: CompanyResearchService.normalizeEvidenceText(uncitedResearchAnswer),
        company: company,
        sourceKind: .companyWebsite,
        requestedURLString: "pipeline://search/companyWebsite",
        resolvedURLString: "pipeline://search/companyWebsite",
        acquisitionMethod: .providerSearch,
        fallbackTitle: "Company Search"
    )

    #expect(validation.validationStatus == .invalid)
}

@Test func companyCompensationComparisonIncludesInternalAndExternalRows() async throws {
    let company = CompanyProfile(name: "Stripe")
    let current = JobApplication(
        companyName: "Stripe",
        role: "Backend Engineer",
        location: "Remote",
        currency: .usd,
        expectedSalaryMin: 180_000,
        expectedSalaryMax: 220_000,
        company: company
    )
    let peer = JobApplication(
        companyName: "Stripe",
        role: "Senior Backend Engineer",
        location: "New York",
        currency: .usd,
        expectedSalaryMin: 210_000,
        expectedSalaryMax: 250_000,
        company: company
    )
    let external = CompanySalarySnapshot(
        roleTitle: "Backend Engineer",
        location: "Remote",
        sourceName: "Glassdoor",
        currency: .eur,
        minBaseCompensation: 150_000,
        maxBaseCompensation: 190_000,
        company: company
    )

    company.applications = [current, peer]
    company.salarySnapshots = [external]

    let service = CompanyCompensationComparisonService(
        exchangeRateService: FixedExchangeRateProvider(rate: 1.2)
    )

    let comparison = await service.makeComparison(
        for: current,
        company: company,
        baseCurrency: .usd
    )

    #expect(comparison.internalRows.count == 1)
    #expect(comparison.externalRows.count == 1)
    #expect(comparison.currentApplicationRangeText?.contains("$180") == true)
    #expect(comparison.externalRows.first?.rangeText.contains("$180") == true)
}

private func makeCompanyContainer() throws -> ModelContainer {
    let schema = Schema([
        JobApplication.self,
        JobSearchCycle.self,
        SearchGoal.self,
        InterviewLog.self,
        CompanyProfile.self,
        CompanyResearchSnapshot.self,
        CompanyResearchSource.self,
        CompanySalarySnapshot.self,
        Contact.self,
        ApplicationContactLink.self,
        ApplicationActivity.self,
        InterviewDebrief.self,
        RejectionLog.self,
        InterviewQuestionEntry.self,
        InterviewLearningSnapshot.self,
        RejectionLearningSnapshot.self,
        ApplicationTask.self,
        FollowUpStep.self,
        ApplicationChecklistSuggestion.self,
        ApplicationAttachment.self,
        CoverLetterDraft.self,
        ATSCompatibilityAssessment.self,
        ATSCompatibilityScanRun.self,
        ResumeMasterRevision.self,
        ResumeJobSnapshot.self,
        AIUsageRecord.self,
        AIModelRate.self
    ])
    let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
    return try ModelContainer(for: schema, configurations: [configuration])
}

private struct FixedExchangeRateProvider: ExchangeRateProviding {
    let rate: Double

    func convert(amount: Int, from: Currency, to: Currency, on date: Date) async -> ExchangeRateService.ConversionResult? {
        if from == to {
            return ExchangeRateService.ConversionResult(amount: Double(amount), rateDate: date, usedFallback: false)
        }
        return ExchangeRateService.ConversionResult(amount: Double(amount) * rate, rateDate: date, usedFallback: false)
    }
}
