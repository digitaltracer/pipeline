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

private final class CountingBoardClient: JobBoardClient, @unchecked Sendable {
    private let lock = NSLock()
    private var calls = 0
    var postings: [DiscoveredPostingPayload] = []

    var callCount: Int { lock.withLock { calls } }

    func fetchPostings(for reference: JobBoardReference) async throws -> JobBoardFetchResult {
        lock.withLock { calls += 1 }
        return JobBoardFetchResult(postings: postings, isComplete: true)
    }
}

private struct StaticSearchSource: DiscoverySearchSource {
    let id: String
    let displayName = "Static"
    let attributionURL = URL(string: "https://example.com")!
    let minimumInterval: TimeInterval = 0

    func fetch(profile: DiscoverySearchProfile, preferences: JobMatchPreferences, transport: @escaping JobBoardTransport) async throws -> DiscoverySearchResult {
        DiscoverySearchResult(postings: [
            DiscoveredPostingPayload(
                provider: nil, origin: .search, sourceName: displayName, boardKey: "search:\(id)", postingID: "1",
                url: "https://example.com/\(id)/1", title: "iOS Engineer", companyName: "Static \(id)", descriptionText: "Build apps."
            )
        ], isComplete: true)
    }
}

private let acme = JobBoardReference(provider: .lever, slug: "acme")

@MainActor
private final class RunnerHarness {
    let shared: ModelContainer
    let discovery: ModelContainer
    let client = CountingBoardClient()
    let suiteName = "DiscoveryRunnerTests.\(UUID().uuidString)"
    let defaults: UserDefaults
    let lockURL = FileManager.default.temporaryDirectory.appendingPathComponent("DiscoveryRunnerTests-\(UUID().uuidString).lock")
    var settings = DiscoverySettingsSnapshot(profile: DiscoverySearchProfile(targetTitles: ["iOS Engineer"]))
    var now = Date(timeIntervalSince1970: 1_790_000_000)
    var startCount = 0
    var additionalSourceRequests = 0

    init(watching: Bool = true) throws {
        shared = try makeSharedContainer()
        discovery = try DiscoveryContainer.makeModelContainer(inMemory: true)
        defaults = UserDefaults(suiteName: suiteName)!
        client.postings = [
            DiscoveredPostingPayload(provider: .lever, boardKey: acme.key, postingID: "a", url: "https://jobs.lever.co/acme/a", title: "iOS Engineer", descriptionText: "Build apps.")
        ]
        if watching {
            let company = CompanyProfile(name: "Acme")
            company.jobBoardReference = acme
            company.isWatched = true
            shared.mainContext.insert(company)
            try shared.mainContext.save()
        }
    }

    deinit {
        UserDefaults().removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: lockURL)
    }

    func run(force: Bool = false, onlyBoardKeys: Set<String>? = nil, additional: [any DiscoverySearchSource] = []) async -> DiscoveryRunOutcome {
        await DiscoveryRunner.run(
            sharedContext: shared.mainContext,
            discoveryContext: discovery.mainContext,
            settings: settings,
            force: force,
            onlyBoardKeys: onlyBoardKeys,
            additionalSearchSources: {
                self.additionalSourceRequests += 1
                return additional
            },
            now: now,
            clients: JobBoardClients(greenhouse: client, lever: client, ashby: client),
            searchTransport: { _ in throw JobBoardFetchError.invalidResponse },
            defaults: defaults,
            lockURL: lockURL,
            onStart: { self.startCount += 1 }
        )
    }

    func jobs() throws -> [DiscoveredJob] {
        try discovery.mainContext.fetch(FetchDescriptor<DiscoveredJob>(sortBy: [SortDescriptor(\.sourceKey)]))
    }
}

private func completedSummary(_ outcome: DiscoveryRunOutcome) -> (DiscoveryRunSummary, Bool)? {
    if case .completed(let summary, let isFullRun) = outcome {
        return (summary, isFullRun)
    }
    return nil
}

// MARK: - Runner

@MainActor
@Test func discoveryRunnerFullRunMatchesCoordinatorPath() async throws {
    let harness = try RunnerHarness()
    try PendingDiscoveryHintService.enqueue([
        PendingDiscoveryHint(source: "linkedin", postingID: "4011", url: "https://www.linkedin.com/jobs/view/4011/", title: "iOS Engineer", company: "Globex")
    ], in: harness.defaults)

    let outcome = await harness.run()

    let (summary, isFullRun) = try #require(completedSummary(outcome))
    #expect(isFullRun)
    #expect(summary.succeededBoardCount == 1)
    #expect(summary.newCount == 2)
    #expect(harness.startCount == 1)
    #expect(harness.client.callCount == 1)
    #expect(try harness.jobs().map(\.sourceKey) == ["alert:linkedin:4011", "lever:acme:a"])
    #expect(try harness.jobs().first { $0.boardKey == acme.key }?.companyName == "Acme")
    #expect(DiscoverySharedState.lastRunAt(in: harness.defaults) == harness.now)
    #expect(DiscoverySharedState.storeRevision(in: harness.defaults) != nil)
    #expect(PendingDiscoveryHintService.loadAll(in: harness.defaults).isEmpty)
}

