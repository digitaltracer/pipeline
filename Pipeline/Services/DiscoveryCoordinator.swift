import Foundation
import Observation
import SwiftData
import PipelineKit

@MainActor
@Observable
final class DiscoveryCoordinator {
    static let shared = DiscoveryCoordinator()

    private(set) var isRunning = false
    private(set) var lastSummary: DiscoveryRunSummary?
    private(set) var lastRunAt: Date?
    private(set) var containerErrorMessage: String?
    private(set) var newPostingCount = 0
    /// Bumped whenever discovered postings or the watchlist change, so views know to refetch.
    private(set) var inboxRevision = 0

    static let suggestionInterval: TimeInterval = 7 * 24 * 60 * 60

    /// Device-local and off by default: only the opted-in device spends web searches on suggestions.
    var suggestionsEnabled: Bool {
        didSet {
            UserDefaults.standard.set(suggestionsEnabled, forKey: Constants.UserDefaultsKeys.companySuggestionsEnabled)
        }
    }
    private(set) var isSuggesting = false
    private(set) var suggestions: [CompanySuggestion] = []
    private(set) var suggestionMessage: String?
    private(set) var suggestionsLastRunAt: Date?

    @ObservationIgnored private var container: ModelContainer?
    /// Kept for one reopen so postings a view still holds keep a live context until it reloads.
    @ObservationIgnored private var previousContainer: ModelContainer?
    /// The discovery-store revision this app last read; a different shared value means another process wrote it.
    @ObservationIgnored private var knownStoreRevision: String?
    @ObservationIgnored private let clients = JobBoardClients()

    private init() {
        let defaults = UserDefaults.standard
        DiscoverySharedState.migrateLegacyValues()
        lastRunAt = DiscoverySharedState.lastRunAt()
        knownStoreRevision = DiscoverySharedState.storeRevision()
        suggestionsEnabled = defaults.bool(forKey: Constants.UserDefaultsKeys.companySuggestionsEnabled)
        suggestionsLastRunAt = defaults.object(forKey: Constants.UserDefaultsKeys.companySuggestionsLastRunAt) as? Date
        if let data = defaults.data(forKey: Constants.UserDefaultsKeys.companySuggestionsPending),
           let pending = try? JSONDecoder().decode([CompanySuggestion].self, from: data) {
            suggestions = pending
        }
    }

    /// Opens the on-device discovery store once; returns nil and records the reason if it can't be opened.
    func openContainerIfNeeded() -> ModelContainer? {
        if let container {
            return container
        }

        do {
            #if DEBUG
            // The tour gets a throwaway store with sample postings instead of the device's own.
            if UITestSupport.usesIsolatedStore {
                let opened = try DiscoveryContainer.makeModelContainer(inMemory: true)
                UITestSupport.seedDiscovery(in: opened.mainContext)
                container = opened
                containerErrorMessage = nil
                return opened
            }
            #endif
            let opened = try DiscoveryContainer.makeModelContainer()
            container = opened
            containerErrorMessage = nil
            return opened
        } catch {
            print("Discovery store failed to open: \(error)")
            containerErrorMessage = error.localizedDescription
            return nil
        }
    }

    /// `onlyBoardKeys` limits a forced run to newly watched boards without resetting the throttle.
    /// Queued job-alert hints are imported on every call, even when a full run isn't due.
    func runIfDue(
        sharedContext: ModelContext,
        settingsViewModel: SettingsViewModel,
        force: Bool = false,
        onlyBoardKeys: Set<String>? = nil,
        now: Date = Date()
    ) async {
        guard !isRunning else { return }
        refreshAfterExternalChanges(sharedContext: sharedContext)
        guard let container = openContainerIfNeeded() else { return }
        defer { isRunning = false }

        let outcome = await DiscoveryRunner.run(
            sharedContext: sharedContext,
            discoveryContext: container.mainContext,
            settings: settingsViewModel.discoverySettingsSnapshot,
            force: force,
            onlyBoardKeys: onlyBoardKeys,
            additionalSearchSources: { settingsViewModel.adzunaSearchSource.map { [$0] } ?? [] },
            now: now,
            clients: clients,
            onStart: { self.isRunning = true }
        )

        switch outcome {
        case .notDue, .locked, .failed:
            return
        case .nothingToCheck:
            // With nothing to check, only look for suggestions.
            if onlyBoardKeys == nil {
                await suggestCompaniesIfDue(sharedContext: sharedContext, settingsViewModel: settingsViewModel)
            }
        case .completed(let summary, let isFullRun):
            knownStoreRevision = DiscoverySharedState.storeRevision()
            lastRunAt = DiscoverySharedState.lastRunAt()
            // An import-only pass keeps the last full run's status unless it failed to save.
            if isFullRun || summary.saveErrorMessage != nil {
                lastSummary = summary
            }
            inboxRevision += 1
            _ = reloadInbox(sharedContext: sharedContext)

            if isFullRun, onlyBoardKeys == nil {
                Task {
                    await suggestCompaniesIfDue(sharedContext: sharedContext, settingsViewModel: settingsViewModel)
                }
            }
        }
    }

