import Foundation
import SwiftData
import Testing
@testable import PipelineKit

private func makeSharedContainer() throws -> ModelContainer {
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
        ResumeMasterRevision.self,
        ResumeJobSnapshot.self,
        JobMatchAssessment.self,
        ATSCompatibilityAssessment.self,
        ATSCompatibilityScanRun.self,
        OfferComparisonWorksheet.self,
        OfferComparisonFactor.self,
        OfferComparisonValue.self,
        AIUsageRecord.self,
        AIModelRate.self,
        GoogleCalendarAccount.self,
        GoogleCalendarSubscription.self,
        GoogleCalendarImportRecord.self,
        GoogleCalendarInterviewLink.self,
        InterviewBriefSnapshot.self,
        NetworkImportBatch.self,
        ImportedNetworkConnection.self,
        CompanyAlias.self,
        DismissedAliasSuggestion.self,
        ReferralAttempt.self,
        WeeklyDigestSnapshot.self,
        WeeklyDigestInsight.self,
        WeeklyDigestActionItem.self
    ])
    return try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
}

private func discoveredJob(_ id: String = "fa6c100a", title: String = "Area Collections Manager") -> DiscoveredJob {
    DiscoveredJob(payload: DiscoveredPostingPayload(
        provider: .lever,
        boardKey: "lever:cred",
        postingID: id,
        url: "https://jobs.lever.co/cred/\(id)",
        title: title,
        locationText: "Bengaluru",
        descriptionText: String(repeating: "Own collections across regions. ", count: 400),
        postedAt: Date(timeIntervalSince1970: 1_787_543_704)
    ))
}

@MainActor
@Test func discoverySaveCreatesOneSavedApplicationWithFullDescription() throws {
    let container = try makeSharedContainer()
    let context = container.mainContext
    let company = CompanyProfile(name: "Prefr")
    company.jobBoardReference = JobBoardReference(provider: .lever, slug: "cred")
    company.isWatched = true
    context.insert(company)
    try context.save()
    let job = discoveredJob()

    let outcome = try DiscoverySaveService.save(job, companyID: company.id, in: context)

    guard case .created(let application) = outcome else {
        Issue.record("Expected created, got \(outcome)")
        return
    }
    #expect(application.status == .saved)
    #expect(application.discoverySourceKey == "lever:cred:fa6c100a")
    #expect(application.jobDescription == job.descriptionText.trimmingCharacters(in: .whitespacesAndNewlines))
    #expect((application.jobDescription?.count ?? 0) > 12_000)
    #expect(application.jobURL == job.url)
    #expect(application.role == "Area Collections Manager")
    #expect(application.companyName == "Prefr")
    #expect(application.company?.id == company.id)
    #expect(application.postedAt == job.postedAt)
    #expect(try context.fetchCount(FetchDescriptor<JobApplication>()) == 1)
    #expect(try context.fetchCount(FetchDescriptor<CompanyProfile>()) == 1)
}

@MainActor
@Test func discoverySaveTwiceReturnsTheSameApplication() throws {
    let container = try makeSharedContainer()
    let context = container.mainContext
    let job = discoveredJob()

    let first = try DiscoverySaveService.save(job, companyID: nil, in: context)
    let second = try DiscoverySaveService.save(job, companyID: nil, in: context)

    guard case .existing(let existing) = second else {
        Issue.record("Expected existing, got \(second)")
        return
    }
    #expect(existing.id == first.application.id)
    #expect(try context.fetchCount(FetchDescriptor<JobApplication>()) == 1)
}