@MainActor
@Test func discoveryRunnerSkipsWhenNotDueAndImportsHintsOnly() async throws {
    let harness = try RunnerHarness()
    let lastRun = harness.now.addingTimeInterval(-3_600)
    DiscoverySharedState.recordRun(at: lastRun, in: harness.defaults)

    let notDue = await harness.run()
    guard case .notDue = notDue else {
        Issue.record("Expected notDue, got \(notDue)")
        return
    }
    #expect(harness.startCount == 0)

    try PendingDiscoveryHintService.enqueue([
        PendingDiscoveryHint(source: "naukri", postingID: "250926001234", url: "https://www.naukri.com/job-listings-ios-250926001234")
    ], in: harness.defaults)
    let importOnly = await harness.run(additional: [StaticSearchSource(id: "keyed")])

    let (_, isFullRun) = try #require(completedSummary(importOnly))
    #expect(!isFullRun)
    #expect(harness.client.callCount == 0)
    #expect(harness.additionalSourceRequests == 0)
    #expect(DiscoverySharedState.lastRunAt(in: harness.defaults) == lastRun)
    #expect(try harness.jobs().map(\.sourceKey) == ["alert:naukri:250926001234"])
}

@MainActor
@Test func discoveryRunnerReportsNothingToCheck() async throws {
    let harness = try RunnerHarness(watching: false)

    let outcome = await harness.run()

    guard case .nothingToCheck = outcome else {
        Issue.record("Expected nothingToCheck, got \(outcome)")
        return
    }
    #expect(harness.startCount == 0)
    #expect(DiscoverySharedState.lastRunAt(in: harness.defaults) == nil)
}

@MainActor
@Test func discoveryRunnerSkipsWhileAnotherProcessHoldsTheLock() async throws {
    let harness = try RunnerHarness()
    try PendingDiscoveryHintService.enqueue([
        PendingDiscoveryHint(source: "linkedin", postingID: "1", url: "https://www.linkedin.com/jobs/view/1/")
    ], in: harness.defaults)
    let otherProcess = try #require(DiscoveryRunLock.acquire(at: harness.lockURL))

    let outcome = await harness.run(force: true)

    guard case .locked = outcome else {
        Issue.record("Expected locked, got \(outcome)")
        return
    }
    #expect(harness.startCount == 0)
    #expect(harness.client.callCount == 0)
    #expect(PendingDiscoveryHintService.loadAll(in: harness.defaults).count == 1)

    otherProcess.release()
    let after = await harness.run(force: true)
    #expect(completedSummary(after) != nil)
    // The lock is released again once the run ends.
    #expect(DiscoveryRunLock.acquire(at: harness.lockURL) != nil)
}

@MainActor
@Test func discoveryRunnerRunsKeylessSourcesFromSnapshotPlusAppSources() async throws {
    let harness = try RunnerHarness(watching: false)
    harness.settings.remotiveEnabled = true

    let outcome = await harness.run(additional: [StaticSearchSource(id: "keyed")])

    let (summary, _) = try #require(completedSummary(outcome))
    #expect(harness.additionalSourceRequests == 1)
    // Remotive fails against the stub transport; the app-supplied source still runs.
    #expect(summary.searchSourceErrors["remotive"] != nil)
    #expect(summary.fetchedSearchSourceIDs == ["keyed"])
    #expect(DiscoverySearchSources.lastFetchDates(in: harness.defaults)["keyed"] == harness.now)
    #expect(DiscoverySharedState.lastRunAt(in: harness.defaults) == harness.now)
    #expect(try harness.jobs().map(\.sourceKey) == ["search:keyed:1"])
}

@MainActor
@Test func discoveryRunnerForcedBoardRunDoesNotStartThrottleOrRunSources() async throws {
    let harness = try RunnerHarness()
    harness.settings.remotiveEnabled = true

    let outcome = await harness.run(force: true, onlyBoardKeys: [acme.key], additional: [StaticSearchSource(id: "keyed")])

    let (summary, isFullRun) = try #require(completedSummary(outcome))
    #expect(isFullRun)
    #expect(summary.succeededBoardCount == 1)
    #expect(summary.fetchedSearchSourceIDs.isEmpty)
    #expect(harness.additionalSourceRequests == 0)
    #expect(DiscoverySharedState.lastRunAt(in: harness.defaults) == nil)
}

// MARK: - Settings snapshot

@Test func discoverySettingsSnapshotRoundTripsAndListsOnlyKeylessSources() throws {
    let snapshot = DiscoverySettingsSnapshot(
        profile: DiscoverySearchProfile(targetTitles: ["iOS Engineer"], maxPostingAgeDays: 14),
        preferences: JobMatchPreferences(preferredCurrency: .inr, preferredSalaryMin: 2_000_000, allowedWorkModes: [.remote], preferredLocations: ["Pune"]),
        remotiveEnabled: true,
        remoteOKEnabled: true,
        hackerNewsEnabled: true,
        adzunaEnabled: true,
        adzunaCountry: "in"
    )

    let decoded = try JSONDecoder().decode(DiscoverySettingsSnapshot.self, from: JSONEncoder().encode(snapshot))

    #expect(decoded == snapshot)
    #expect(decoded.version == DiscoverySettingsSnapshot.currentVersion)
    #expect(snapshot.keylessSearchSources().map(\.id) == ["remotive", "remoteok", "hn"])
}