    /// Rows another process wrote may be stale in the open context, so the store is reopened and the inbox refetched.
    private func refreshAfterExternalChanges(sharedContext: ModelContext) {
        lastRunAt = DiscoverySharedState.lastRunAt()
        let revision = DiscoverySharedState.storeRevision()
        guard revision != knownStoreRevision else { return }
        knownStoreRevision = revision
        guard let container else { return }

        previousContainer = container
        self.container = nil
        inboxRevision += 1
        _ = reloadInbox(sharedContext: sharedContext)
    }

    // MARK: - Company suggestions

    func isSuggestionRunDue(now: Date = Date()) -> Bool {
        guard let suggestionsLastRunAt else { return true }
        return now.timeIntervalSince(suggestionsLastRunAt) >= Self.suggestionInterval
    }

    /// Weekly after discovery runs when this device is opted in, or immediately when forced from the watchlist.
    func suggestCompaniesIfDue(
        sharedContext: ModelContext,
        settingsViewModel: SettingsViewModel,
        force: Bool = false,
        now: Date = Date()
    ) async {
        guard !isSuggesting, force || (suggestionsEnabled && isSuggestionRunDue(now: now)) else { return }

        var (provider, model) = settingsViewModel.aiModel(for: .companySuggestions)
        guard !model.isEmpty else {
            suggestionMessage = "Choose a web research model in Settings › AI providers to get company suggestions."
            return
        }

        let watchedKeys = Set(((try? DiscoveryRunner.watchedBoards(in: sharedContext)) ?? []).map(\.reference.key))
        let excluded = watchedKeys
            .union(rejectedSuggestionKeys)
            .union(suggestions.map(\.id))

        isSuggesting = true
        defer { isSuggesting = false }
        let startedAt = Date()

        do {
            let result = try await settingsViewModel.withAI(for: .companySuggestions) { route in
                (provider, model) = (route.provider, route.model)
                return try await CompanySuggestionService.run(
                    provider: route.provider,
                    apiKey: route.apiKey,
                    model: route.model,
                    profile: settingsViewModel.discoverySearchProfile,
                    preferences: settingsViewModel.jobMatchPreferences,
                    excludedBoardKeys: excluded
                )
            }
            recordSuggestionUsage(provider: provider, model: model, usage: result.usage, status: .succeeded, startedAt: startedAt, note: result.usageNote, in: sharedContext)

            suggestions += result.suggestions
            persistSuggestions()
            suggestionsLastRunAt = now
            UserDefaults.standard.set(now, forKey: Constants.UserDefaultsKeys.companySuggestionsLastRunAt)
            suggestionMessage = Self.suggestionMessage(for: result, provider: provider)
        } catch let error as CompanySuggestionError {
            suggestionMessage = error.localizedDescription
        } catch let keyError as SettingsViewModel.APIKeyValidationError {
            suggestionMessage = keyError.localizedDescription
        } catch {
            recordSuggestionUsage(provider: provider, model: model, usage: nil, status: .failed, startedAt: startedAt, note: error.localizedDescription, in: sharedContext)
            suggestionMessage = "Company suggestions failed: \(error.localizedDescription)"
        }
    }

    func rejectSuggestion(_ suggestion: CompanySuggestion) {
        var rejected = rejectedSuggestionKeys
        rejected.insert(suggestion.id)
        UserDefaults.standard.set(Array(rejected).sorted(), forKey: Constants.UserDefaultsKeys.companySuggestionsRejectedBoardKeys)
        removeSuggestion(boardKey: suggestion.id)
    }

    func removeSuggestion(boardKey: String) {
        guard suggestions.contains(where: { $0.id == boardKey }) else { return }
        suggestions.removeAll { $0.id == boardKey }
        persistSuggestions()
    }