@MainActor
@Test func discoverySaveReturnsDuplicateMatchWithoutCreating() throws {
    let container = try makeSharedContainer()
    let context = container.mainContext
    let manual = JobApplication(companyName: "Unknown Company", role: "Other Role", location: "", jobURL: "https://jobs.lever.co/cred/fa6c100a")
    context.insert(manual)
    try context.save()

    let outcome = try DiscoverySaveService.save(discoveredJob(), companyID: nil, in: context)

    guard case .possibleDuplicate(let match, let reason) = outcome else {
        Issue.record("Expected possibleDuplicate, got \(outcome)")
        return
    }
    #expect(match.id == manual.id)
    #expect(reason == "Exact URL match")
    #expect(try context.fetchCount(FetchDescriptor<JobApplication>()) == 1)

    let forced = try DiscoverySaveService.save(discoveredJob(), companyID: nil, in: context, allowPossibleDuplicate: true)
    guard case .created(let created) = forced else {
        Issue.record("Expected created, got \(forced)")
        return
    }
    #expect(created.discoverySourceKey == "lever:cred:fa6c100a")
    #expect(try context.fetchCount(FetchDescriptor<JobApplication>()) == 2)
}

@MainActor
@Test func discoverySaveOfAdzunaPostingKeepsSnippetAndRedirectURL() throws {
    let container = try makeSharedContainer()
    let context = container.mainContext
    let job = DiscoveredJob(payload: DiscoveredPostingPayload(
        provider: nil,
        origin: .search,
        sourceName: "Adzuna",
        attributionURL: "https://www.adzuna.co.uk",
        boardKey: "search:adzuna",
        postingID: "4012345678",
        url: "https://www.adzuna.in/land/ad/4012345678?se=abc",
        title: "Senior iOS Engineer",
        companyName: "Globex Payments",
        locationText: "Bengaluru, Karnataka",
        descriptionText: "We are looking for a Swift developer…",
        descriptionIsSnippet: true
    ))

    let outcome = try DiscoverySaveService.save(job, companyID: nil, in: context)

    guard case .created(let application) = outcome else {
        Issue.record("Expected created, got \(outcome)")
        return
    }
    #expect(application.jobURL == "https://www.adzuna.in/land/ad/4012345678?se=abc")
    #expect(application.jobDescription == "We are looking for a Swift developer…")
    #expect(application.companyName == "Globex Payments")
    #expect(application.discoverySourceKey == "search:adzuna:4012345678")
}

@MainActor
@Test func discoverySaveOfAlertPostingUsesOnlyKnownFields() throws {
    let container = try makeSharedContainer()
    let context = container.mainContext
    let job = DiscoveredJob(payload: PendingDiscoveryHint(
        source: "linkedin",
        postingID: "4011223344",
        url: "https://www.linkedin.com/jobs/view/4011223344/",
        title: "iOS Engineer",
        company: "Globex"
    ).discoveryPayload)

    let outcome = try DiscoverySaveService.save(job, companyID: nil, in: context)

    guard case .created(let application) = outcome else {
        Issue.record("Expected created, got \(outcome)")
        return
    }
    #expect(application.role == "iOS Engineer")
    #expect(application.companyName == "Globex")
    #expect(application.location.isEmpty)
    #expect(application.jobDescription == nil)
    #expect(application.jobURL == "https://www.linkedin.com/jobs/view/4011223344/")
    #expect(application.postedAt == nil)
    #expect(application.discoverySourceKey == "alert:linkedin:4011223344")
}

@Test func discoveryInboxHidesSavedKeysEvenWhenJobIsStillNew() {
    let saved = discoveredJob("saved-elsewhere", title: "Saved on another device")
    let visible = discoveredJob("fresh", title: "Fresh posting")
    visible.localScore = 40
    let better = discoveredJob("better", title: "Better posting")
    better.localScore = 90
    let dismissed = discoveredJob("dismissed")
    dismissed.state = .dismissed
    let filtered = discoveredJob("filtered")
    filtered.state = .filtered
    let closed = discoveredJob("closed")
    closed.closedAt = Date()
    let unwatched = DiscoveredJob(payload: DiscoveredPostingPayload(
        provider: .ashby,
        boardKey: "ashby:gone",
        postingID: "1",
        url: "https://jobs.ashbyhq.com/gone/1",
        title: "Unwatched board",
        descriptionText: ""
    ))

    let result = DiscoveryInbox.visibleJobs(
        [saved, visible, better, dismissed, filtered, closed, unwatched],
        savedSourceKeys: [saved.sourceKey],
        watchedBoardKeys: ["lever:cred"]
    )

    #expect(saved.state == .new)
    #expect(result.map(\.postingID) == ["better", "fresh"])
}