@Test func discoverySettingsSnapshotToleratesMissingAndUnknownKeys() throws {
    let json = """
    {
      "profile": {"targetTitles": ["Android Engineer"], "futureField": 3},
      "preferences": {"preferredCurrency": "XYZ", "preferredLocations": ["Bengaluru"], "newPreference": true},
      "hackerNewsEnabled": true,
      "someFutureToggle": true
    }
    """

    let snapshot = try JSONDecoder().decode(DiscoverySettingsSnapshot.self, from: Data(json.utf8))

    #expect(snapshot.version == DiscoverySettingsSnapshot.currentVersion)
    #expect(snapshot.profile.targetTitles == ["Android Engineer"])
    #expect(snapshot.preferences.preferredCurrency == .usd)
    #expect(snapshot.preferences.preferredLocations == ["Bengaluru"])
    #expect(snapshot.preferences.allowedWorkModes == JobMatchWorkMode.allCases)
    #expect(snapshot.hackerNewsEnabled)
    #expect(!snapshot.remotiveEnabled)
    #expect(snapshot.adzunaCountry == nil)

    let empty = try JSONDecoder().decode(DiscoverySettingsSnapshot.self, from: Data("{}".utf8))
    #expect(empty == DiscoverySettingsSnapshot())
}

@Test func discoverySettingsSnapshotSavesToSharedDefaults() throws {
    let suiteName = "DiscoverySettingsSnapshotTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }
    #expect(DiscoverySettingsSnapshot.load(from: defaults) == nil)

    let snapshot = DiscoverySettingsSnapshot(remoteOKEnabled: true)
    snapshot.save(to: defaults)

    #expect(DiscoverySettingsSnapshot.load(from: defaults) == snapshot)
    #expect(!Constants.Sync.syncableUserDefaultsKeys.contains(Constants.UserDefaultsKeys.discoverySettingsSnapshot))
    #expect(!Constants.Sync.syncableUserDefaultsKeys.contains(Constants.UserDefaultsKeys.discoveryStoreRevision))
}

// MARK: - Shared throttle

@Test func discoverySharedStateMigratesThrottleOnceAndKeepsSharedValues() throws {
    let standardName = "DiscoveryMigrationStandard.\(UUID().uuidString)"
    let sharedName = "DiscoveryMigrationShared.\(UUID().uuidString)"
    let standard = try #require(UserDefaults(suiteName: standardName))
    let shared = try #require(UserDefaults(suiteName: sharedName))
    defer {
        standard.removePersistentDomain(forName: standardName)
        shared.removePersistentDomain(forName: sharedName)
    }
    let legacyRun = Date(timeIntervalSince1970: 1_789_000_000)
    let sharedFetches = ["remotive": Date(timeIntervalSince1970: 1_789_500_000)]
    standard.set(legacyRun, forKey: Constants.UserDefaultsKeys.discoveryLastRunAt)
    standard.set(["remotive": Date(timeIntervalSince1970: 1_788_000_000)], forKey: Constants.UserDefaultsKeys.discoverySearchSourceLastFetchAt)
    shared.set(sharedFetches, forKey: Constants.UserDefaultsKeys.discoverySearchSourceLastFetchAt)

    DiscoverySharedState.migrateLegacyValues(from: standard, to: shared)

    #expect(DiscoverySharedState.lastRunAt(in: shared) == legacyRun)
    #expect(DiscoverySearchSources.lastFetchDates(in: shared) == sharedFetches)
    #expect(standard.object(forKey: Constants.UserDefaultsKeys.discoveryLastRunAt) == nil)
    #expect(standard.object(forKey: Constants.UserDefaultsKeys.discoverySearchSourceLastFetchAt) == nil)

    let laterRun = legacyRun.addingTimeInterval(86_400)
    DiscoverySharedState.recordRun(at: laterRun, in: shared)
    DiscoverySharedState.migrateLegacyValues(from: standard, to: shared)
    #expect(DiscoverySharedState.lastRunAt(in: shared) == laterRun)
}

// MARK: - Lock

@Test func discoveryRunLockAllowsOneHolderAndReleases() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("DiscoveryRunLockTests-\(UUID().uuidString).lock")
    defer { try? FileManager.default.removeItem(at: url) }

    let first = try #require(DiscoveryRunLock.acquire(at: url))
    #expect(DiscoveryRunLock.acquire(at: url) == nil)

    first.release()
    var second = DiscoveryRunLock.acquire(at: url)
    #expect(second != nil)
    #expect(DiscoveryRunLock.acquire(at: url) == nil)

    // Dropping the holder releases it too.
    second = nil
    #expect(DiscoveryRunLock.acquire(at: url) != nil)
}
