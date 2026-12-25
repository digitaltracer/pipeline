import SwiftUI
import SwiftData
import PipelineKit

struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \JobApplication.updatedAt, order: .reverse) private var applications: [JobApplication]
    @Query(sort: \Contact.updatedAt, order: .reverse) private var contacts: [Contact]
    @Query(sort: \ResumeMasterRevision.createdAt, order: .reverse) private var resumeRevisions: [ResumeMasterRevision]
    @Query(sort: \WeeklyDigestSnapshot.weekStart, order: .reverse) private var weeklyDigests: [WeeklyDigestSnapshot]
    @State private var selectedDestination: MainDestination = .today
    @State private var pipelineFilter: PipelineFilter = .all
    @State private var pipelineList = ApplicationListViewModel()
    @State private var openMenu: PipelineMenu?
    @State private var showsPipelineSearch = false
    @FocusState private var isPipelineSearchFocused: Bool
    @State private var insightsTab: InsightsTab = .search
    /// Bumped when a section is tapped again, which resets that section's navigation stack.
    @State private var sectionResets: [AppSection: Int] = [:]
    @State private var isToolkitHubVisible = true
    @State private var selectedApplication: JobApplication?
    /// The iPhone tab whose stack shows `selectedApplication`; nil means the current tab.
    @State private var applicationSection: AppSection?
    @State private var selectedContact: Contact?
    @State private var showingAddApplication = false
    @State private var showingAddContact = false
    @State private var showingSettings = false
    @State private var settingsEntryPoint: SettingsEntryPoint = .root
    @State private var settingsSheetPane: SettingsPane?
    @State private var searchText = ""
    @State private var pendingNotificationOpenRequest: NotificationOpenRequest?
    @State private var importReview: ImportReviewRequest?
    @Bindable var settingsViewModel: SettingsViewModel
    @Bindable var onboardingStore: OnboardingStore
    @Environment(AppLockCoordinator.self) private var appLockCoordinator

    private let weeklyDigestService = WeeklyDigestService()
    private let interviewLearningBuilder = InterviewLearningContextBuilder()

    private var filteredApplications: [JobApplication] {
        pipelineList.filterApplications(
            applications,
            currentResumeRevisionID: currentResumeRevision?.id,
            matchPreferences: settingsViewModel.jobMatchPreferences,
            includeInAllApplications: settingsViewModel.shouldIncludeInAllApplications
        )
    }

    private var filteredContactRows: [ContactRow] {
        let source: [Contact]
        if searchText.isEmpty {
            source = contacts
        } else {
            source = contacts.filter { contact in
                contact.fullName.localizedCaseInsensitiveContains(searchText) ||
                (contact.companyName?.localizedCaseInsensitiveContains(searchText) ?? false) ||
                (contact.email?.localizedCaseInsensitiveContains(searchText) ?? false)
            }
        }
        return source.map(ContactsListViewModel.buildRow(from:))
    }

    private var currentResumeRevision: ResumeMasterRevision? {
        resumeRevisions.first(where: \.isCurrent) ?? resumeRevisions.first
    }

    private var applyQueueNotificationToken: String {
        let applicationToken = applications.map { application in
            "\(application.id.uuidString)-\(application.updatedAt.timeIntervalSinceReferenceDate)"
        }.joined(separator: "|")

        return [
            "\(settingsViewModel.notificationsEnabled)",
            "\(settingsViewModel.applyQueueDailyTarget)",
            "\(settingsViewModel.applyQueueNotificationHour)",
            "\(settingsViewModel.applyQueueNotificationMinute)",
            currentResumeRevision?.id.uuidString ?? "none",
            settingsViewModel.jobMatchPreferences.fingerprint,
            applicationToken
        ].joined(separator: "|")
    }

    /// Changes when a job, its score, the resume or the match preferences could leave something to score.
    private var matchScoringToken: String {
        let applicationToken = applications.map { application in
            let assessmentUpdatedAt = application.matchAssessment?.updatedAt.timeIntervalSinceReferenceDate ?? 0
            return "\(application.id.uuidString)-\(application.updatedAt.timeIntervalSinceReferenceDate)-\(assessmentUpdatedAt)"
        }.joined(separator: "|")
        return "\(currentResumeRevision?.id.uuidString ?? "none")|\(settingsViewModel.jobMatchPreferences.fingerprint)|\(applicationToken)"
    }

    var body: some View {
        ZStack {
            platformContent
                .allowsHitTesting(!onboardingStore.isPresentingIntro)
                .accessibilityHidden(onboardingStore.isPresentingIntro)

            if onboardingStore.isPresentingIntro {
                OnboardingFlowView(onAction: handleOnboardingAction, onComplete: { onboardingStore.completeIntro() })
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.35), value: onboardingStore.isPresentingIntro)
        .onAppear {
            onboardingStore.presentIntroIfNeeded()
            presentPendingJobImportIfNeeded()
            presentPendingPipelineImportsIfNeeded()
        }
        .onChange(of: showingSettings) { _, isShowing in
            if !isShowing {
                settingsEntryPoint = .root
            }
        }
        .onChange(of: searchText) { _, text in pipelineList.searchText = text }
        .onChange(of: selectedDestination) { _, destination in
            if let filter = destination.applicationFilter {
                pipelineFilter = filter
                pipelineList.selectedFilter = filter
            }
            if case .insights(let tab) = destination { insightsTab = tab }
        }
        .onReceive(NotificationCenter.default.publisher(for: .pipelinePendingJobImportDidChange)) { _ in
            PendingJobImportService.claimUnpresented()
            selectedDestination = .applications(.all)
            showingAddApplication = true
        }
        .sheet(item: $importReview) { request in
            ImportReviewView(request: request, colorScheme: settingsViewModel.getColorScheme())
        }
        .onReceive(NotificationCenter.default.publisher(for: .waitingJobsAreDue)) { _ in
            Task {
                #if os(iOS)
                await saveSharedJobs()
                #endif
                await Self.matchScoring.request { await scoreUnscoredApplications() }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .pipelineImportsDidChange)) { _ in
            _ = PipelineImportCoordinator.claimUnpresented()
            ImportReviewPresenter.shared.openWaitingImports()
        }
        .onChange(of: ImportReviewPresenter.shared.queued?.id) { _, _ in presentQueuedImportReview() }
        .onChange(of: appLockCoordinator.shouldObscureContent) { _, _ in presentQueuedImportReview() }
    }

    @ViewBuilder
    private var platformContent: some View {
        #if os(macOS)
        MainView(
            selectedDestination: $selectedDestination,
            selectedApplication: $selectedApplication,
            selectedContact: $selectedContact,
            showingAddApplication: $showingAddApplication,
            showingAddContact: $showingAddContact,
            showingSettings: $showingSettings,
            settingsEntryPoint: $settingsEntryPoint,
            searchText: $searchText,
            settingsViewModel: settingsViewModel,
            onboardingStore: onboardingStore,
            onboardingProgress: onboardingProgress,
            onOnboardingAction: handleOnboardingAction,
            pendingNotificationOpenRequest: pendingNotificationOpenRequest,
            onHandledNotificationOpenRequest: {
                pendingNotificationOpenRequest = nil
            }
        )
        .preferredColorScheme(settingsViewModel.getColorScheme())
        .appWindowBackground()
        .focusedSceneValue(\.newApplicationAction, newApplicationAction)
        .focusedSceneValue(\.pasteImportAction, pasteImportAction)
        .id("\(settingsViewModel.darkThemeStyle.rawValue)-\(settingsViewModel.lightThemeStyle.rawValue)")
        // Redacts the app switcher snapshot; kept below the launch tasks because iOS renders its content twice.
        .privacySensitive()
        .task {
            prewarmJSONEditorIfNeeded()
            await configureNotificationRouting()
            await refreshAppState()
        }
        .task(id: applyQueueNotificationToken) {
            await syncApplyQueueReminder()
        }
        .task(id: matchScoringToken) {
            await Self.matchScoring.request { await scoreUnscoredApplications() }
        }
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active else { return }
            Task {
                await refreshAppState()
            }
            // Picks up a job whose first score got no answer.
            Task { await Self.matchScoring.request { await scoreUnscoredApplications() } }
        }
        #else
        GeometryReader { proxy in
            let bottomInset = proxy.safeAreaInsets.bottom
            TabView(selection: sectionBinding) {
                ForEach(AppSection.allCases) { section in
                    sectionRoot(section)
                        .modifier(ZoomScope())
                        .id(sectionResets[section, default: 0])
                        .toolbar(.hidden, for: .tabBar)
                        .tag(section)
                }
            }
            .environment(\.dockClearance, 62 + 22 + 12 - bottomInset)
            .overlay(alignment: .top) {
                // Screens without a navigation bar keep scrolled content out from under the status bar.
                if selectedDestination == .today || selectedDestination.applicationFilter != nil
                    || selectedDestination == .discover || selectedDestination.section == .insights
                    || selectedDestination.section == .toolkit {
                    DesignSystem.Colors.ground
                        .frame(height: proxy.safeAreaInsets.top)
                        .offset(y: -proxy.safeAreaInsets.top)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .bottom) {
                if !isShowingApplication {
                PhoneDock(
                    selection: sectionBinding,
                    badges: [.discover: DiscoveryCoordinator.shared.newPostingCount],
                    onReselect: { section in
                        if section == .toolkit { selectedDestination = .toolkit }
                        if applicationSection == section { selectedApplication = nil }
                        sectionResets[section, default: 0] += 1
                    }
                ) {
                    showingAddApplication = true
                }
                .padding(.horizontal, DesignSystem.Spacing.margin)
                .padding(.bottom, max(0, 22 - bottomInset))
                .offset(y: max(0, bottomInset - 22))
                .transition(.opacity)
                }
            }
        }
        .onChange(of: selectedApplication) { _, application in
            applicationSection = application == nil ? nil : selectedDestination.section
        }
        .sheet(isPresented: $showingAddApplication) {
            AddApplicationView(
                settingsViewModel: settingsViewModel,
                onOpenSettings: {
                    showingAddApplication = false
                    Task {
                        try? await Task.sleep(for: .milliseconds(250))
                        openSettings(.aiProvider)
                    }
                },
                onReplayOnboarding: {
                    onboardingStore.presentIntro(force: true)
                }
            )
        }
        .sheet(isPresented: $showingAddContact) {
            ContactEditorView()
        }
        #if os(iOS)
        .sheet(item: $settingsSheetPane) { pane in
            SettingsPaneSheet(
                pane: pane,
                viewModel: settingsViewModel,
                onReplayOnboarding: { onboardingStore.presentIntro(force: true) },
                onboardingGuidanceMuted: Binding(
                    get: { onboardingStore.guidanceMuted },
                    set: { onboardingStore.guidanceMuted = $0 }
                )
            )
        }
        #endif
        .preferredColorScheme(settingsViewModel.getColorScheme())
        .id("\(settingsViewModel.darkThemeStyle.rawValue)-\(settingsViewModel.lightThemeStyle.rawValue)")
        // Redacts the app switcher snapshot; kept below the launch tasks because iOS renders its content twice.
        .privacySensitive()
        .task {
            prewarmJSONEditorIfNeeded()
            await configureNotificationRouting()
            await refreshAppState()
        }
        .task { await saveSharedJobs() }
        .onChange(of: settingsViewModel.sharePanelSettings, initial: true) { _, settings in
            SharedJobCoordinator.shareSettings(settings)
        }
        .onChange(of: appLockCoordinator.shouldObscureContent) { _, isLocked in
            if !isLocked { Task { await saveSharedJobs() } }
        }
        .task(id: applyQueueNotificationToken) {
            await syncApplyQueueReminder()
        }
        .task(id: matchScoringToken) {
            await Self.matchScoring.request { await scoreUnscoredApplications() }
        }
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active else { return }
            Task {
                await refreshAppState()
            }
            Task { await saveSharedJobs() }
            // Picks up a job whose first score got no answer.
            Task { await Self.matchScoring.request { await scoreUnscoredApplications() } }
        }
        #endif
    }

    /// ⌘N on Mac: unavailable while locked, during the tour, or with a sheet already up.
    private var newApplicationAction: NewApplicationAction? {
        guard !appLockCoordinator.shouldObscureContent,
              !onboardingStore.isPresentingIntro,
              !showingAddApplication, !showingAddContact, !showingSettings, settingsSheetPane == nil else { return nil }
        return NewApplicationAction {
            showingAddApplication = true
        }
    }

    #if os(macOS)
    /// ⇧⌘V on Mac: unavailable while locked, during the tour, or with the review screen already up.
    private var pasteImportAction: PasteImportAction? {
        guard !appLockCoordinator.shouldObscureContent, !onboardingStore.isPresentingIntro, importReview == nil else { return nil }
        return PasteImportAction { PasteImport.openClipboard() }
    }
    #endif

    #if os(iOS)
    private var sectionBinding: Binding<AppSection> {
        Binding(
            get: { selectedDestination.section },
            set: { section in
                switch section {
                case .today: selectedDestination = .today
                case .pipeline: selectedDestination = .applications(pipelineFilter)
                case .discover: selectedDestination = .discover
                case .insights: selectedDestination = .insights(insightsTab)
                case .toolkit: selectedDestination = .toolkit
                }
            }
        )
    }

    private var toolkitPath: Binding<[MainDestination]> {
        Binding(
            get: { selectedDestination.isTool ? [selectedDestination] : [] },
            set: { path in selectedDestination = path.last ?? .toolkit }
        )
    }

    private var isShowingApplication: Bool {
        selectedApplication != nil && (applicationSection ?? selectedDestination.section) == selectedDestination.section
    }

    /// Pushes the selected application in the tab that opened it, so other tabs keep their own place.
    private func applicationBinding(for section: AppSection) -> Binding<JobApplication?> {
        Binding(
            get: { (applicationSection ?? selectedDestination.section) == section ? selectedApplication : nil },
            set: { application in
                if let application {
                    selectedApplication = application
                } else if (applicationSection ?? selectedDestination.section) == section {
                    selectedApplication = nil
                }
            }
        )
    }

    private func applicationScreen(_ application: JobApplication) -> some View {
        ApplicationScreenHost { pushContact in
            JobDetailView(
            application: application,
            onSelectContact: pushContact,
            pendingNotificationOpenRequest: pendingNotificationOpenRequest,
            onHandledNotificationOpenRequest: {
                pendingNotificationOpenRequest = nil
            }
        )
        }
        .zoomDestination(id: application.id)
    }

    @ViewBuilder
    private func sectionRoot(_ section: AppSection) -> some View {
        switch section {
        case .today:
            NavigationStack {
                TodayView(
                    applications: applications,
                    selectedApplication: $selectedApplication,
                    searchText: $searchText,
                    settingsViewModel: settingsViewModel,
                    currentResumeRevisionID: currentResumeRevision?.id,
                    highlightApplyQueue: pendingNotificationOpenRequest?.kind == .applyQueue,
                    onAddApplication: { showingAddApplication = true },
                    onOpenDiscover: { selectedDestination = .discover }
                )
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(item: applicationBinding(for: .today)) { applicationScreen($0) }
                .phoneDockClearance()
            }
        case .pipeline:
            NavigationStack {
                pipelineContent
                    .toolbar(.hidden, for: .navigationBar)
                    .navigationDestination(item: applicationBinding(for: .pipeline)) { applicationScreen($0) }
                    .phoneDockClearance()
            }
        case .discover:
            NavigationStack {
                DiscoverView(
                    settingsViewModel: settingsViewModel,
                    onOpenApplication: { application in
                        selectedApplication = application
                    },
                    onOpenSettings: {
                        openSettings(.searchProfile)
                    }
                )
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(item: applicationBinding(for: .discover)) { applicationScreen($0) }
                .phoneDockClearance()
            }
        case .insights:
            NavigationStack {
                InsightsView(tab: Binding(get: { insightsTab }, set: { selectedDestination = .insights($0) })) { tab, page in
                    insightsContent(tab, page: page)
                }
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(item: applicationBinding(for: .insights)) { applicationScreen($0) }
                .phoneDockClearance()
            }
        case .toolkit:
            NavigationStack(path: toolkitPath) {
                ToolkitHubView(
                    settingsViewModel: settingsViewModel,
                    onReplayOnboarding: { onboardingStore.presentIntro(force: true) },
                    onboardingGuidanceMuted: Binding(
                        get: { onboardingStore.guidanceMuted },
                        set: { onboardingStore.guidanceMuted = $0 }
                    ),
                    onVisibilityChange: { isToolkitHubVisible = $0 }
                )
                .phoneDockClearance()
                .navigationDestination(item: applicationBinding(for: .toolkit)) { applicationScreen($0) }
                .navigationDestination(for: MainDestination.self) { destination in
                    toolContent(destination)
                        .navigationTitle(destination.title)
                        .navigationBarTitleDisplayMode(destination == .contacts ? .large : .inline)
                        .phoneDockClearance()
                }
            }
        }
    }

    private var pipelineContent: some View {
        ApplicationListView(
            sections: pipelineList.sections(
                for: filteredApplications,
                currentResumeRevisionID: currentResumeRevision?.id,
                preferences: settingsViewModel.jobMatchPreferences
            ),
            listViewModel: pipelineList,
            selectedApplication: $selectedApplication,
            searchText: $searchText,
            currentResumeRevisionID: currentResumeRevision?.id,
            matchPreferences: settingsViewModel.jobMatchPreferences,
            onboardingProgress: onboardingProgress,
            onOnboardingAction: handleOnboardingAction,
            onHideOnboardingGuidance: {
                onboardingStore.muteGuidance()
            },
            header: AnyView(pipelineHeader),
            onScore: score
        )
        .background(DesignSystem.Colors.ground.ignoresSafeArea())
        .popMenu($openMenu, anchor: { _ in .options }, items: { pipelineMenus.items(for: $0) })
        .onDisappear { openMenu = nil }
    }

    private var pipelineTabs: PipelineTabs.Model {
        PipelineTabs.Model(
            selection: pipelineFilter,
            counts: pipelineList.statusCounts(
                from: applications,
                includeInAllApplications: settingsViewModel.shouldIncludeInAllApplications
            ),
            extraStatuses: pipelineList.extraStatuses(in: applications),
            onSelect: { selectedDestination = .applications($0) }
        )
    }

    private var pipelineMenus: PipelineMenus {
        PipelineMenus(
            listViewModel: pipelineList,
            settingsViewModel: settingsViewModel,
            tabs: pipelineTabs,
            scoreCounts: {
                pipelineList.scoreCounts(
                    in: applications,
                    currentResumeRevisionID: currentResumeRevision?.id,
                    matchPreferences: settingsViewModel.jobMatchPreferences,
                    includeInAllApplications: settingsViewModel.shouldIncludeInAllApplications
                )
            },
            staleCount: pipelineList.staleScoreCount(
                in: applications,
                currentResumeRevisionID: currentResumeRevision?.id,
                preferences: settingsViewModel.jobMatchPreferences
            ),
            onRefreshStale: refreshStaleScores,
            open: $openMenu
        )
    }

    private var pipelineHeader: some View {
        // The search text is shared with the other tabs, so show the field whenever it narrows the list.
        let isSearching = showsPipelineSearch || !searchText.isEmpty
        return VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
            HStack(spacing: 10) {
                Text("Pipeline")
                    .typography(.largeTitle)
                    .foregroundStyle(DesignSystem.Colors.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                IconButton(icon: isSearching ? .close : .search, label: isSearching ? "Close search" : "Search") {
                    showsPipelineSearch = !isSearching
                    if showsPipelineSearch { isPipelineSearchFocused = true } else { searchText = "" }
                }
                IconButton(icon: .sortFilter, label: "Group, sort and filter") { openMenu = .options }
                    .accessibilityIdentifier("sort-filter")
                    .popMenuAnchor(PipelineMenu.options)
            }
            .padding(.horizontal, DesignSystem.Spacing.margin)
            if isSearching {
                InsetField(icon: .search, prompt: "Search company, role or place", text: $searchText)
                    .focused($isPipelineSearchFocused)
                    .padding(.horizontal, DesignSystem.Spacing.margin)
            }
            PipelineTabs(model: pipelineTabs, open: $openMenu)
        }
        .padding(.top, DesignSystem.Spacing.sm)
    }

    private func score(_ applications: [JobApplication]) async {
        for application in applications {
            await JobMatchScoringCoordinator.shared.refresh(
                application: application,
                modelContext: modelContext,
                settingsViewModel: settingsViewModel,
                force: true
            )
        }
    }

    private func refreshStaleScores() {
        Task {
            await JobMatchScoringCoordinator.shared.refreshAllStaleApplications(
                applications,
                modelContext: modelContext,
                settingsViewModel: settingsViewModel
            )
        }
    }

    @ViewBuilder
    private func insightsContent(_ tab: InsightsTab, page: InsightsPageContext) -> some View {
        switch tab {
        case .search:
            InsightsSearchView(
                settingsViewModel: settingsViewModel,
                context: page,
                onboardingProgress: onboardingProgress,
                onOnboardingAction: handleOnboardingAction,
                onHideOnboardingGuidance: {
                    onboardingStore.muteGuidance()
                }
            )
        case .thisWeek:
            WeeklyDigestView(
                settingsViewModel: settingsViewModel,
                onOpenApplication: { application in
                    selectedApplication = application
                },
                onOpenNotificationSettings: {
                    openSettings(.notifications)
                },
                highlightedDigestID: pendingNotificationOpenRequest?.weeklyDigestSnapshotID,
                onHandledNotificationOpenRequest: {
                    pendingNotificationOpenRequest = nil
                }
            )
        case .aiSpend:
            CostCenterView()
        }
    }

    @ViewBuilder
    private func toolContent(_ destination: MainDestination) -> some View {
        switch destination {
        case .resume:
            ResumeWorkspaceView(
                onboardingProgress: onboardingProgress,
                onOnboardingAction: handleOnboardingAction,
                onHideOnboardingGuidance: {
                    onboardingStore.muteGuidance()
                }
            )
        case .prep:
            PrepWorkspaceView(settingsViewModel: settingsViewModel)
        case .offerComparison:
            OfferComparisonWorkspaceView(settingsViewModel: settingsViewModel)
        default:
            ContactsListView(
                rows: filteredContactRows,
                selectedContact: $selectedContact,
                searchText: $searchText,
                onAddContact: {
                    showingAddContact = true
                }
            )
        }
    }
    #endif

    private var onboardingProgress: OnboardingProgress {
        OnboardingProgress(
            applicationCount: applications.count,
            hasApplication: !applications.isEmpty,
            hasConfiguredAI: !settingsViewModel.aiSetup.connections.isEmpty,
            hasSavedResume: currentResumeRevision != nil,
            guidanceMuted: onboardingStore.guidanceMuted,
            hasCompletedIntro: onboardingStore.hasCompletedIntro
        )
    }

    /// iPhone opens a pane in a sheet, or the Toolkit for the whole list; Mac opens the Settings window.
    private func openSettings(_ entryPoint: SettingsEntryPoint = .root) {
        #if os(iOS)
        if let pane = entryPoint.pane {
            settingsSheetPane = pane
        } else {
            selectedDestination = .toolkit
        }
        #else
        settingsEntryPoint = entryPoint
        showingSettings = true
        #endif
    }

    @MainActor
    private func handleOnboardingAction(_ action: OnboardingAction) {
        switch action {
        case .addApplication:
            selectedDestination = .applications(.all)
            showingAddApplication = true
        case .openAISettings:
            openSettings(.aiProvider)
        case .openResumeWorkspace:
            selectedDestination = .resume
        case .openIntegrations:
            openSettings(.integrations)
        case .openDashboard:
            selectedDestination = .insights(.search)
        case .replayTour:
            onboardingStore.presentIntro(force: true)
        }
    }

    @MainActor
    private func presentPendingJobImportIfNeeded() {
        guard !PendingJobImportService.claimUnpresented().isEmpty else { return }
        selectedDestination = .applications(.all)
        showingAddApplication = true
    }

    /// Imports waiting since this device last looked; a browser capture opening at the same time goes first.
    @MainActor
    private func presentPendingPipelineImportsIfNeeded() {
        let presenter = ImportReviewPresenter.shared
        if presenter.queued == nil, !showingAddApplication, !PipelineImportCoordinator.claimUnpresented().isEmpty {
            presenter.openWaitingImports()
        }
        presentQueuedImportReview()
    }

    /// Closes the app's own sheets first, since only one can be up; waits while the app is locked.
    @MainActor
    private func presentQueuedImportReview() {
        let presenter = ImportReviewPresenter.shared
        guard let request = presenter.queued, !appLockCoordinator.shouldObscureContent else { return }
        presenter.queued = nil
        let isDirect: Bool
        switch request.content {
        case .text, .unreadable: isDirect = true
        case .waitingList, .pending: isDirect = false
        }
        // An open review screen picks up newly waiting imports in its own list.
        if importReview != nil, !isDirect { return }

        let othersOpen = importReview != nil || showingAddApplication || showingAddContact || settingsSheetPane != nil
        importReview = nil
        showingAddApplication = false
        showingAddContact = false
        settingsSheetPane = nil
        guard othersOpen else {
            importReview = request
            return
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            importReview = request
        }
    }

    @MainActor
    private func configureNotificationRouting() async {
        NotificationService.shared.setOpenRequestHandler { request in
            handleNotificationOpenRequest(request)
        }

        if let pendingRequest = NotificationService.shared.consumePendingOpenRequest() {
            handleNotificationOpenRequest(pendingRequest)
        }
    }

    @MainActor
    private func handleNotificationOpenRequest(_ request: NotificationOpenRequest) {
        selectedContact = nil

        switch request.kind {
        case .interviewDebrief:
            selectedDestination = .applications(.all)
            if let applicationID = request.applicationID {
                selectedApplication = applications.first(where: { $0.id == applicationID })
            }
        case .interviewPrepBrief:
            selectedDestination = .applications(.all)
            if let applicationID = request.applicationID {
                selectedApplication = applications.first(where: { $0.id == applicationID })
            }
        case .weeklyDigest:
            selectedDestination = .insights(.thisWeek)
            selectedApplication = nil
        case .applyQueue:
            selectedDestination = .today
            selectedApplication = nil
        }

        pendingNotificationOpenRequest = request
    }

    @MainActor
    private func syncNotifications(referenceDate: Date = Date()) async {
        do {
            try SmartFollowUpService.shared.refreshAll(applications: applications, in: modelContext)
        } catch {
            print("Smart follow-up refresh failed: \(error)")
        }
        await NotificationService.shared.syncReminderState(
            for: applications,
            notificationsEnabled: settingsViewModel.notificationsEnabled,
            timing: settingsViewModel.reminderTiming
        )
        await NotificationService.shared.syncWeeklyDigestReminder(
            schedule: settingsViewModel.weeklyDigestSchedule,
            notificationsEnabled: settingsViewModel.notificationsEnabled,
            digestNotificationsEnabled: settingsViewModel.weeklyDigestNotificationsEnabled
        )
        await maybeGenerateWeeklyDigest(referenceDate: referenceDate)
    }

    @MainActor private static let appStateRefresh = SingleFlightRefresh()
    /// Each saved score changes the token, so passes outlive the `.task` that asked for them instead of being cancelled mid-call.
    @MainActor private static let matchScoring = SingleFlightRefresh()
    #if os(iOS)
    @MainActor private static let sharedJobs = SingleFlightRefresh()

    /// Jobs shared from other apps wait until the app is unlocked.
    @MainActor
    private func saveSharedJobs() async {
        guard !appLockCoordinator.shouldObscureContent else { return }
        await Self.sharedJobs.request {
            await SharedJobCoordinator.run(modelContext: modelContext, settingsViewModel: settingsViewModel)
        }
    }
    #endif

    /// The Mac keeps every score current; the iPhone only scores new jobs, so a job isn't paid for twice.
    @MainActor
    private func scoreUnscoredApplications() async {
        defer { JobMatchScoringCoordinator.shared.planNextTry(for: applications) }
        #if os(macOS)
        await JobMatchScoringCoordinator.shared.processEligibleApplications(
            applications,
            modelContext: modelContext,
            settingsViewModel: settingsViewModel
        )
        #else
        await JobMatchScoringCoordinator.shared.scoreNewApplications(
            applications,
            modelContext: modelContext,
            settingsViewModel: settingsViewModel
        )
        #endif
    }

    @MainActor
    private func refreshAppState() async {
        await Self.appStateRefresh.request { await performAppStateRefresh() }
    }

    @MainActor
    private func performAppStateRefresh(referenceDate: Date = Date()) async {
        await syncNotifications(referenceDate: referenceDate)
        await syncApplyQueueReminder()
        await GoogleCalendarImportCoordinator.shared.restoreSessionIfPossible(in: modelContext)
        await GoogleCalendarImportCoordinator.shared.syncIfNeeded(in: modelContext)
        await maybeGenerateInterviewBriefSnapshots(referenceDate: referenceDate)
        await syncInterviewPrepBriefNotifications()
        Task {
            await DiscoveryCoordinator.shared.runIfDue(sharedContext: modelContext, settingsViewModel: settingsViewModel)
        }
    }

    @MainActor
    private func syncApplyQueueReminder() async {
        await NotificationService.shared.syncApplyQueueReminder(
            applications: applications,
            notificationsEnabled: settingsViewModel.notificationsEnabled,
            dailyTarget: settingsViewModel.applyQueueDailyTarget,
            hour: settingsViewModel.applyQueueNotificationHour,
            minute: settingsViewModel.applyQueueNotificationMinute,
            currentResumeRevisionID: currentResumeRevision?.id,
            matchPreferences: settingsViewModel.jobMatchPreferences
        )
    }

    @MainActor
    private func maybeGenerateWeeklyDigest(referenceDate: Date = Date()) async {
        do {
            let result = try weeklyDigestService.generateLatestDigestIfNeeded(
                applications: applications,
                existingDigests: weeklyDigests,
                in: modelContext,
                currentResumeRevisionID: currentResumeRevision?.id,
                matchPreferences: settingsViewModel.jobMatchPreferences,
                schedule: settingsViewModel.weeklyDigestSchedule,
                referenceDate: referenceDate
            )
            guard case .created = result else { return }
        } catch {
            print("Weekly digest generation failed: \(error)")
        }
    }

    @MainActor
    private func maybeGenerateInterviewBriefSnapshots(referenceDate: Date = Date()) async {
        let hasModel = settingsViewModel.hasAI(for: .interviewPrep)
        let allApplications = applications
        let upcomingActivities = allApplications.flatMap { application in
            application.sortedInterviewActivities.filter { activity in
                activity.occurredAt > referenceDate &&
                activity.occurredAt <= referenceDate.addingTimeInterval(48 * 60 * 60)
            }.map { (application, $0) }
        }

        guard !upcomingActivities.isEmpty else { return }

        let existingSnapshots = fetchInterviewBriefSnapshots()
        let snapshotsByActivityID = Dictionary(existingSnapshots.map { ($0.activityID, $0) }, uniquingKeysWith: { newest, _ in newest })

        for (application, activity) in upcomingActivities {
            let existingSnapshot = snapshotsByActivityID[activity.id]
            guard needsInterviewBriefRefresh(snapshot: existingSnapshot, for: activity, referenceDate: referenceDate) else {
                continue
            }

            let personalizedContext = interviewLearningBuilder.personalizedPrepContext(
                for: application,
                in: allApplications
            )
            let notes = interviewNotesContext(for: application)

            let content: InterviewBriefSnapshotContent
            if hasModel {
                do {
                    content = try await settingsViewModel.withAI(for: .interviewPrep) { route in
                        try await InterviewBriefSnapshotService.generateSnapshot(
                            provider: route.provider,
                            apiKey: route.apiKey,
                            model: route.model,
                            application: application,
                            activity: activity,
                            notes: notes,
                            personalQuestionBankContext: personalizedContext.boostedQuestions.map(\.question).joined(separator: "\n"),
                            learningSummary: personalizedContext.learningSummary
                        )
                    }
                } catch {
                    content = InterviewBriefSnapshotService.fallbackSnapshot(
                        application: application,
                        activity: activity
                    )
                }
            } else {
                content = InterviewBriefSnapshotService.fallbackSnapshot(
                    application: application,
                    activity: activity
                )
            }

            upsertInterviewBriefSnapshot(
                existingSnapshot,
                applicationID: application.id,
                activityID: activity.id,
                interviewDate: activity.occurredAt,
                content: content
            )
        }

        try? modelContext.save()
    }

    @MainActor
    private func syncInterviewPrepBriefNotifications() async {
        let snapshotsByActivityID = Dictionary(fetchInterviewBriefSnapshots().map { ($0.activityID, $0) }, uniquingKeysWith: { newest, _ in newest })

        for application in applications {
            for activity in application.sortedInterviewActivities where activity.occurredAt > Date() {
                await NotificationService.shared.scheduleInterviewPrepBriefReminder(
                    for: activity.id,
                    applicationID: application.id,
                    companyName: application.companyName,
                    role: application.role,
                    interviewDate: activity.occurredAt,
                    snapshot: snapshotsByActivityID[activity.id]
                )
            }
        }
    }

    private func fetchInterviewBriefSnapshots() -> [InterviewBriefSnapshot] {
        let descriptor = FetchDescriptor<InterviewBriefSnapshot>(
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    private func needsInterviewBriefRefresh(
        snapshot: InterviewBriefSnapshot?,
        for activity: ApplicationActivity,
        referenceDate: Date
    ) -> Bool {
        guard let snapshot else { return true }
        if snapshot.isStale {
            return true
        }
        if snapshot.interviewDate != activity.occurredAt {
            return true
        }
        if snapshot.updatedAt < activity.updatedAt {
            return true
        }
        return referenceDate.timeIntervalSince(snapshot.generatedAt) > 12 * 60 * 60
    }

    private func interviewNotesContext(for application: JobApplication) -> String {
        var sections: [String] = []

        if let overview = application.overviewMarkdown?.trimmingCharacters(in: .whitespacesAndNewlines),
           !overview.isEmpty {
            sections.append("Overview Notes:\n\(overview)")
        }

        let activityNotes = application.sortedActivities
            .compactMap { activity -> String? in
                switch activity.kind {
                case .email:
                    return activity.emailBodySnapshot ?? activity.notes
                default:
                    return activity.notes
                }
            }
            .joined(separator: "\n")

        if !activityNotes.isEmpty {
            sections.append("Activity Notes:\n\(activityNotes)")
        }

        return sections.joined(separator: "\n\n")
    }

    private func upsertInterviewBriefSnapshot(
        _ snapshot: InterviewBriefSnapshot?,
        applicationID: UUID,
        activityID: UUID,
        interviewDate: Date,
        content: InterviewBriefSnapshotContent
    ) {
        let resolvedSnapshot = snapshot ?? InterviewBriefSnapshot(
            applicationID: applicationID,
            activityID: activityID,
            interviewDate: interviewDate,
            prepDeepLink: content.prepDeepLink
        )

        if resolvedSnapshot.modelContext == nil {
            modelContext.insert(resolvedSnapshot)
        }

        resolvedSnapshot.applicationID = applicationID
        resolvedSnapshot.activityID = activityID
        resolvedSnapshot.interviewDate = interviewDate
        resolvedSnapshot.talkingPoints = content.talkingPoints
        resolvedSnapshot.interviewerHighlights = content.interviewerHighlights
        resolvedSnapshot.mustAskQuestions = content.mustAskQuestions
        resolvedSnapshot.companyResearchSummary = content.companyResearchSummary
        resolvedSnapshot.prepDeepLink = content.prepDeepLink
        resolvedSnapshot.generatedAt = content.generatedAt
        resolvedSnapshot.isStale = false
        resolvedSnapshot.updateTimestamp()
    }
}

/// Runs one refresh pass at a time; requests made during a pass coalesce into one more pass afterwards.
@MainActor
private final class SingleFlightRefresh {
    private var running: Task<Void, Never>?
    private var queued: (@MainActor () async -> Void)?

    /// Returns once no pass is running; a queued pass runs the latest request, since the lock screen can swap view copies.
    func request(_ pass: @escaping @MainActor () async -> Void) async {
        queued = pass
        if let running {
            await running.value
            return
        }
        let task = Task { @MainActor in
            while let next = self.queued {
                self.queued = nil
                await next()
            }
            self.running = nil
        }
        running = task
        await task.value
    }
}

#Preview {
    let settingsViewModel = SettingsViewModel()
    ContentView(
        settingsViewModel: settingsViewModel,
        onboardingStore: OnboardingStore()
    )
        .environment(AppLockCoordinator(settingsViewModel: settingsViewModel))
        .modelContainer(
            for: [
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
                JobMatchAssessment.self,
                ATSCompatibilityAssessment.self,
                ATSCompatibilityScanRun.self,
                ResumeMasterRevision.self,
                ResumeJobSnapshot.self,
                AIUsageRecord.self,
                AIModelRate.self,
                WeeklyDigestSnapshot.self,
                WeeklyDigestInsight.self,
                WeeklyDigestActionItem.self,
                GoogleCalendarAccount.self,
                GoogleCalendarSubscription.self,
                GoogleCalendarImportRecord.self,
                GoogleCalendarInterviewLink.self,
                InterviewBriefSnapshot.self
            ],
            inMemory: true
        )
}

#if os(iOS)
/// Screens that draw their own top bar hide the system one, which also turns off the edge swipe back; keep it on.
extension UINavigationController: @retroactive UIGestureRecognizerDelegate {
    override open func viewDidLoad() {
        super.viewDidLoad()
        interactivePopGestureRecognizer?.delegate = self
    }

    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        gestureRecognizer === interactivePopGestureRecognizer ? viewControllers.count > 1 : true
    }
}
#endif

#if os(iOS)
/// Hosts the application screen so a person tapped on it is pushed on top, in the same stack.
private struct ApplicationScreenHost<Content: View>: View {
    @ViewBuilder let content: (@escaping (Contact) -> Void) -> Content
    @State private var contact: Contact?

    var body: some View {
        content { contact = $0 }
            .navigationDestination(item: $contact) { ContactDetailView(contact: $0) }
    }
}
#endif