    private var rejectedSuggestionKeys: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: Constants.UserDefaultsKeys.companySuggestionsRejectedBoardKeys) ?? [])
    }

    private func persistSuggestions() {
        let data = try? JSONEncoder().encode(suggestions)
        UserDefaults.standard.set(data, forKey: Constants.UserDefaultsKeys.companySuggestionsPending)
    }

    private static func suggestionMessage(for result: CompanySuggestionRunResult, provider: AIProvider) -> String {
        let searches = "\(result.searchesUsed) web search\(result.searchesUsed == 1 ? "" : "es")"
        if result.foundNoBoardLinks {
            return "\(provider.rawValue) returned no job-board links in \(searches), so company suggestions aren't supported with \(provider.rawValue) right now. Try another AI provider."
        }
        if result.suggestions.isEmpty {
            return "No new companies found in \(searches)."
        }
        let count = result.suggestions.count
        return "Found \(count) new compan\(count == 1 ? "y" : "ies") in \(searches)."
    }

    private func recordSuggestionUsage(
        provider: AIProvider,
        model: String,
        usage: AIUsageMetrics?,
        status: AIUsageRequestStatus,
        startedAt: Date,
        note: String,
        in sharedContext: ModelContext
    ) {
        _ = try? AIUsageLedgerService.record(
            feature: .companySuggestions,
            provider: provider,
            model: model,
            usage: usage,
            status: status,
            startedAt: startedAt,
            finishedAt: Date(),
            errorMessage: note,
            in: sharedContext
        )
    }

    // MARK: - Inbox

    /// Fetches the visible inbox and updates the sidebar count.
    func reloadInbox(sharedContext: ModelContext) -> [DiscoveredJob] {
        guard let container = openContainerIfNeeded() else {
            newPostingCount = 0
            return []
        }

        let newRawValue = DiscoveredJobState.new.rawValue
        let descriptor = FetchDescriptor<DiscoveredJob>(
            predicate: #Predicate { $0.stateRawValue == newRawValue && $0.closedAt == nil }
        )
        let candidates = (try? container.mainContext.fetch(descriptor)) ?? []
        let watchedKeys = Set(((try? DiscoveryRunner.watchedBoards(in: sharedContext)) ?? []).map(\.reference.key))
        let jobs = DiscoveryInbox.visibleJobs(
            candidates,
            savedSourceKeys: DiscoveryRunner.savedSourceKeys(in: sharedContext),
            savedCanonicalURLs: DiscoveryRunner.savedCanonicalURLs(in: sharedContext),
            watchedBoardKeys: watchedKeys
        )
        newPostingCount = jobs.count
        return jobs
    }

    func dismiss(_ job: DiscoveredJob) {
        job.state = .dismissed
        saveDiscoveryChanges(of: job)
    }

    /// Call only after the application has been persisted.
    func markSaved(_ job: DiscoveredJob, applicationID: UUID) {
        job.state = .saved
        job.savedApplicationID = applicationID
        saveDiscoveryChanges(of: job)
    }

    func scanStatesByBoardKey() -> [String: DiscoveryBoardScanState] {
        guard let container = openContainerIfNeeded() else { return [:] }
        let states = (try? container.mainContext.fetch(FetchDescriptor<DiscoveryBoardScanState>())) ?? []
        return Dictionary(states.map { ($0.boardKey, $0) }, uniquingKeysWith: { first, _ in first })
    }

    // MARK: - Watchlist

    func validate(_ reference: JobBoardReference) async throws -> JobBoardValidation {
        try await JobBoardValidator(clients: clients).validate(reference)
    }

    /// Links the board to an existing company with the same normalized name, or creates one.
    @discardableResult
    func watch(_ reference: JobBoardReference, companyName: String, sharedContext: ModelContext) throws -> CompanyProfile {
        let name = companyName.trimmingCharacters(in: .whitespacesAndNewlines)
        let company: CompanyProfile
        if let existing = try CompanyLinkingService.company(named: name, in: sharedContext) {
            company = existing
        } else {
            company = CompanyProfile(name: name)
            sharedContext.insert(company)
        }

        company.jobBoardReference = reference
        company.isWatched = true
        try sharedContext.save()
        inboxRevision += 1
        return company
    }

    func unwatch(_ company: CompanyProfile, sharedContext: ModelContext) throws {
        company.isWatched = false
        company.updateTimestamp()
        try sharedContext.save()

        if let container = openContainerIfNeeded() {
            let remaining = Set(try DiscoveryRunner.watchedBoards(in: sharedContext).map(\.reference.key))
            try DiscoveryService.pruneUnwatchedBoards(keeping: remaining, in: container.mainContext, allowingEmptyWatchlist: true)
        }
        inboxRevision += 1
        _ = reloadInbox(sharedContext: sharedContext)
    }

    // MARK: - Saving

    /// Saves the posting's own context, which may be the one from before a reopen.
    private func saveDiscoveryChanges(of job: DiscoveredJob) {
        guard let context = job.modelContext ?? container?.mainContext else { return }
        do {
            try context.save()
        } catch {
            print("Discovery save failed: \(error)")
        }
        inboxRevision += 1
    }
}
