import SwiftUI
import SwiftData
import PipelineKit
#if os(macOS)
import AppKit
#endif

struct MainView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var applications: [JobApplication]
    @Query private var contacts: [Contact]
    @Query(sort: \ResumeMasterRevision.createdAt, order: .reverse) private var resumeRevisions: [ResumeMasterRevision]
    @Query(filter: #Predicate<CompanyProfile> { $0.isWatched == true }) private var watchedCompanies: [CompanyProfile]
    @Environment(\.colorScheme) private var colorScheme
    #if os(macOS)
    @Environment(\.openSettings) private var openSettingsWindow
    #endif

    @Binding var selectedDestination: MainDestination
    @Binding var selectedApplication: JobApplication?
    @Binding var selectedContact: Contact?
    @Binding var showingAddApplication: Bool
    @Binding var showingAddContact: Bool
    @Binding var showingSettings: Bool
    @Binding var settingsEntryPoint: SettingsEntryPoint
    @Binding var searchText: String
    @Bindable var settingsViewModel: SettingsViewModel
    let onboardingStore: OnboardingStore
    let onboardingProgress: OnboardingProgress
    let onOnboardingAction: (OnboardingAction) -> Void
    var pendingNotificationOpenRequest: NotificationOpenRequest? = nil
    var onHandledNotificationOpenRequest: (() -> Void)? = nil

    enum ViewMode: String, CaseIterable {
        case grid = "Grid"
        case kanban = "Kanban"

        var icon: String {
            switch self {
            case .grid: return "square.grid.2x2"
            case .kanban: return "rectangle.split.3x1"
            }
        }
    }

    @State private var viewModel = ApplicationListViewModel()
    @State private var openMenu: PipelineMenu?
    @State private var contactsViewModel = ContactsListViewModel()
    @State private var viewMode: ViewMode = .grid
    /// Whether the window is too narrow for the sidebar's names beside the other columns.
    @State private var usesRail = false
    @State private var windowWidth: CGFloat = 0
#if os(macOS)
    @State private var escapeKeyMonitor: Any?
#endif

    private var currentApplicationFilter: PipelineFilter {
        selectedDestination.applicationFilter ?? .all
    }

    private var isApplicationsDestination: Bool {
        selectedDestination.applicationFilter != nil
    }

    private var isKanbanAvailable: Bool {
        selectedDestination == .applications(.all)
    }

    private var availableViewModes: [ViewMode] {
        isKanbanAvailable ? ViewMode.allCases : [.grid]
    }

    private var allApplicationsInclusionRule: (JobApplication) -> Bool {
        if viewMode == .grid {
            return settingsViewModel.shouldIncludeInAllApplications
        }
        return { _ in true }
    }

    private var filteredApplications: [JobApplication] {
        viewModel.filterApplications(
            applications,
            currentResumeRevisionID: currentResumeRevision?.id,
            matchPreferences: settingsViewModel.jobMatchPreferences,
            includeInAllApplications: allApplicationsInclusionRule
        )
    }

    private var currentResumeRevision: ResumeMasterRevision? {
        resumeRevisions.first(where: \.isCurrent) ?? resumeRevisions.first
    }

    private var staleMatchCount: Int {
        let preferences = settingsViewModel.jobMatchPreferences
        return applications.filter { application in
            guard let assessment = application.matchAssessment else { return false }
            return JobMatchScoringService.isStale(
                assessment,
                application: application,
                currentResumeRevisionID: currentResumeRevision?.id,
                preferences: preferences
            )
        }.count
    }

    private var filteredContactRows: [ContactRow] {
        contactsViewModel.filterContacts(contacts)
    }

    /// Changes when a save, a job URL (including extension saves) or a watchlist edit could change the Discover badge.
    private var discoverBadgeToken: String {
        let savedKeys = applications.compactMap(\.discoverySourceKey).sorted().joined(separator: ",")
        let watchedKeys = watchedCompanies.compactMap { $0.jobBoardReference?.key }.sorted().joined(separator: ",")
        let jobURLs = Set(applications.compactMap(\.jobURL)).hashValue
        return "\(DiscoveryCoordinator.shared.inboxRevision)|\(savedKeys)|\(watchedKeys)|\(jobURLs)"
    }

    private var offeredApplications: [JobApplication] {
        applications.filter { $0.status == .offered }
    }

    private var isOfferComparisonEnabled: Bool {
        #if DEBUG
        // The tour runs without an API key; it still opens Compare offers so the screen can be checked.
        if UITestSupport.usesIsolatedStore { return true }
        #endif
        return settingsViewModel.canResearchWeb
    }

    /// Things to do now, the count beside Today in the sidebar.
    private var todayCount: Int {
        TodayAgenda(
            applications: applications,
            searchText: "",
            dailyTarget: settingsViewModel.applyQueueDailyTarget,
            currentResumeRevisionID: currentResumeRevision?.id,
            matchPreferences: settingsViewModel.jobMatchPreferences
        ).doNow.count
    }

    private var shouldShowApplicationDetail: Bool {
        (isApplicationsDestination || selectedDestination == .today) && selectedApplication != nil
    }

    private var shouldShowContactDetail: Bool {
        selectedDestination == .contacts && selectedContact != nil
    }

    private func updateRail() {
        usesRail = windowWidth < 200 + 520 + (shouldShowDetailColumn ? Constants.Detail.minWidth : 0)
    }

    private var shouldShowDetailColumn: Bool {
        shouldShowApplicationDetail || shouldShowContactDetail
    }

    @ViewBuilder
    private var contentColumn: some View {
        switch selectedDestination {
        case .today:
            todayColumn
        case .insights(let tab):
            InsightsView(tab: Binding(get: { tab }, set: { selectedDestination = .insights($0) })) { tab, page in
                insightsContent(tab, page: page)
            }
        case .discover:
            DiscoverView(
                settingsViewModel: settingsViewModel,
                onOpenApplication: { application in
                    selectedDestination = .applications(.all)
                    selectedApplication = application
                },
                onOpenSettings: {
                    settingsEntryPoint = .searchProfile
                    showingSettings = true
                }
            )
        case .offerComparison:
            OfferComparisonWorkspaceView(settingsViewModel: settingsViewModel)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        case .resume, .toolkit:
            ResumeWorkspaceView(
                onboardingProgress: onboardingProgress,
                onOnboardingAction: onOnboardingAction,
                onHideOnboardingGuidance: {
                    onboardingStore.muteGuidance()
                }
            )
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        case .prep:
            PrepWorkspaceView(settingsViewModel: settingsViewModel)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        case .contacts:
            contactsColumn
        case .applications:
            applicationsColumn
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
                onOnboardingAction: onOnboardingAction,
                onHideOnboardingGuidance: {
                    onboardingStore.muteGuidance()
                }
            )
        case .thisWeek:
            WeeklyDigestView(
                settingsViewModel: settingsViewModel,
                onOpenApplication: { application in
                    selectedDestination = .applications(.all)
                    selectedApplication = application
                },
                onOpenNotificationSettings: {
                    settingsEntryPoint = .notifications
                    showingSettings = true
                },
                highlightedDigestID: pendingNotificationOpenRequest?.weeklyDigestSnapshotID,
                onHandledNotificationOpenRequest: onHandledNotificationOpenRequest
            )
        case .aiSpend:
            CostCenterView()
        }
    }

    private var applicationsColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            pipelineHeader
                .padding(.horizontal, 28)
                .padding(.top, 26)
                .padding(.bottom, viewMode == .kanban ? DesignSystem.Spacing.md : 0)

            switch viewMode {
            case .grid:
                ApplicationListView(
                    sections: viewModel.sections(
                        for: filteredApplications,
                        currentResumeRevisionID: currentResumeRevision?.id,
                        preferences: settingsViewModel.jobMatchPreferences
                    ),
                    listViewModel: viewModel,
                    selectedApplication: $selectedApplication,
                    searchText: $searchText,
                    currentResumeRevisionID: currentResumeRevision?.id,
                    matchPreferences: settingsViewModel.jobMatchPreferences,
                    onboardingProgress: onboardingProgress,
                    onOnboardingAction: onOnboardingAction,
                    onHideOnboardingGuidance: {
                        onboardingStore.muteGuidance()
                    },
                    onScore: { application in
                        Task {
                            await JobMatchScoringCoordinator.shared.refresh(
                                application: application,
                                modelContext: modelContext,
                                settingsViewModel: settingsViewModel,
                                force: true
                            )
                        }
                    }
                )
            case .kanban:
                KanbanBoardView(
                    applications: filteredApplications,
                    selectedApplication: $selectedApplication,
                    currentResumeRevisionID: currentResumeRevision?.id,
                    matchPreferences: settingsViewModel.jobMatchPreferences,
                    onboardingProgress: onboardingProgress,
                    onOnboardingAction: onOnboardingAction,
                    onHideOnboardingGuidance: {
                        onboardingStore.muteGuidance()
                    }
                )
                .padding(.horizontal, 12)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(DesignSystem.Colors.surface)
        .popMenu($openMenu, items: { pipelineMenus.items(for: $0) })
        .onChange(of: viewMode) { openMenu = nil }
        .onDisappear { openMenu = nil }
    }

    private var pipelineTabs: PipelineTabs.Model {
        PipelineTabs.Model(
            selection: currentApplicationFilter,
            counts: viewModel.statusCounts(from: applications, includeInAllApplications: allApplicationsInclusionRule),
            extraStatuses: viewModel.extraStatuses(in: applications),
            onSelect: { selectedDestination = .applications($0) }
        )
    }

    private var pipelineMenus: PipelineMenus {
        PipelineMenus(
            listViewModel: viewModel,
            settingsViewModel: settingsViewModel,
            tabs: pipelineTabs,
            scoreCounts: {
                viewModel.scoreCounts(
                    in: applications,
                    currentResumeRevisionID: currentResumeRevision?.id,
                    matchPreferences: settingsViewModel.jobMatchPreferences,
                    includeInAllApplications: allApplicationsInclusionRule
                )
            },
            staleCount: staleMatchCount,
            onRefreshStale: {
                Task {
                    await JobMatchScoringCoordinator.shared.refreshAllStaleApplications(
                        applications,
                        modelContext: modelContext,
                        settingsViewModel: settingsViewModel
                    )
                }
            },
            open: $openMenu
        )
    }

    private var pipelineHeader: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
            HStack(spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("Pipeline").typography(.title).foregroundStyle(DesignSystem.Colors.ink)
                    if viewMode == .kanban {
                        Text("Drag a card to change its stage").typography(.footnote).foregroundStyle(DesignSystem.Colors.ink2).lineLimit(1)
                    }
                }
                Spacer(minLength: DesignSystem.Spacing.sm)
                if viewMode == .kanban {
                    PipelineMenuButtons(listViewModel: viewModel, open: $openMenu, showsGroup: false)
                }
                InsetField(icon: .search, prompt: "Search", text: $searchText)
                    .frame(minWidth: 120, maxWidth: 230)
                    .help("Search company, role or place")
                SegmentedControl(
                    selection: Binding(
                        get: { viewMode },
                        set: { mode in
                            if mode == .kanban, !isKanbanAvailable { selectedDestination = .applications(.all) }
                            viewMode = mode
                        }
                    ),
                    options: [(ViewMode.grid, "List"), (ViewMode.kanban, "Board")]
                )
                .frame(width: 132)
            }
            if viewMode == .grid {
                HStack(spacing: DesignSystem.Spacing.md) {
                    PipelineTabs(model: pipelineTabs, open: $openMenu)
                    PipelineMenuButtons(listViewModel: viewModel, open: $openMenu)
                        .padding(.trailing, -10)
                }
                .overlay(alignment: .bottom) { Hairline() }
            }
        }
    }

    private var contactsColumn: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("Contacts")
                        .typography(.title)
                        .foregroundStyle(DesignSystem.Colors.ink)
                    Text(ContactsFormat.countLine(
                        total: filteredContactRows.count,
                        live: filteredContactRows.filter { ContactsFormat.isLive($0.contact) }.count
                    ))
                    .typography(.caption)
                    .foregroundStyle(DesignSystem.Colors.ink2)
                    Spacer()
                    Button { showingAddContact = true } label: {
                        HStack(spacing: 6) {
                            Icon(.addContact, size: 14)
                            Text("New contact")
                        }
                    }
                    .buttonStyle(.quiet)
                    .controlSize(.small)
                    .help("New contact")
                }
                InsetField(icon: .search, prompt: "Search name, company or role", text: $searchText)
            }
            .padding(.horizontal, 24)
            .padding(.top, 22)
            .padding(.bottom, 8)

            ContactsListView(
                rows: filteredContactRows,
                selectedContact: $selectedContact,
                searchText: $searchText,
                onAddContact: {
                    showingAddContact = true
                }
            )
            .task(id: contactsViewModel.searchText) {
                try? await Task.sleep(for: .milliseconds(150))
                if !Task.isCancelled {
                    contactsViewModel.debouncedSearchText = contactsViewModel.searchText
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(DesignSystem.Colors.surface)
    }

    private var todayColumn: some View {
        TodayView(
            applications: applications,
            selectedApplication: $selectedApplication,
            searchText: $searchText,
            settingsViewModel: settingsViewModel,
            currentResumeRevisionID: currentResumeRevision?.id,
            highlightApplyQueue: pendingNotificationOpenRequest?.kind == .applyQueue,
            onOpenThisWeek: { selectedDestination = .insights(.thisWeek) },
            onAddApplication: { showingAddApplication = true },
            onOpenDiscover: { selectedDestination = .discover }
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var sidebarColumn: some View {
        SidebarView(
            selectedDestination: $selectedDestination,
            showingAddApplication: $showingAddApplication,
            showingSettings: $showingSettings,
            settingsEntryPoint: $settingsEntryPoint,
            pipelineCount: viewModel.statusCounts(
                from: applications,
                includeInAllApplications: allApplicationsInclusionRule
            )[.all] ?? 0,
            todayCount: todayCount,
            discoverCount: DiscoveryCoordinator.shared.newPostingCount,
            offeredCount: offeredApplications.count,
            isOfferComparisonEnabled: isOfferComparisonEnabled
        )
        .toolbar(removing: onboardingStore.isPresentingIntro || usesRail ? .sidebarToggle : nil)
        .navigationSplitViewColumnWidth(min: usesRail ? SidebarMetrics.railWidth : 200, ideal: usesRail ? SidebarMetrics.railWidth : 232, max: usesRail ? SidebarMetrics.railWidth : 280)
    }

    @ViewBuilder
    private var detailColumn: some View {
        if shouldShowApplicationDetail, let application = selectedApplication {
            JobDetailView(
                application: application,
                onClose: {
                    closeSelectedApplication()
                },
                onSelectContact: { contact in
                    selectedDestination = .contacts
                    selectedContact = contact
                    selectedApplication = nil
                },
                pendingNotificationOpenRequest: pendingNotificationOpenRequest,
                onHandledNotificationOpenRequest: onHandledNotificationOpenRequest
            )
            .navigationSplitViewColumnWidth(min: Constants.Detail.minWidth, ideal: Constants.Detail.idealWidth)
            .background {
                DesignSystem.Colors.ground.ignoresSafeArea()
            }
        } else if shouldShowContactDetail, let contact = selectedContact {
            ContactDetailView(
                contact: contact,
                onClose: {
                    closeSelectedContact()
                },
                onSelectApplication: { application in
                    selectedDestination = .applications(.all)
                    selectedApplication = application
                    selectedContact = nil
                }
            )
            .navigationSplitViewColumnWidth(min: Constants.Detail.minWidth, ideal: Constants.Detail.idealWidth)
            .background {
                DesignSystem.Colors.ground.ignoresSafeArea()
            }
        }
    }

    private var mainContentColumn: some View {
        contentColumn
            .navigationSplitViewColumnWidth(min: 520, ideal: 720)
            .navigationTitle("")
    }

    var body: some View {
        Group {
            if shouldShowDetailColumn {
                NavigationSplitView {
                    sidebarColumn
                } content: {
                    mainContentColumn
                } detail: {
                    detailColumn
                }
            } else {
                NavigationSplitView {
                    sidebarColumn
                } detail: {
                    mainContentColumn
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { windowWidth = $0; updateRail() }
        .onChange(of: shouldShowDetailColumn) { updateRail() }
        .sheet(isPresented: $showingAddApplication) {
            AddApplicationView(
                settingsViewModel: settingsViewModel,
                onOpenSettings: {
                    showingAddApplication = false
                    Task {
                        try? await Task.sleep(for: .milliseconds(250))
                        settingsEntryPoint = .aiProvider
                        showingSettings = true
                    }
                },
                onReplayOnboarding: {
                    onOnboardingAction(.replayTour)
                }
            )
        }
        .sheet(isPresented: $showingAddContact) {
            ContactEditorView()
        }
        .onChange(of: searchText) { _, newValue in
            viewModel.searchText = newValue
            contactsViewModel.searchText = newValue
        }
        .onChange(of: selectedDestination) { _, newValue in
            if let filter = newValue.applicationFilter {
                viewModel.selectedFilter = filter
            }
            enforceViewModeAvailability()
            if newValue.applicationFilter == nil && newValue != .today {
                closeSelectedApplication()
            }
            if newValue != .contacts {
                closeSelectedContact()
            }
        }
        .onChange(of: viewMode) { _, _ in
            enforceViewModeAvailability()
            guard selectedApplication != nil else { return }
            closeSelectedApplication()
        }
        .onChange(of: showingSettings) { _, isShowing in
            guard isShowing else { return }
            if let pane = settingsEntryPoint.pane { SettingsRouter.shared.pane = pane }
            #if os(macOS)
            openSettingsWindow()
            #endif
            showingSettings = false
            settingsEntryPoint = .root
        }
        .onAppear {
            viewModel.searchText = searchText
            viewModel.selectedFilter = currentApplicationFilter
            contactsViewModel.searchText = searchText
            enforceViewModeAvailability()
#if os(macOS)
            installEscapeKeyMonitor()
#endif
        }
        .task(id: discoverBadgeToken) {
            _ = DiscoveryCoordinator.shared.reloadInbox(sharedContext: modelContext)
        }
#if os(macOS)
        .onDisappear {
            removeEscapeKeyMonitor()
        }
#endif
    }

#if os(macOS)
    private func installEscapeKeyMonitor() {
        guard escapeKeyMonitor == nil else { return }
        escapeKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // An open menu handles its own Escape.
            guard event.keyCode == 53, openMenu == nil else { return event }
            if onboardingStore.isPresentingIntro {
                onboardingStore.skipIntro()
                return nil
            }
            guard !showingAddApplication, !showingAddContact, !showingSettings else { return event }
            // Any sheet in front, such as the import review, handles its own Escape.
            if let window = event.window, window.sheetParent != nil || window.attachedSheet != nil { return event }

            if selectedApplication != nil {
                closeSelectedApplication()
                return nil
            }

            if selectedContact != nil {
                closeSelectedContact()
                return nil
            }

            return event
        }
    }

    private func removeEscapeKeyMonitor() {
        guard let escapeKeyMonitor else { return }
        NSEvent.removeMonitor(escapeKeyMonitor)
        self.escapeKeyMonitor = nil
    }
#endif

    private func closeSelectedApplication() {
        selectedApplication = nil
    }

    private func closeSelectedContact() {
        selectedContact = nil
    }

    private func enforceViewModeAvailability() {
        if viewMode == .kanban && !isKanbanAvailable {
            viewMode = .grid
        }
    }
}

enum UpcomingSection: CaseIterable {
    case overdue
    case today
    case soon
    case later

    var title: String {
        switch self {
        case .overdue:
            return "Overdue"
        case .today:
            return "Today"
        case .soon:
            return "Soon"
        case .later:
            return "Later"
        }
    }
}

struct UpcomingItem: Identifiable {
    enum Kind {
        case task
        case followUp
    }

    let id: String
    let kind: Kind
    let application: JobApplication
    let task: ApplicationTask?
    let followUpStep: FollowUpStep?
    let title: String
    let notes: String?
    let dueDate: Date
    let priority: Priority

    var section: UpcomingSection {
        let calendar = Calendar.current
        let startOfToday = calendar.startOfDay(for: Date())
        let startOfDueDay = calendar.startOfDay(for: dueDate)

        if startOfDueDay < startOfToday {
            return .overdue
        }

        if calendar.isDateInToday(dueDate) {
            return .today
        }

        let startOfSoonBoundary = calendar.date(byAdding: .day, value: 7, to: startOfToday) ?? startOfToday
        if startOfDueDay < startOfSoonBoundary {
            return .soon
        }

        return .later
    }

    var icon: String {
        switch kind {
        case .task:
            return "checklist"
        case .followUp:
            return "calendar.badge.clock"
        }
    }

    var tintColor: Color {
        switch kind {
        case .task:
            return priority.color
        case .followUp:
            return .orange
        }
    }

    var dueTintColor: Color {
        section == .overdue ? .red : tintColor
    }

    var dueDateLabel: String {
        switch section {
        case .overdue:
            return "Overdue"
        case .today:
            return "Today"
        case .soon, .later:
            return dueDate.formatted(date: .abbreviated, time: .omitted)
        }
    }

    var snoozeDays: Int {
        switch followUpStep?.kind {
        case .archiveSuggestion:
            return 7
        case .none:
            return 3
        default:
            return 3
        }
    }

    static func build(from applications: [JobApplication], searchText: String = "") -> [UpcomingItem] {
        let lowercasedSearch = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let items = applications
            .filter { $0.status != .archived }
            .flatMap { application -> [UpcomingItem] in
                var applicationItems: [UpcomingItem] = []

                if !application.activeFollowUpSteps.isEmpty {
                    applicationItems.append(
                        contentsOf: application.activeFollowUpSteps.map { step in
                            UpcomingItem(
                                id: "followup-\(step.id.uuidString)",
                                kind: .followUp,
                                application: application,
                                task: nil,
                                followUpStep: step,
                                title: step.kind.displayName,
                                notes: step.kind.rationaleText,
                                dueDate: step.dueDate,
                                priority: application.priority
                            )
                        }
                    )
                } else if let followUpDate = application.nextFollowUpDate {
                    applicationItems.append(
                        UpcomingItem(
                            id: "followup-\(application.id.uuidString)",
                            kind: .followUp,
                            application: application,
                            task: nil,
                            followUpStep: nil,
                            title: "Follow up with \(application.companyName)",
                            notes: nil,
                            dueDate: followUpDate,
                            priority: application.priority
                        )
                    )
                }

                let taskItems = application.sortedTasks.compactMap { task -> UpcomingItem? in
                    guard !task.isCompleted, let dueDate = task.dueDate else { return nil }

                    return UpcomingItem(
                        id: "task-\(task.id.uuidString)",
                        kind: .task,
                        application: application,
                        task: task,
                        followUpStep: nil,
                        title: task.displayTitle,
                        notes: task.normalizedNotes,
                        dueDate: dueDate,
                        priority: task.priority
                    )
                }

                applicationItems.append(contentsOf: taskItems)
                return applicationItems
            }

        let filteredItems: [UpcomingItem]
        if lowercasedSearch.isEmpty {
            filteredItems = items
        } else {
            filteredItems = items.filter { item in
                item.title.lowercased().contains(lowercasedSearch) ||
                item.application.companyName.lowercased().contains(lowercasedSearch) ||
                item.application.role.lowercased().contains(lowercasedSearch) ||
                (item.notes?.lowercased().contains(lowercasedSearch) ?? false)
            }
        }

        return filteredItems.sorted { lhs, rhs in
            if lhs.dueDate != rhs.dueDate {
                return lhs.dueDate < rhs.dueDate
            }

            if lhs.kind != rhs.kind {
                return lhs.kind == .followUp && rhs.kind == .task
            }

            if lhs.followUpStep?.sequenceIndex != rhs.followUpStep?.sequenceIndex {
                return (lhs.followUpStep?.sequenceIndex ?? Int.max) < (rhs.followUpStep?.sequenceIndex ?? Int.max)
            }

            if lhs.priority.sortOrder != rhs.priority.sortOrder {
                return lhs.priority.sortOrder < rhs.priority.sortOrder
            }

            if lhs.application.companyName != rhs.application.companyName {
                return lhs.application.companyName.localizedCaseInsensitiveCompare(rhs.application.companyName) == .orderedAscending
            }

            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
    }
}

