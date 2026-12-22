import SwiftUI
import SwiftData
import PipelineKit

private enum CompanyWorkspaceTab: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case research = "Research"
    case salary = "Salary"

    var id: String { rawValue }
}

struct JobDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var allApplications: [JobApplication]
    @Query private var allSalarySnapshots: [CompanySalarySnapshot]
    @Query(sort: \ImportedNetworkConnection.updatedAt, order: .reverse)
    private var importedConnections: [ImportedNetworkConnection]
    @Query(sort: \CompanyAlias.updatedAt, order: .reverse)
    private var companyAliases: [CompanyAlias]
    @Query(sort: \InterviewLearningSnapshot.generatedAt, order: .reverse)
    private var interviewLearningSnapshots: [InterviewLearningSnapshot]
    @Query(sort: \RejectionLearningSnapshot.generatedAt, order: .reverse)
    private var rejectionLearningSnapshots: [RejectionLearningSnapshot]
    @Bindable var application: JobApplication
    var onClose: (() -> Void)? = nil
    var onSelectContact: ((Contact) -> Void)? = nil
    var pendingNotificationOpenRequest: NotificationOpenRequest? = nil
    var onHandledNotificationOpenRequest: (() -> Void)? = nil

    @State private var viewModel = ApplicationDetailViewModel()
    @State private var showingEditSheet = false
    @State private var showingManageContacts = false
    @State private var showingActivityEditor = false
    @State private var draftActivityKind: ApplicationActivityKind = .note
    @State private var editingActivity: ApplicationActivity?
    @State private var showingTaskEditor = false
    @State private var editingTask: ApplicationTask?
    @State private var showingDeleteAlert = false
    @State private var showingInterviewPrep = false
    @State private var showingInterviewLearnings = false
    @State private var selectedRejectionActivityForLog: ApplicationActivity?
    @State private var showingFollowUpDrafter = false
    @State private var draftingFollowUpStep: FollowUpStep?
    @State private var showingCoverLetterEditor = false
    @State private var selectedReferralConnection: ImportedNetworkConnection?
    @State private var showingTailorResume = false
    @State private var resumeTailoringMode: ResumeTailoringMode = .standard
    @State private var resumeSeededPatches: [ResumePatch] = []
    @State private var showingCompanyWorkspace = false
    @State private var companyWorkspaceTab: CompanyWorkspaceTab = .overview
    @State private var actionErrorMessage: String?
    @State private var descriptionDenoiseViewModel: JobDescriptionDenoiseViewModel
    @State private var checklistSuggestionsViewModel: ChecklistSuggestionsViewModel
    @State private var marketDataViewModel: ApplicationMarketDataViewModel
    @State private var selectedInterviewActivityForDebrief: ApplicationActivity?
    @State private var rejectionLearningsViewModel: RejectionLearningsViewModel?
    @State private var settingsViewModel = SettingsViewModel()
    @State private var showingSkillAddition = false
    @State private var showingPrepPlan = false
    @State private var skillAdditionPrefilledSkill = ""
    @State private var showAllSections = false
    @State private var taskSegment: TaskSegment = .smart
    @State private var selectedTab: ApplicationTab = .overview
    /// True once the tab control has scrolled under the top bar; it then pins and the header collapses.
    @State private var tabsPinned = false
    @State private var showsMoreDetails = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    private enum TaskSegment: String, CaseIterable {
        case smart = "Smart"
        case manual = "Manual"
    }

    init(
        application: JobApplication,
        onClose: (() -> Void)? = nil,
        onSelectContact: ((Contact) -> Void)? = nil,
        pendingNotificationOpenRequest: NotificationOpenRequest? = nil,
        onHandledNotificationOpenRequest: (() -> Void)? = nil
    ) {
        self.application = application
        self.onClose = onClose
        self.onSelectContact = onSelectContact
        self.pendingNotificationOpenRequest = pendingNotificationOpenRequest
        self.onHandledNotificationOpenRequest = onHandledNotificationOpenRequest
        _descriptionDenoiseViewModel = State(
            initialValue: JobDescriptionDenoiseViewModel(
                application: application,
                settingsViewModel: SettingsViewModel()
            )
        )
        _checklistSuggestionsViewModel = State(
            initialValue: ChecklistSuggestionsViewModel(
                application: application,
                settingsViewModel: SettingsViewModel()
            )
        )
        _marketDataViewModel = State(
            initialValue: ApplicationMarketDataViewModel(
                settingsViewModel: SettingsViewModel()
            )
        )
    }

    private var referralSuggestions: [NetworkReferralSuggestion] {
        (try? NetworkReferralMatchingService.suggestions(
            for: application,
            connections: importedConnections,
            aliases: companyAliases
        )) ?? []
    }

    private var referralSectionShouldShow: Bool {
        !referralSuggestions.isEmpty || !application.sortedReferralAttempts.isEmpty
    }

    // MARK: - Section Visibility

    private enum DetailSection {
        case interviewProgress, timeline, jobMatch, atsCompatibility
        case contacts, referralTracker, resumePanel, tasks, smartFollowUp
        case rejectionAnalysis, interviewLearnings, marketData
    }

    private func shouldShow(_ section: DetailSection) -> Bool {
        if showAllSections { return true }
        let status = application.status
        switch section {
        case .interviewProgress:
            return status == .interviewing || status == .offered || status == .rejected
        case .timeline:
            return status != .saved
        case .jobMatch:
            return status == .saved || status == .applied || status == .interviewing
        case .atsCompatibility:
            return status == .saved || status == .applied
        case .contacts:
            return !application.sortedContactLinks.isEmpty || (status != .saved && status != .rejected)
        case .referralTracker:
            return status == .saved || status == .applied
        case .resumePanel:
            return status != .rejected
        case .tasks:
            return status != .rejected
        case .smartFollowUp:
            return status != .saved && status != .rejected
        case .rejectionAnalysis:
            return status == .rejected || application.latestRejectionLog != nil
        case .interviewLearnings:
            return status == .interviewing || status == .offered || status == .rejected
        case .marketData:
            return status != .saved
        }
    }

    private var marketDataBaseCurrency: Currency {
        settingsViewModel.analyticsBaseCurrency
    }

    private var marketDataRefreshKey: String {
        let applicationMaxUpdated = allApplications.map(\.updatedAt).max()?.timeIntervalSinceReferenceDate ?? 0
        let snapshotMaxUpdated = allSalarySnapshots.map(\.updatedAt).max()?.timeIntervalSinceReferenceDate ?? 0
        return [
            application.id.uuidString,
            String(application.updatedAt.timeIntervalSinceReferenceDate),
            String(allApplications.count),
            String(applicationMaxUpdated),
            String(allSalarySnapshots.count),
            String(snapshotMaxUpdated),
            marketDataBaseCurrency.rawValue
        ].joined(separator: "|")
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if selectedTab == .overview {
                        overviewHeader
                    }
                    tabControl
                        .opacity(tabsPinned ? 0 : 1)
                        .accessibilityHidden(tabsPinned)
                        .onGeometryChange(for: Bool.self) { proxy in
                            proxy.frame(in: .named("applicationScroll")).minY < 0
                        } action: { pinned in
                            if pinned != tabsPinned { tabsPinned = pinned }
                        }
                    tabContent
                    hiddenSectionsHint
                }
                .padding(.horizontal, DesignSystem.dense(20, mac: 24))
                .padding(.top, DesignSystem.Spacing.sm)
                .padding(.bottom, DesignSystem.Spacing.lg)
            }
            .coordinateSpace(name: "applicationScroll")
            .overlay(alignment: .top) {
                if tabsPinned {
                    tabControl
                        .padding(.horizontal, DesignSystem.dense(20, mac: 24))
                        .padding(.bottom, DesignSystem.Spacing.sm)
                        .background(DesignSystem.dense(DesignSystem.Colors.ground, mac: DesignSystem.Colors.surface))
                }
            }
            #if os(macOS)
            macActionBar
            #endif
        }
        .background(DesignSystem.dense(DesignSystem.Colors.ground, mac: DesignSystem.Colors.surface).ignoresSafeArea())
        #if os(iOS)
        .safeAreaInset(edge: .bottom, spacing: 0) { phoneActionBar }
        .toolbar(.hidden, for: .navigationBar)
        #endif
        .navigationTitle("")
        .sheet(isPresented: $showingEditSheet) {
            EditApplicationView(application: application)
        }
        .sheet(isPresented: $showingManageContacts) {
            ManageApplicationContactsView(application: application)
        }
        .sheet(isPresented: $showingActivityEditor) {
            ActivityEditorView(
                application: application,
                defaultKind: draftActivityKind
            )
        }
        .sheet(item: $editingActivity) { activity in
            ActivityEditorView(application: application, activityToEdit: activity)
        }
        .sheet(isPresented: $showingTaskEditor) {
            ApplicationTaskEditorView(application: application)
        }
        .sheet(item: $editingTask) { task in
            ApplicationTaskEditorView(application: application, taskToEdit: task)
        }
        .sheet(isPresented: $showingTailorResume) {
            ResumeTailoringView(
                application: application,
                mode: resumeTailoringMode,
                seededPatches: resumeSeededPatches
            )
        }
        .sheet(isPresented: $showingSkillAddition) {
            if let masterRevision = try? ResumeStoreService.currentMasterRevision(in: modelContext) {
                SkillAdditionSheet(
                    resumeJSON: masterRevision.rawJSON,
                    application: application,
                    settingsViewModel: settingsViewModel,
                    prefilledSkill: skillAdditionPrefilledSkill,
                    missingSkills: application.matchAssessment?.missingSkills ?? []
                ) { patches, scope in
                    if scope == .jobOnly, !patches.isEmpty {
                        resumeTailoringMode = .skillAddition
                        resumeSeededPatches = patches
                        showingTailorResume = true
                    }
                }
            }
        }
        .sheet(isPresented: $showingPrepPlan) {
            PrepPlanSheet(application: application, settingsViewModel: settingsViewModel)
        }
        .sheet(isPresented: $showingInterviewPrep) {
            InterviewPrepView(
                viewModel: InterviewPrepViewModel(
                    application: application,
                    settingsViewModel: SettingsViewModel(),
                    modelContext: modelContext
                )
            )
        }
        .sheet(item: $selectedInterviewActivityForDebrief) { activity in
            InterviewDebriefSheet(
                viewModel: InterviewDebriefViewModel(
                    activity: activity,
                    application: application,
                    modelContext: modelContext
                )
            )
        }
        .sheet(item: $selectedRejectionActivityForLog) { activity in
            RejectionLogSheet(
                viewModel: RejectionLogEditorViewModel(
                    activity: activity,
                    application: application,
                    modelContext: modelContext,
                    settingsViewModel: SettingsViewModel()
                ),
                onSaved: {
                    rejectionLearningsViewModel?.load()
                }
            )
        }
        .sheet(isPresented: $showingInterviewLearnings) {
            InterviewLearningsView(
                viewModel: InterviewLearningsViewModel(
                    settingsViewModel: SettingsViewModel(),
                    modelContext: modelContext
                )
            )
        }
        .sheet(isPresented: $showingFollowUpDrafter, onDismiss: {
            draftingFollowUpStep = nil
        }) {
            FollowUpDrafterView(
                viewModel: FollowUpDrafterViewModel(
                    application: application,
                    settingsViewModel: SettingsViewModel(),
                    modelContext: modelContext,
                    followUpStep: draftingFollowUpStep
                )
            )
        }
        .sheet(item: $selectedReferralConnection) { connection in
            ReferralRequestDraftView(
                viewModel: ReferralRequestViewModel(
                    application: application,
                    importedConnection: connection,
                    settingsViewModel: SettingsViewModel(),
                    modelContext: modelContext
                )
            )
        }
        .sheet(isPresented: $showingCoverLetterEditor) {
            CoverLetterEditorView(
                viewModel: CoverLetterEditorViewModel(
                    application: application,
                    settingsViewModel: SettingsViewModel(),
                    modelContext: modelContext
                )
            )
        }
        .sheet(isPresented: $showingCompanyWorkspace) {
            if let company = application.company {
                CompanyWorkspaceView(
                    application: application,
                    company: company,
                    initialTab: companyWorkspaceTab,
                    detailViewModel: viewModel,
                    settingsViewModel: SettingsViewModel()
                )
            } else {
                ContentUnavailableView(
                    "Company unavailable",
                    systemImage: "building.2",
                    description: Text("Pipeline could not load the shared company profile for this application.")
                )
                .padding()
            }
        }
        .sheet(
            isPresented: Binding(
                get: { descriptionDenoiseViewModel.isShowingReview },
                set: { isPresented in
                    if !isPresented {
                        descriptionDenoiseViewModel.dismissReview()
                    }
                }
            )
        ) {
            JobDescriptionDenoiseReviewSheet(
                originalDescription: descriptionDenoiseViewModel.originalDescription ?? "",
                cleanedDescription: descriptionDenoiseViewModel.cleanedDescription ?? "",
                onCancel: {
                    descriptionDenoiseViewModel.dismissReview()
                },
                onReplace: {
                    descriptionDenoiseViewModel.applyReplacement()
                }
            )
        }
        .alert("Delete application", isPresented: $showingDeleteAlert) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                do {
                    try viewModel.delete(application, context: modelContext)
                    onClose?()
                } catch {
                    actionErrorMessage = error.localizedDescription
                }
            }
        } message: {
            Text("Are you sure you want to delete this application? This action cannot be undone.")
        }
        .alert("Action failed", isPresented: Binding(
            get: { actionErrorMessage != nil },
            set: { if !$0 { actionErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(actionErrorMessage ?? "An unknown error occurred.")
        }
        .onChange(of: descriptionDenoiseViewModel.error) { _, newValue in
            guard let newValue else { return }
            actionErrorMessage = newValue
            descriptionDenoiseViewModel.clearError()
        }
        .onChange(of: checklistSuggestionsViewModel.error) { _, newValue in
            guard let newValue else { return }
            actionErrorMessage = newValue
            checklistSuggestionsViewModel.clearError()
        }
        .task(id: application.id) {
            rejectionLearningsViewModel = RejectionLearningsViewModel(
                settingsViewModel: SettingsViewModel(),
                modelContext: modelContext
            )
            rejectionLearningsViewModel?.load()
            descriptionDenoiseViewModel.setModelContext(modelContext)
            checklistSuggestionsViewModel.setModelContext(modelContext)
            if application.company == nil {
                do {
                    _ = try viewModel.ensureCompanyProfile(for: application, context: modelContext)
                } catch {
                    actionErrorMessage = error.localizedDescription
                }
            }

            do {
                try ApplicationChecklistService().sync(for: application, trigger: .detailViewed, in: modelContext)
                Task { @MainActor in
                    await NotificationService.shared.syncReminderState(for: application)
                }
            } catch {
                actionErrorMessage = error.localizedDescription
            }
            handlePendingOpenRequestIfNeeded()
        }
        .task(id: marketDataRefreshKey) {
            await marketDataViewModel.refresh(
                for: application,
                applications: allApplications,
                salarySnapshots: allSalarySnapshots,
                baseCurrency: marketDataBaseCurrency
            )
            if let error = marketDataViewModel.error {
                actionErrorMessage = error
                marketDataViewModel.error = nil
            }
        }
        .onChange(of: pendingNotificationOpenRequest) { _, _ in
            handlePendingOpenRequestIfNeeded()
        }
    }

    private func openCompanyWorkspace(_ tab: CompanyWorkspaceTab) {
        do {
            _ = try viewModel.ensureCompanyProfile(for: application, context: modelContext)
            companyWorkspaceTab = tab
            showingCompanyWorkspace = true
        } catch {
            actionErrorMessage = error.localizedDescription
        }
    }

    private func openChecklistAction(for task: ApplicationTask) {
        switch task.actionKind {
        case .none:
            break
        case .resumeTailoring:
            resumeSeededPatches = []
            resumeTailoringMode = .standard
            showingTailorResume = true
        case .coverLetter:
            showingCoverLetterEditor = true
        case .companyResearch:
            openCompanyWorkspace(.research)
        case .manageContacts:
            showingManageContacts = true
        case .interviewPrep:
            showingInterviewPrep = true
        case .followUpDrafter:
            showingFollowUpDrafter = true
        case .salaryComparison:
            openCompanyWorkspace(.salary)
        }
    }

    private func openATSQuickFixes(for assessment: ATSCompatibilityAssessment) {
        do {
            guard let masterRevision = try ResumeStoreService.currentMasterRevision(
                in: modelContext
            ) else {
                actionErrorMessage = ATSBlockedReason.missingResumeSource.message
                return
            }

            let result = try ATSCompatibilityQuickFixService.makeSkillPromotionPatches(
                assessment: assessment,
                resumeJSON: masterRevision.rawJSON
            )

            guard !result.patches.isEmpty else {
                actionErrorMessage = "No deterministic ATS quick fixes are available for this resume yet."
                return
            }

            resumeSeededPatches = result.patches
            resumeTailoringMode = .atsQuickFixes(
                ATSQuickFixContext(
                    assessment: assessment,
                    unsupportedKeywords: result.unsupportedKeywords
                )
            )
            showingTailorResume = true
        } catch {
            actionErrorMessage = error.localizedDescription
        }
    }

    private func promoteReferralSuggestion(_ suggestion: NetworkReferralSuggestion) {
        do {
            guard let connection = try NetworkReferralMatchingService.connection(
                id: suggestion.connectionID,
                in: modelContext
            ) else {
                return
            }

            _ = try NetworkReferralMatchingService.promote(connection: connection, in: modelContext)
        } catch {
            actionErrorMessage = error.localizedDescription
        }
    }

    private func linkReferralSuggestion(_ suggestion: NetworkReferralSuggestion) {
        do {
            guard let connection = try NetworkReferralMatchingService.connection(
                id: suggestion.connectionID,
                in: modelContext
            ) else {
                return
            }

            let contact = try NetworkReferralMatchingService.promote(connection: connection, in: modelContext)
            try viewModel.linkContact(
                contact,
                to: application,
                role: .referrer,
                markPrimary: false,
                context: modelContext
            )
        } catch {
            actionErrorMessage = error.localizedDescription
        }
    }

    private func askReferralSuggestion(_ suggestion: NetworkReferralSuggestion) {
        do {
            selectedReferralConnection = try NetworkReferralMatchingService.connection(
                id: suggestion.connectionID,
                in: modelContext
            )
        } catch {
            actionErrorMessage = error.localizedDescription
        }
    }

    private func dismissReferralSuggestion(_ suggestion: NetworkReferralSuggestion) {
        do {
            guard let connection = try NetworkReferralMatchingService.connection(
                id: suggestion.connectionID,
                in: modelContext
            ) else {
                return
            }

            try NetworkReferralMatchingService.setIgnored(true, for: connection, in: modelContext)
        } catch {
            actionErrorMessage = error.localizedDescription
        }
    }

    private func updateReferralAttempt(
        _ attempt: ReferralAttempt,
        status: ReferralAttemptStatus
    ) {
        do {
            let followUpNeededAt: Date?
            if status == .pending {
                followUpNeededAt = application.nextFollowUpDate ??
                    Calendar.current.date(byAdding: .day, value: 7, to: Date())
            } else {
                followUpNeededAt = nil
            }

            try ReferralAttemptService.updateStatus(
                status,
                for: attempt,
                followUpNeededAt: followUpNeededAt,
                in: modelContext
            )
        } catch {
            actionErrorMessage = error.localizedDescription
        }
    }

    private var latestInterviewActivity: ApplicationActivity? {
        application.sortedInterviewActivities.first
    }

    private var latestInterviewNeedingDebrief: ApplicationActivity? {
        application.pendingInterviewDebriefs.first
    }

    private func openDebrief(for activity: ApplicationActivity) {
        selectedInterviewActivityForDebrief = activity
    }

    private func handlePendingOpenRequestIfNeeded() {
        guard let pendingNotificationOpenRequest,
              pendingNotificationOpenRequest.applicationID == application.id else {
            return
        }

        switch pendingNotificationOpenRequest.kind {
        case .interviewDebrief:
            if let activityID = pendingNotificationOpenRequest.interviewActivityID,
               let activity = application.sortedInterviewActivities.first(where: { $0.id == activityID }) {
                selectedInterviewActivityForDebrief = activity
            } else if let latestInterviewNeedingDebrief {
                selectedInterviewActivityForDebrief = latestInterviewNeedingDebrief
            }
        case .interviewPrepBrief:
            if pendingNotificationOpenRequest.interviewActivityID != nil {
                showingInterviewPrep = true
            }
        case .weeklyDigest:
            break
        case .applyQueue:
            break
        }

        onHandledNotificationOpenRequest?()
    }

    // MARK: - Header and bars

    private func changeStatus(_ status: ApplicationStatus) {
        do {
            let result = try viewModel.updateStatus(status, for: application, context: modelContext)
            if result.needsRejectionLogPrompt, let activityID = result.statusActivityID {
                selectedRejectionActivityForLog = application.sortedActivities.first(where: { $0.id == activityID })
            }
        } catch {
            actionErrorMessage = error.localizedDescription
        }
    }

    private func perform(_ work: () throws -> Void) {
        do {
            try work()
        } catch {
            actionErrorMessage = error.localizedDescription
        }
    }

    private func close() {
        if let onClose { onClose() } else { dismiss() }
    }

    private var postingURL: URL? {
        application.jobURL.flatMap { URL(string: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    @ViewBuilder
    private var topBar: some View {
        #if os(macOS)
        HStack(spacing: 4) {
            IconButton(icon: .edit, label: "Edit application", flat: true) { showingEditSheet = true }
                .accessibilityIdentifier("edit-application")
            if application.status != .archived {
                IconButton(icon: .archive, label: "Archive", flat: true) {
                    perform { try viewModel.archive(application, context: modelContext) }
                }
            }
            if let postingURL {
                Link(destination: postingURL) {
                    Icon(.openExternal, size: 17).foregroundStyle(DesignSystem.Colors.ink).frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
                .help("Open the job posting")
                .accessibilityLabel("Open the job posting")
            }
            Spacer()
            moreMenu
            IconButton(icon: .close, label: "Close details", flat: true) { close() }
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 4)
        #else
        HStack(spacing: DesignSystem.Spacing.ms) {
            IconButton(icon: .back, label: "Back") { close() }
            VStack(spacing: 1) {
                if selectedTab != .overview || tabsPinned {
                    Text(application.role)
                        .typography(.headline)
                        .foregroundStyle(DesignSystem.Colors.ink)
                        .lineLimit(1)
                    compactSubtitle
                }
            }
            .frame(maxWidth: .infinity)
            .animation(.easeInOut(duration: 0.2), value: tabsPinned)
            moreMenu
        }
        .padding(.horizontal, DesignSystem.Spacing.margin)
        .padding(.top, DesignSystem.Spacing.ms)
        .padding(.bottom, DesignSystem.Spacing.sm)
        #endif
    }

    private var tabControl: some View {
        SegmentedControl(selection: $selectedTab, options: ApplicationTab.allCases.map { ($0, $0.title) })
    }

    private var compactSubtitle: some View {
        (Text(application.companyName + " · ").foregroundColor(DesignSystem.Colors.ink2)
            + Text(application.status.displayName)
                .foregroundColor(DesignSystem.Stage(application.status)?.text ?? DesignSystem.Colors.ink2)
                .fontWeight(.semibold))
            .typography(.footnote)
            .lineLimit(1)
    }

    private var moreMenu: some View {
        Menu {
            Button { showingEditSheet = true } label: { Label("Edit application", systemImage: "pencil") }
            Menu("Priority") {
                ForEach(Priority.allCases) { priority in
                    Button {
                        perform { try viewModel.updatePriority(priority, for: application, context: modelContext) }
                    } label: {
                        if priority == application.priority {
                            Label(priority.displayName, systemImage: "checkmark")
                        } else {
                            Text(priority.displayName)
                        }
                    }
                }
            }
            if application.status == .saved {
                Button {
                    perform { try viewModel.setApplyQueueMembership(!application.isQueuedForApplyLater, for: application, context: modelContext) }
                } label: {
                    Label(
                        application.isQueuedForApplyLater ? "Remove from apply queue" : "Add to apply queue",
                        systemImage: application.isQueuedForApplyLater ? "bookmark.slash" : "bookmark"
                    )
                }
            }
            if let postingURL {
                Link(destination: postingURL) { Label("Open the job posting", systemImage: "arrow.up.right") }
            }
            Divider()
            Button {
                showAllSections.toggle()
            } label: {
                Label(showAllSections ? "Show fewer sections" : "Show all sections", systemImage: "rectangle.stack")
            }
            Divider()
            if application.status != .archived {
                Button {
                    perform { try viewModel.archive(application, context: modelContext) }
                } label: {
                    Label("Archive", systemImage: "archivebox")
                }
            }
            Button(role: .destructive) { showingDeleteAlert = true } label: {
                Label("Delete application", systemImage: "trash")
            }
        } label: {
            Icon(.more, size: DesignSystem.dense(22, mac: 17))
                .foregroundStyle(DesignSystem.Colors.ink)
                .frame(width: DesignSystem.dense(44, mac: 30), height: DesignSystem.dense(44, mac: 30))
                .background {
                    #if os(iOS)
                    Circle().fill(.ultraThinMaterial)
                    Circle().fill(DesignSystem.Colors.glass)
                    #endif
                }
                .overlay {
                    #if os(iOS)
                    Circle().stroke(DesignSystem.Colors.line, lineWidth: 1)
                    #endif
                }
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("More actions")
        .accessibilityIdentifier("more-actions")
    }

    @ViewBuilder
    private var overviewHeader: some View {
        ApplicationTitleBlock(application: application)
        ApplicationStageCard(
            application: application,
            onStatusChange: changeStatus,
            onInterviewStageChange: { stage in
                perform { try viewModel.updateInterviewStage(stage, for: application, context: modelContext) }
            }
        )
        if application.needsDetails {
            NeedsDetailsCard(application: application, settingsViewModel: settingsViewModel)
        }
        if let next = ApplicationNext(application) {
            ApplicationNextPanel(
                next: next,
                onInterviewPrep: { showingInterviewPrep = true },
                onDraftFollowUp: {
                    draftingFollowUpStep = application.activeFollowUpSteps.first
                    showingFollowUpDrafter = true
                }
            )
        }
    }

    @ViewBuilder
    private var aiToolsMenuItems: some View {
        if application.status == .interviewing {
            if let latestInterviewNeedingDebrief {
                Button {
                    openDebrief(for: latestInterviewNeedingDebrief)
                } label: {
                    Label("Debrief latest", systemImage: "square.and.pencil")
                }
            }
            Button {
                showingInterviewPrep = true
            } label: {
                Label("Interview prep", systemImage: "sparkles")
            }
        }
        if !application.sortedInterviewActivities.isEmpty {
            Button {
                showingInterviewLearnings = true
            } label: {
                Label("Interview learnings", systemImage: "brain")
            }
        }
        Button {
            draftingFollowUpStep = nil
            showingFollowUpDrafter = true
        } label: {
            Label("Follow up", systemImage: "envelope.badge")
        }
        Button {
            showingCoverLetterEditor = true
        } label: {
            Label("Cover letter", systemImage: "doc.text")
        }
    }

    private var logActivityButton: some View {
        Button {
            draftActivityKind = .interview
            showingActivityEditor = true
        } label: {
            HStack(spacing: DesignSystem.Spacing.sm) {
                Icon(.add, size: 18)
                Text("Log activity")
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.ink)
        .accessibilityIdentifier("log-activity")
    }

    #if os(iOS)
    /// The floating bar: log activity, AI tools, edit and archive.
    private var phoneActionBar: some View {
        HStack(spacing: 4) {
            logActivityButton
                .controlSize(.large)
            Menu { aiToolsMenuItems } label: {
                Icon(.ai).foregroundStyle(DesignSystem.Colors.ink).frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("AI tools")
            .accessibilityIdentifier("AI tools")
            IconButton(icon: .edit, label: "Edit application", flat: true) { showingEditSheet = true }
                .accessibilityIdentifier("edit-application")
            if application.status != .archived {
                IconButton(icon: .archive, label: "Archive", flat: true) {
                    perform { try viewModel.archive(application, context: modelContext) }
                }
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, 10)
        .frame(height: 62)
        .background {
            Capsule().fill(.ultraThinMaterial)
            Capsule().fill(DesignSystem.Colors.glass)
        }
        .overlay(Capsule().stroke(DesignSystem.Colors.line, lineWidth: 1))
        .shadow(color: Color(hex: 0x0E1116, alpha: 0.24), radius: 16, y: 12)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .padding(.horizontal, DesignSystem.Spacing.margin)
        .padding(.bottom, DesignSystem.Spacing.sm)
    }
    #endif

    #if os(macOS)
    private var macActionBar: some View {
        HStack(spacing: DesignSystem.Spacing.sm) {
            logActivityButton
            Menu { aiToolsMenuItems } label: {
                HStack(spacing: 6) {
                    Icon(.ai, size: 16)
                    Text("AI tools")
                }
            }
            .menuStyle(.button)
            .buttonStyle(.quiet)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityIdentifier("AI tools")
        }
        .padding(.horizontal, 24)
        .padding(.vertical, DesignSystem.Spacing.md)
        .overlay(alignment: .top) { Hairline().padding(.horizontal, 24) }
    }
    #endif

    // MARK: - Tabs

    @ViewBuilder
    private var tabContent: some View {
        switch selectedTab {
        case .overview: overviewTab
        case .activity: activityTab
        case .match: matchTab
        case .people: peopleTab
        case .docs: docsTab
        }
    }

    /// Sections a tab holds that the current status hides.
    private func hiddenSections(for tab: ApplicationTab) -> [DetailSection] {
        let sections: [DetailSection]
        switch tab {
        case .overview: sections = [.tasks]
        case .activity: sections = [.smartFollowUp, .timeline, .interviewLearnings, .rejectionAnalysis]
        case .match: sections = [.jobMatch, .atsCompatibility, .marketData]
        case .people: sections = [.contacts, .referralTracker]
        case .docs: sections = [.resumePanel]
        }
        return sections.filter { !shouldShow($0) }
    }

    @ViewBuilder
    private var hiddenSectionsHint: some View {
        let hidden = hiddenSections(for: selectedTab).count
        if hidden > 0 {
            Button {
                showAllSections = true
            } label: {
                Text("\(hidden) section\(hidden == 1 ? " is" : "s are") hidden for \(application.status.displayName.lowercased()) applications. Show all sections")
                    .typography(.footnote)
                    .foregroundStyle(DesignSystem.Colors.ink2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, DesignSystem.Spacing.sm)
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private var overviewTab: some View {
        VStack(alignment: .leading, spacing: 0) {
            ApplicationFactsGrid(application: application)
            Button {
                showsMoreDetails.toggle()
            } label: {
                HStack(spacing: 4) {
                    Text(showsMoreDetails ? "Fewer details" : "More details")
                    Icon(.forward, size: 12).rotationEffect(.degrees(showsMoreDetails ? 90 : 0))
                }
                .typography(.body)
                .fontWeight(.semibold)
                .foregroundStyle(DesignSystem.Colors.ink2)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("more-details")
            if showsMoreDetails {
                JobDetailFieldsView(application: application, showsSnapshot: false)
            }
        }

        if let assessment = application.matchAssessment, assessment.status == .ready, assessment.overallScore != nil {
            ApplicationMatchSummary(assessment: assessment) { selectedTab = .match }
        }

        if shouldShow(.timeline) {
            ApplicationLatestActivity(activities: application.sortedActivities) { selectedTab = .activity }
        }

        if shouldShow(.tasks) {
            VStack(alignment: .leading, spacing: 12) {
                ApplicationSectionHeader(title: "Tasks") {
                    Picker("", selection: $taskSegment) {
                        ForEach(TaskSegment.allCases, id: \.self) { segment in
                            Text(segment.rawValue).tag(segment)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 160)
                }
                switch taskSegment {
                case .smart:
                    ApplicationChecklistSection(
                        application: application,
                        viewModel: viewModel,
                        onEditTask: { task in
                            editingTask = task
                        },
                        onOpenTaskAction: { task in
                            openChecklistAction(for: task)
                        },
                        onError: { message in
                            actionErrorMessage = message
                        }
                    )
                    ApplicationChecklistSuggestionsSection(
                        viewModel: checklistSuggestionsViewModel
                    )
                case .manual:
                    ApplicationTasksSection(
                        application: application,
                        viewModel: viewModel,
                        onAddTask: {
                            showingTaskEditor = true
                        },
                        onEditTask: { task in
                            editingTask = task
                        },
                        onError: { message in
                            actionErrorMessage = message
                        }
                    )
                }
            }
        }

        if let description = application.jobDescription?.trimmingCharacters(in: .whitespacesAndNewlines), !description.isEmpty {
            ApplicationLinkRow(
                icon: .resume,
                title: "Job description",
                subtitle: description.replacingOccurrences(of: "\n", with: " ")
            ) {
                selectedTab = .docs
            }
        }
    }

    @ViewBuilder
    private var activityTab: some View {
        if shouldShow(.smartFollowUp) {
            SmartFollowUpSection(
                application: application,
                viewModel: viewModel,
                onGenerate: { step in
                    draftingFollowUpStep = step
                    showingFollowUpDrafter = true
                },
                onError: { message in
                    actionErrorMessage = message
                }
            )
        }

        if shouldShow(.timeline) {
            ApplicationTimelineView(
                activities: application.sortedActivities,
                onAddActivity: { kind in
                    draftActivityKind = kind
                    showingActivityEditor = true
                },
                onEditActivity: { activity in
                    editingActivity = activity
                },
                onDeleteActivity: { activity in
                    perform { try viewModel.deleteActivity(activity, from: application, context: modelContext) }
                },
                onDebrief: { activity in
                    openDebrief(for: activity)
                }
            )
        }

        if shouldShow(.interviewLearnings) && !application.sortedInterviewActivities.isEmpty {
            InterviewLearningsSection(
                application: application,
                applications: allApplications,
                latestSnapshot: interviewLearningSnapshots.first,
                onDebriefLatest: {
                    if let latestInterviewNeedingDebrief {
                        openDebrief(for: latestInterviewNeedingDebrief)
                    } else if let latestInterviewActivity {
                        openDebrief(for: latestInterviewActivity)
                    }
                },
                onViewLearnings: {
                    showingInterviewLearnings = true
                }
            )
        }

        if !shouldShow(.rejectionAnalysis) && shouldShow(.interviewLearnings) && !application.sortedInterviewActivities.isEmpty {
            Text("If an application is rejected, its rejection log and analysis appear here.")
                .typography(.caption)
                .foregroundStyle(DesignSystem.Colors.ink3)
                .padding(.horizontal, 4)
        }

        if shouldShow(.rejectionAnalysis) {
            RejectionAnalysisSection(
                application: application,
                latestSnapshot: rejectionLearningSnapshots.first,
                recoverySuggestions: RejectionRecoveryService.suggestions(
                    for: application,
                    among: allApplications
                ),
                hasConfiguredAI: rejectionLearningsViewModel?.hasConfiguredAI ?? false,
                isAnalyzing: rejectionLearningsViewModel?.isAnalyzing ?? false,
                onFillLog: {
                    if let latestRejectionActivity = application.latestRejectionActivity {
                        selectedRejectionActivityForLog = latestRejectionActivity
                    }
                },
                onAnalyze: {
                    Task {
                        await rejectionLearningsViewModel?.refresh()
                        if let error = rejectionLearningsViewModel?.error {
                            actionErrorMessage = error
                            rejectionLearningsViewModel?.error = nil
                        }
                    }
                }
            )
        }
    }

    @ViewBuilder
    private var matchTab: some View {
        if shouldShow(.jobMatch) {
            JobMatchSection(
                application: application,
                settingsViewModel: SettingsViewModel(),
                onAddMissingSkill: { skill in
                    skillAdditionPrefilledSkill = skill
                    showingSkillAddition = true
                },
                onOpenPrepPlan: {
                    showingPrepPlan = true
                }
            )
        }

        if shouldShow(.atsCompatibility) {
            if shouldShow(.jobMatch) { Hairline() }
            ATSCompatibilitySection(
                application: application,
                settingsViewModel: settingsViewModel,
                onGenerateFixes: { assessment in
                    resumeSeededPatches = []
                    resumeTailoringMode = .atsFixes(ATSFixContext(assessment: assessment))
                    showingTailorResume = true
                },
                onGenerateQuickFixes: { assessment in
                    openATSQuickFixes(for: assessment)
                }
            )
        }

        if shouldShow(.marketData) {
            if shouldShow(.jobMatch) || shouldShow(.atsCompatibility) { Hairline() }
            ApplicationMarketDataSection(
                application: application,
                viewModel: marketDataViewModel,
                onSeniorityChange: { seniority in
                    perform { try viewModel.updateSeniorityOverride(seniority, for: application, context: modelContext) }
                },
                onGenerateNegotiation: {
                    Task {
                        await marketDataViewModel.generateNegotiation(for: application)
                        if let error = marketDataViewModel.error {
                            actionErrorMessage = error
                            marketDataViewModel.error = nil
                        }
                    }
                }
            )
        }
    }

    @ViewBuilder
    private var peopleTab: some View {
        if shouldShow(.contacts) {
            ApplicationContactsSection(
                application: application,
                onManageContacts: {
                    showingManageContacts = true
                },
                onSelectContact: onSelectContact
            )
        }

        if shouldShow(.referralTracker) && referralSectionShouldShow {
            ReferralTrackerSection(
                suggestions: referralSuggestions,
                attempts: application.sortedReferralAttempts,
                onPromote: { suggestion in
                    promoteReferralSuggestion(suggestion)
                },
                onLink: { suggestion in
                    linkReferralSuggestion(suggestion)
                },
                onAsk: { suggestion in
                    askReferralSuggestion(suggestion)
                },
                onDismiss: { suggestion in
                    dismissReferralSuggestion(suggestion)
                },
                onStatusChange: { attempt, status in
                    updateReferralAttempt(attempt, status: status)
                }
            )
        }

        ApplicationCompanySection(
            application: application,
            onOpenWorkspace: { tab in
                openCompanyWorkspace(tab)
            }
        )
    }

    @ViewBuilder
    private var docsTab: some View {
        if shouldShow(.resumePanel) {
            JobResumePanel(application: application)
        }

        if shouldShow(.resumePanel) { Hairline() }

        VStack(alignment: .leading, spacing: DesignSystem.Spacing.ms) {
            ApplicationSectionHeader(title: "Cover letter")
            ApplicationLinkRow(
                icon: .ai,
                title: application.coverLetterDraft == nil ? "Write a cover letter" : "Open the cover letter",
                subtitle: "For \(application.companyName) · \(application.role)"
            ) {
                showingCoverLetterEditor = true
            }
            Text("Choose a tone: formal, conversational or enthusiastic. Any paragraph can be regenerated on its own.")
                .typography(.caption)
                .foregroundStyle(DesignSystem.Colors.ink3)
                .padding(.horizontal, 4)
        }

        Hairline()

        ApplicationOverviewNotesSection(
            application: application,
            viewModel: viewModel
        )

        if let description = application.jobDescription, !description.isEmpty {
            Hairline()
            JobDescriptionView(
                description: description,
                isDenoising: descriptionDenoiseViewModel.isLoading,
                onDenoise: {
                    Task {
                        await descriptionDenoiseViewModel.generateProposal()
                    }
                }
            )
        }

        if let urlString = application.jobURL, !urlString.isEmpty {
            JobPostingSection(urlString: urlString)
        }
    }
}

private struct ApplicationCompanySection: View {
    @Environment(\.openURL) private var openURL
    @Bindable var application: JobApplication
    let onOpenWorkspace: (CompanyWorkspaceTab) -> Void

    private var company: CompanyProfile? {
        application.company
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ApplicationSectionHeader(title: "Company")
            if let company {
                HStack(spacing: 12) {
                    Avatar(name: company.name)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(company.name)
                            .typography(.body)
                            .fontWeight(.semibold)
                            .foregroundStyle(DesignSystem.Colors.ink)
                        HStack(spacing: 8) {
                            if let rating = company.userRating {
                                ratingBar(rating)
                            }
                            Text(ratingLine(company))
                                .typography(.footnote)
                                .monospacedDigit()
                                .foregroundStyle(DesignSystem.Colors.ink2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityElement(children: .combine)

                Text(preferredSummary(company) ?? "No company summary yet. Run Research to gather a reusable company overview, source links, and salary signals.")
                    .typography(.body)
                    .foregroundStyle(preferredSummary(company) == nil ? DesignSystem.Colors.ink2 : DesignSystem.Colors.ink)
                    .lineLimit(4)

                if let facts = factsLine(company) {
                    Text(facts)
                        .typography(.caption)
                        .foregroundStyle(DesignSystem.Colors.ink3)
                }
            } else {
                Text("No shared company profile yet. Pipeline will create one automatically so notes, ratings, research, and salary comparisons can be reused across multiple applications at the same company.")
                    .typography(.footnote)
                    .foregroundStyle(DesignSystem.Colors.ink2)
            }
            actionButtons
        }
    }

    /// Five short dashes, ink up to the rating.
    private func ratingBar(_ rating: Int) -> some View {
        HStack(spacing: 3) {
            ForEach(1...5, id: \.self) { index in
                Capsule()
                    .fill(index <= rating ? DesignSystem.Colors.ink : DesignSystem.Colors.line2)
                    .frame(height: 4)
            }
        }
        .frame(width: 56)
        .accessibilityHidden(true)
    }

    private func ratingLine(_ company: CompanyProfile) -> String {
        let count = company.sortedApplications.count
        let applications = "\(count) application\(count == 1 ? "" : "s")"
        if let rating = company.userRating { return "rated \(rating) of 5 · \(applications)" }
        return applications
    }

    private func factsLine(_ company: CompanyProfile) -> String? {
        var parts: [String] = []
        if let industry = company.industry { parts.append(industry) }
        if let sizeBand = company.sizeBand { parts.append(sizeBand.title) }
        if let headquarters = company.headquarters { parts.append(headquarters) }
        if let websiteURL = company.websiteURL, let domain = URLHelpers.extractDomain(from: websiteURL) { parts.append(domain) }
        if let lastResearchedAt = company.lastResearchedAt {
            parts.append("researched " + lastResearchedAt.formatted(.dateTime.day().month(.abbreviated)))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func preferredSummary(_ company: CompanyProfile) -> String? {
        if let summary = company.lastResearchSummary?.trimmingCharacters(in: .whitespacesAndNewlines),
           !summary.isEmpty {
            return summary
        }

        if let notes = company.notesMarkdown?.trimmingCharacters(in: .whitespacesAndNewlines),
           !notes.isEmpty {
            return notes
        }

        return nil
    }

    private func openSources() {
        if let url = company?.sortedResearchSources.first?.normalizedURL {
            openURL(url)
            return
        }

        if let link = company?.sourceLinks.first,
           let url = URL(string: link) {
            openURL(url)
            return
        }

        onOpenWorkspace(.research)
    }

    private var actionButtons: some View {
        HStack(spacing: 8) {
            Button {
                onOpenWorkspace(.research)
            } label: {
                HStack(spacing: 6) { Icon(.ai, size: 14); Text("Research") }
            }
            Button("Edit") { onOpenWorkspace(.overview) }
                .accessibilityLabel("Edit company")
            Button("Open sources") { openSources() }
        }
        .buttonStyle(.quiet)
        .controlSize(.small)
        .interactiveHandCursor()
    }
}

private struct CompanyProfileDraft {
    var name: String
    var websiteURL: String
    var linkedInURL: String
    var glassdoorURL: String
    var levelsFYIURL: String
    var teamBlindURL: String
    var industry: String
    var headquarters: String
    var notesMarkdown: String
    var hasRating: Bool
    var rating: Int
    var sizeBand: CompanySizeBand?

    init(company: CompanyProfile) {
        name = company.name
        websiteURL = company.websiteURL ?? ""
        linkedInURL = company.linkedInURL ?? ""
        glassdoorURL = company.glassdoorURL ?? ""
        levelsFYIURL = company.levelsFYIURL ?? ""
        teamBlindURL = company.teamBlindURL ?? ""
        industry = company.industry ?? ""
        headquarters = company.headquarters ?? ""
        notesMarkdown = company.notesMarkdown ?? ""
        hasRating = company.userRating != nil
        rating = max(company.userRating ?? 3, 1)
        sizeBand = company.sizeBand
    }

    var userRating: Int? {
        hasRating ? rating : nil
    }
}

private struct ApplicationMarketDataSection: View {
    @Environment(\.openURL) private var openURL

    let application: JobApplication
    let viewModel: ApplicationMarketDataViewModel
    let onSeniorityChange: (SeniorityBand?) -> Void
    let onGenerateNegotiation: () -> Void

    private var lastRefreshText: String? {
        if let refreshedAt = viewModel.benchmark?.lastRefreshedAt {
            return refreshedAt.formatted(date: .abbreviated, time: .shortened)
        }
        if let refreshedAt = application.company?.lastSalaryResearchAt {
            return refreshedAt.formatted(date: .abbreviated, time: .shortened)
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ApplicationSectionHeader(title: "Market pay") { seniorityMenu }

            if application.effectiveSeniority == nil {
                Text("Pipeline could not infer seniority from this title yet. Choose a seniority level to unlock market benchmarking.")
                    .typography(.footnote)
                    .foregroundStyle(DesignSystem.Colors.ink2)
            }

            if viewModel.isLoading {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Refreshing market data…")
                }
                .typography(.footnote)
                .foregroundStyle(DesignSystem.Colors.ink2)
            } else if let benchmark = viewModel.benchmark {
                MarketPayRange(application: application, benchmark: benchmark)
            } else {
                Text("Not enough matched data yet. Pipeline needs at least 5 comparable datapoints for this role, location fallback tier, and seniority.")
                    .typography(.footnote)
                    .foregroundStyle(DesignSystem.Colors.ink2)
            }

            ApplicationDefinitionList(rows: rows)

            ForEach(notes, id: \.self) { note in
                Text(note)
                    .typography(.caption)
                    .foregroundStyle(DesignSystem.Colors.ink3)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if application.status == .offered, let benchmark = viewModel.benchmark {
                negotiationSection(benchmark)
            }
        }
    }

    private var seniorityMenu: some View {
        ChipMenu(title: seniorityTitle, accessibilityLabel: "Seniority: \(seniorityTitle). Change") {
            Picker("Seniority", selection: Binding(
                get: { application.seniorityOverride },
                set: onSeniorityChange
            )) {
                Text("Auto (\(application.inferredSeniority?.title ?? "Unknown"))").tag(nil as SeniorityBand?)
                ForEach(SeniorityBand.allCases) { band in
                    Text(band.title).tag(band as SeniorityBand?)
                }
            }
            .pickerStyle(.inline)
        }
    }

    private var seniorityTitle: String {
        if let override = application.seniorityOverride { return override.title }
        if let inferred = application.inferredSeniority { return "\(inferred.title), detected" }
        return "Choose seniority"
    }

    private var rows: [(label: String, value: String)] {
        var rows: [(label: String, value: String)] = []
        if let benchmark = viewModel.benchmark, !viewModel.isLoading {
            rows.append(("Comparison", benchmark.comparisonText))
            rows.append(("Basis", benchmark.comparisonBasis.title))
            rows.append(("Matched on", benchmark.matchTier.title))
            rows.append(("Confidence", benchmark.confidence.title))
            rows.append(("Sources", sourceBreakdownText(benchmark)))
        }
        if let analytics = viewModel.personalAnalytics {
            if let min = analytics.expectedClusterMin, let max = analytics.expectedClusterMax {
                rows.append(("Your asks", "Mostly \(analytics.baseCurrency.format(min)) to \(analytics.baseCurrency.format(max))"))
            }
            if let percent = analytics.averageOfferDeltaPercent, let amount = analytics.averageOfferDeltaAmount {
                rows.append(("Ask vs offer", "\(Int(percent.rounded()))% (\(analytics.baseCurrency.format(amount)))"))
            }
        }
        return rows
    }

    private var notes: [String] {
        var notes: [String] = []
        if let analytics = viewModel.personalAnalytics {
            if let summary = analytics.summaryText { notes.append(summary) }
            if analytics.isStale {
                notes.append("Most compensation evidence in your history is older than 180 days, so treat these signals as directional.")
            }
        }
        if let benchmark = viewModel.benchmark, benchmark.missingConversionCount > 0 {
            notes.append("\(benchmark.missingConversionCount) datapoint(s) could not be converted into \(benchmark.baseCurrency.rawValue).")
        }
        if let lastRefreshText {
            notes.append("Refreshed \(lastRefreshText).")
        }
        return notes
    }

    private func negotiationSection(_ benchmark: MarketSalaryBenchmarkResult) -> some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
            if let guidance = viewModel.negotiationGuidance {
                HStack(spacing: 8) {
                    Icon(.ai, size: 16)
                    Text("Suggested counter")
                }
                .typography(.body)
                .fontWeight(.semibold)
                .foregroundStyle(DesignSystem.Colors.ink)

                Group {
                    if let min = guidance.suggestedCounterMin, let max = guidance.suggestedCounterMax {
                        Text("\(benchmark.baseCurrency.format(min)) to \(benchmark.baseCurrency.format(max)). ")
                            .fontWeight(.semibold)
                            .foregroundColor(DesignSystem.Colors.ink)
                        + Text(guidance.text)
                    } else {
                        Text(guidance.text)
                    }
                }
                .typography(.body)
                .foregroundStyle(DesignSystem.Colors.ink2)
                .fixedSize(horizontal: false, vertical: true)

                if !guidance.citations.isEmpty {
                    ApplicationSubheading("Citations").padding(.top, 6)
                    VStack(spacing: 0) {
                        ForEach(Array(guidance.citations.enumerated()), id: \.offset) { index, citation in
                            if index > 0 { Hairline() }
                            Button {
                                if let url = URL(string: citation.urlString) { openURL(url) }
                            } label: {
                                CardRow {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(citation.title).typography(.body).fontWeight(.semibold).foregroundStyle(DesignSystem.Colors.ink).lineLimit(1)
                                        Text(URL(string: citation.urlString)?.host() ?? citation.urlString)
                                            .typography(.footnote)
                                            .foregroundStyle(DesignSystem.Colors.ink2)
                                            .lineLimit(1)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    Icon(.openExternal, size: 16).foregroundStyle(DesignSystem.Colors.ink3)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .interactiveHandCursor()
                        }
                    }
                    .appCard(cornerRadius: DesignSystem.Radius.card, shadow: true)
                }
            }

            Button {
                onGenerateNegotiation()
            } label: {
                HStack(spacing: 8) {
                    if viewModel.isGeneratingNegotiation { ProgressView().controlSize(.small) } else { Icon(.ai, size: 16) }
                    Text(viewModel.isGeneratingNegotiation ? "Writing…" : (viewModel.negotiationGuidance == nil ? "Write a negotiation script" : "Rewrite the script"))
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.quiet)
            .disabled(viewModel.isGeneratingNegotiation || !viewModel.aiReady)
            .interactiveHandCursor()

            if !viewModel.aiReady {
                Text("Configure an AI model with grounded web search in Settings to generate a negotiation script. Numeric market guidance is still available above.")
                    .typography(.caption)
                    .foregroundStyle(DesignSystem.Colors.ink3)
            }
        }
    }

    private func sourceBreakdownText(_ benchmark: MarketSalaryBenchmarkResult) -> String {
        let detail = benchmark.sourceCounts
            .map { "\($0.sourceName) \($0.count)" }
            .joined(separator: " · ")
        return "\(benchmark.cohortCount) datapoints · \(detail)"
    }
}

/// The 25th to 75th percentile band with the posted range and your target on it.
private struct MarketPayRange: View {
    let application: JobApplication
    let benchmark: MarketSalaryBenchmarkResult

    private var sameCurrency: Bool { application.currency == benchmark.baseCurrency }

    private var posted: (min: Int, max: Int)? {
        guard sameCurrency, let min = application.salaryMin ?? application.salaryMax, let max = application.salaryMax ?? application.salaryMin else { return nil }
        return (min, max)
    }

    private var target: Int? {
        guard sameCurrency else { return nil }
        switch (application.expectedSalaryMin, application.expectedSalaryMax) {
        case let (min?, max?): return (min + max) / 2
        case let (min?, nil): return min
        case let (nil, max?): return max
        default: return nil
        }
    }

    private func position(_ value: Int) -> CGFloat {
        let span = Double(benchmark.percentile75 - benchmark.percentile25)
        guard span > 0 else { return 0.5 }
        return CGFloat(min(max(Double(value - benchmark.percentile25) / span, 0), 1))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .bottom) {
                stat("25th percentile", benchmark.percentile25, alignment: .leading)
                stat("Median", benchmark.percentile50, alignment: .center)
                stat("75th percentile", benchmark.percentile75, alignment: .trailing)
            }
            if posted != nil || target != nil {
                band
                legend
            }
        }
    }

    private func stat(_ title: String, _ value: Int, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 2) {
            Text(title).typography(.caption).foregroundStyle(DesignSystem.Colors.ink3)
            Text(benchmark.baseCurrency.format(value))
                .typography(.title)
                .monospacedDigit()
                .foregroundStyle(DesignSystem.Colors.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: Alignment(horizontal: alignment, vertical: .center))
        .accessibilityElement(children: .combine)
    }

    private var band: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(DesignSystem.Colors.line2).frame(height: 6)
                if let posted {
                    let start = position(posted.min), end = position(posted.max)
                    Capsule().fill(DesignSystem.Colors.ink)
                        .frame(width: max((end - start) * width, 6), height: 6)
                        .offset(x: start * width)
                }
                Rectangle().fill(DesignSystem.Colors.ground)
                    .frame(width: 2, height: 10)
                    .offset(x: position(benchmark.percentile50) * width - 1)
                if let target {
                    Circle()
                        .strokeBorder(DesignSystem.Colors.ink, lineWidth: 3)
                        .background(Circle().fill(DesignSystem.Colors.ground))
                        .frame(width: 14, height: 14)
                        .padding(2)
                        .background(Circle().fill(DesignSystem.Colors.ground))
                        .offset(x: position(target) * width - 9)
                }
            }
            .frame(height: 18)
        }
        .frame(height: 18)
        .accessibilityElement()
        .accessibilityLabel(accessibilitySummary)
    }

    private var legend: some View {
        HStack(spacing: DesignSystem.Spacing.md) {
            if let posted {
                HStack(spacing: 6) {
                    Capsule().fill(DesignSystem.Colors.ink).frame(width: 14, height: 6)
                    Text("Posted \(benchmark.baseCurrency.format(posted.min)) to \(benchmark.baseCurrency.format(posted.max))")
                }
            }
            if let target {
                HStack(spacing: 6) {
                    Circle().strokeBorder(DesignSystem.Colors.ink, lineWidth: 2.5).frame(width: 10, height: 10)
                    Text("Your target \(benchmark.baseCurrency.format(target))")
                }
            }
        }
        .typography(.caption)
        .monospacedDigit()
        .foregroundStyle(DesignSystem.Colors.ink)
        .accessibilityHidden(true)
    }

    private var accessibilitySummary: String {
        var parts = ["From the 25th to the 75th percentile"]
        if let posted { parts.append("the posted range is \(benchmark.baseCurrency.format(posted.min)) to \(benchmark.baseCurrency.format(posted.max))") }
        if let target { parts.append("your target is \(benchmark.baseCurrency.format(target))") }
        return parts.joined(separator: ", ")
    }
}

private struct CompanyWorkspaceView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.openURL) private var openURL
    @Environment(\.colorScheme) private var colorScheme

    let application: JobApplication
    @Bindable var company: CompanyProfile
    let detailViewModel: ApplicationDetailViewModel
    let settingsViewModel: SettingsViewModel

    @State private var selectedTab: CompanyWorkspaceTab
    @State private var draft: CompanyProfileDraft
    @State private var researchViewModel: CompanyResearchViewModel
    @State private var showingSalaryEditor = false
    @State private var editingSalarySnapshot: CompanySalarySnapshot?
    @State private var saveErrorMessage: String?

    init(
        application: JobApplication,
        company: CompanyProfile,
        initialTab: CompanyWorkspaceTab,
        detailViewModel: ApplicationDetailViewModel,
        settingsViewModel: SettingsViewModel
    ) {
        self.application = application
        self.company = company
        self.detailViewModel = detailViewModel
        self.settingsViewModel = settingsViewModel
        _selectedTab = State(initialValue: initialTab)
        _draft = State(initialValue: CompanyProfileDraft(company: company))
        _researchViewModel = State(initialValue: CompanyResearchViewModel(
            application: application,
            company: company,
            settingsViewModel: settingsViewModel,
            modelContext: nil
        ))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Picker("Company tab", selection: $selectedTab) {
                        ForEach(CompanyWorkspaceTab.allCases) { tab in
                            Text(tab.rawValue).tag(tab)
                        }
                    }
                    .pickerStyle(.segmented)

                    switch selectedTab {
                    case .overview:
                        overviewTab
                    case .research:
                        researchTab
                    case .salary:
                        salaryTab
                    }
                }
                .padding(20)
            }
            .navigationTitle(company.name)
            #if os(macOS)
            .frame(minWidth: 720, idealWidth: 860, minHeight: 640, idealHeight: 760)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .automatic) {
                    Button("Save") {
                        saveProfile()
                    }
                    .disabled(selectedTab != .overview)
                }
            }
        }
        .sheet(isPresented: $showingSalaryEditor, onDismiss: {
            Task {
                await researchViewModel.refreshComparison(baseCurrency: settingsViewModel.analyticsBaseCurrency)
            }
        }) {
            CompanySalarySnapshotEditorView(
                company: company,
                detailViewModel: detailViewModel,
                snapshot: editingSalarySnapshot
            )
        }
        .task {
            researchViewModel = CompanyResearchViewModel(
                application: application,
                company: company,
                settingsViewModel: settingsViewModel,
                modelContext: modelContext
            )
            await researchViewModel.refreshComparison(baseCurrency: settingsViewModel.analyticsBaseCurrency)
        }
        .task(id: settingsViewModel.analyticsBaseCurrency.rawValue) {
            await researchViewModel.refreshComparison(baseCurrency: settingsViewModel.analyticsBaseCurrency)
        }
        .alert("Company workspace error", isPresented: Binding(
            get: { saveErrorMessage != nil || researchViewModel.error != nil },
            set: { if !$0 { saveErrorMessage = nil; researchViewModel.error = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(saveErrorMessage ?? researchViewModel.error ?? "Unknown error")
        }
    }

    private var overviewTab: some View {
        VStack(alignment: .leading, spacing: 16) {
            companyCard(title: "Company profile", subtitle: "Manual edits are authoritative. AI only fills in gaps.") {
                VStack(alignment: .leading, spacing: 12) {
                    TextField("Company name", text: $draft.name)
                        .textFieldStyle(.roundedBorder)

                    TextField("Website", text: $draft.websiteURL)
                        .textFieldStyle(.roundedBorder)

                    TextField("Industry", text: $draft.industry)
                        .textFieldStyle(.roundedBorder)

                    Picker("Size", selection: Binding(
                        get: { draft.sizeBand },
                        set: { draft.sizeBand = $0 }
                    )) {
                        Text("Unknown").tag(CompanySizeBand?.none)
                        ForEach(CompanySizeBand.allCases) { band in
                            Text(band.title).tag(CompanySizeBand?.some(band))
                        }
                    }
                    .pickerStyle(.menu)

                    TextField("Headquarters", text: $draft.headquarters)
                        .textFieldStyle(.roundedBorder)

                    Toggle("Personal rating", isOn: $draft.hasRating)
                        .inkSwitchOnPhone()
                    if draft.hasRating {
                        ScoreSegments(rating: $draft.rating)
                    }
                }
            }

            companyCard(title: "Research links", subtitle: "Store source URLs you trust. Research runs will reuse them.") {
                VStack(alignment: .leading, spacing: 12) {
                    TextField("LinkedIn URL", text: $draft.linkedInURL)
                        .textFieldStyle(.roundedBorder)
                    TextField("Glassdoor URL", text: $draft.glassdoorURL)
                        .textFieldStyle(.roundedBorder)
                    TextField("Levels.fyi URL", text: $draft.levelsFYIURL)
                        .textFieldStyle(.roundedBorder)
                    TextField("TeamBlind URL", text: $draft.teamBlindURL)
                        .textFieldStyle(.roundedBorder)
                }
            }

            companyCard(title: "Notes", subtitle: "These stay pinned for the company across applications.") {
                TextEditor(text: $draft.notesMarkdown)
                    .frame(minHeight: 180)
            }

            HStack {
                Spacer()
                Button {
                    saveProfile()
                } label: {
                    AppLabel("Save company", icon: .success)
                }
                .buttonStyle(.ink)
                .interactiveHandCursor()
            }
        }
    }

    private var researchTab: some View {
        let latestSnapshot = company.sortedResearchSnapshots.first
        let latestSources = latestSnapshot?.sortedSources ?? company.sortedResearchSources

        return VStack(alignment: .leading, spacing: 16) {
            companyCard(
                title: "Research run",
                subtitle: company.lastResearchedAt.map { "Last refreshed \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "Run structured AI research against the company profile and saved links."
            ) {
                VStack(alignment: .leading, spacing: 12) {
                    if let latestSnapshot {
                        researchRunBanner(snapshot: latestSnapshot)
                    }

                    if researchViewModel.isLoading {
                        ProgressView("Researching company…")
                    }

                    HStack(spacing: 12) {
                        Button {
                            Task { await researchViewModel.generateResearch() }
                        } label: {
                            Label(company.lastResearchedAt == nil ? "Run Research" : "Refresh Research", systemImage: "sparkles")
                        }
                        .buttonStyle(.ink)
                        .disabled(researchViewModel.isLoading)
                        .interactiveHandCursor()

                        if let lastCompletedAt = researchViewModel.lastCompletedAt {
                            Text("Updated \(lastCompletedAt.formatted(date: .abbreviated, time: .shortened))")
                                .typography(.caption)
                                .foregroundColor(DesignSystem.Colors.ink2)
                        }
                    }
                }
            }

            companyCard(title: "Summary", subtitle: "The latest saved company overview.") {
                if let latestSnapshot,
                   let summary = latestSnapshot.summaryText,
                   !summary.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(summary)
                            .typography(.body)
                            .foregroundColor(DesignSystem.Colors.ink2)
                            .textSelection(.enabled)

                        if let confidenceNote = latestSnapshot.summaryConfidenceNote, !confidenceNote.isEmpty {
                            Text(confidenceNote)
                                .typography(.caption)
                                .foregroundColor(DesignSystem.Colors.ink2)
                        }
                    }
                } else {
                    Text("No AI research summary yet.")
                        .typography(.body)
                        .foregroundColor(DesignSystem.Colors.ink2)
                }
            }

            companyCard(title: "Sources", subtitle: "Fetched and manual links retained on the company profile.") {
                if latestSources.isEmpty && company.sourceLinks.isEmpty {
                    Text("No sources saved yet.")
                        .typography(.body)
                        .foregroundColor(DesignSystem.Colors.ink2)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(latestSources) { source in
                            sourceRow(source)
                        }

                        ForEach(company.sourceLinks.filter { link in
                            !latestSources.contains(where: { $0.urlString == link || $0.resolvedURLString == link })
                        }, id: \.self) { link in
                            if let url = URL(string: link) {
                                Link(destination: url) {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(URLHelpers.displayURL(link))
                                                .typography(.body).fontWeight(.medium)
                                            Text("Manual link")
                                                .typography(.caption)
                                                .foregroundColor(DesignSystem.Colors.ink2)
                                        }
                                        Spacer()
                                        Icon(.openExternal, size: 16)
                                            .foregroundColor(DesignSystem.Colors.ink)
                                    }
                                }
                                .buttonStyle(.plain)
                                .interactiveHandCursor()
                            }
                        }
                    }
                }
            }

            companyCard(title: "Research history", subtitle: "Recent company research runs.") {
                if company.sortedResearchSnapshots.isEmpty {
                    Text("No research snapshots yet.")
                        .typography(.body)
                        .foregroundColor(DesignSystem.Colors.ink2)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(company.sortedResearchSnapshots.prefix(5)) { snapshot in
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(snapshot.finishedAt.formatted(date: .abbreviated, time: .shortened))
                                        .typography(.body).fontWeight(.medium)
                                    Text("\(snapshot.providerID.capitalized) · \(snapshot.model)")
                                        .typography(.caption)
                                        .foregroundColor(DesignSystem.Colors.ink2)
                                }
                                Spacer()
                                VStack(alignment: .trailing, spacing: 8) {
                                    Text(snapshot.runStatus.title)
                                        .typography(.caption).fontWeight(.semibold)
                                        .foregroundColor(runStatusColor(snapshot.runStatus))

                                    Button("Delete", role: .destructive) {
                                        deleteResearchSnapshot(snapshot)
                                    }
                                    .buttonStyle(.plain)
                                    .typography(.caption)
                                    .interactiveHandCursor()
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private var salaryTab: some View {
        VStack(alignment: .leading, spacing: 16) {
            companyCard(
                title: "Comparison",
                subtitle: "Compares this role against your own same-company applications and external salary snapshots."
            ) {
                if researchViewModel.isRefreshingComparison {
                    ProgressView("Refreshing salary comparison…")
                } else if let comparison = researchViewModel.comparison {
                    VStack(alignment: .leading, spacing: 12) {
                        if let currentRangeText = comparison.currentApplicationRangeText {
                            AppLabel("Current application: \(currentRangeText) \(comparison.baseCurrency.rawValue)", icon: .priority)
                                .typography(.body)
                        }

                        if !comparison.internalRows.isEmpty {
                            comparisonGroup(title: "Same Company in Pipeline", rows: comparison.internalRows)
                        }

                        if !comparison.externalRows.isEmpty {
                            comparisonGroup(title: "External research", rows: comparison.externalRows)
                        }

                        if comparison.internalRows.isEmpty && comparison.externalRows.isEmpty {
                            Text("No salary comparisons yet. Add a market snapshot manually or run Research.")
                                .typography(.body)
                                .foregroundColor(DesignSystem.Colors.ink2)
                        }

                        if comparison.missingConversionCount > 0 {
                            Text("\(comparison.missingConversionCount) row(s) could not be converted into \(comparison.baseCurrency.rawValue).")
                                .typography(.caption)
                                .foregroundColor(DesignSystem.Colors.ink2)
                        }
                    }
                } else {
                    Text("No salary comparison available yet.")
                        .typography(.body)
                        .foregroundColor(DesignSystem.Colors.ink2)
                }
            }

            companyCard(title: "Market snapshots", subtitle: "Editable salary data stored against the company profile.") {
                VStack(alignment: .leading, spacing: 12) {
                    Button {
                        editingSalarySnapshot = nil
                        showingSalaryEditor = true
                    } label: {
                        AppLabel("Add snapshot", icon: .add)
                    }
                    .buttonStyle(.ink)
                    .interactiveHandCursor()

                    if company.sortedSalarySnapshots.isEmpty {
                        Text("No salary snapshots yet.")
                            .typography(.body)
                            .foregroundColor(DesignSystem.Colors.ink2)
                    } else {
                        ForEach(company.sortedSalarySnapshots) { snapshot in
                            salarySnapshotRow(snapshot)
                        }
                    }
                }
            }
        }
    }

    private func researchRunBanner(snapshot: CompanyResearchSnapshot) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: bannerIcon(for: snapshot.runStatus))
                .foregroundColor(runStatusColor(snapshot.runStatus))

            VStack(alignment: .leading, spacing: 4) {
                Text(snapshot.runStatus.title)
                    .typography(.body).fontWeight(.semibold)
                    .foregroundColor(runStatusColor(snapshot.runStatus))

                Text(snapshot.errorMessage ?? snapshot.summaryConfidenceNote ?? "Research completed without additional notes.")
                    .typography(.caption)
                    .foregroundColor(DesignSystem.Colors.ink2)
            }

            Spacer()
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(DesignSystem.Colors.inset)
        )
    }

    private func companyCard<Content: View>(
        title: String,
        subtitle: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .typography(.headline)
                Text(subtitle)
                    .typography(.caption)
                    .foregroundColor(DesignSystem.Colors.ink2)
            }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .appCard(cornerRadius: 14, elevated: true, shadow: false)
    }

    private func sourceRow(_ source: CompanyResearchSource) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(source.title)
                        .typography(.body).fontWeight(.medium)
                    Text("\(source.sourceKind.title) · \(source.acquisitionMethod.title)")
                        .typography(.caption)
                        .foregroundColor(DesignSystem.Colors.ink2)
                    if let reason = source.validationReason, !reason.isEmpty {
                        Text(reason)
                            .typography(.caption)
                            .foregroundColor(DesignSystem.Colors.ink2)
                    }
                    if let excerpt = source.contentExcerpt, !excerpt.isEmpty {
                        Text(excerpt)
                            .typography(.caption)
                            .foregroundColor(DesignSystem.Colors.ink2)
                            .lineLimit(3)
                    }
                    if let errorMessage = source.errorMessage, !errorMessage.isEmpty {
                        Text(errorMessage)
                            .typography(.caption)
                            .foregroundColor(DesignSystem.Colors.destructive)
                    }
                }
                Spacer(minLength: 12)
                VStack(alignment: .trailing, spacing: 8) {
                    Text(source.validationStatus.title)
                        .typography(.caption).fontWeight(.semibold)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            Capsule(style: .continuous)
                                .fill(statusBackgroundColor(for: source.validationStatus))
                        )
                        .foregroundColor(statusForegroundColor(for: source.validationStatus))

                    if let confidence = source.confidence {
                        Text(confidence.title)
                            .typography(.caption).fontWeight(.semibold)
                            .foregroundColor(DesignSystem.Colors.ink2)
                    }
                }
            }

            ViewThatFits(in: .vertical) {
                HStack(spacing: 8) {
                    sourceActionButtons(source)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 8) {
                    sourceActionButtons(source)
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(DesignSystem.Colors.inset)
        )
    }

    @ViewBuilder
    private func sourceActionButtons(_ source: CompanyResearchSource) -> some View {
        Button("Retry") {
            Task { await researchViewModel.retryResearch(for: source) }
        }
        .buttonStyle(.quiet)
        .interactiveHandCursor()

        if let url = source.resolvedURL ?? source.normalizedURL {
            Button("Open") {
                openURL(url)
            }
            .buttonStyle(.quiet)
            .interactiveHandCursor()
        }

        Button(source.isExcludedFromResearch ? "Include" : "Exclude") {
            researchViewModel.setExcluded(!source.isExcludedFromResearch, for: source)
        }
        .buttonStyle(.quiet)
        .interactiveHandCursor()

        Button("Delete", role: .destructive) {
            deleteResearchSource(source)
        }
        .buttonStyle(.quiet)
        .interactiveHandCursor()

        if source.sourceKind != .manual &&
            (source.validationStatus == .blocked || source.validationStatus == .invalid) {
            Button("Use manual note") {
                researchViewModel.useManualNote(for: source)
            }
            .buttonStyle(.quiet)
            .interactiveHandCursor()
        }
    }

    private func bannerIcon(for runStatus: ResearchRunStatus) -> String {
        switch runStatus {
        case .succeeded:
            return "checkmark.seal.fill"
        case .partial:
            return "exclamationmark.triangle.fill"
        case .failed:
            return "xmark.octagon.fill"
        }
    }

    private func runStatusColor(_ runStatus: ResearchRunStatus) -> Color {
        switch runStatus {
        case .succeeded:
            return DesignSystem.Colors.ink
        case .partial:
            return DesignSystem.Colors.warning
        case .failed:
            return DesignSystem.Colors.destructive
        }
    }

    private func statusForegroundColor(for status: ResearchValidationStatus) -> Color {
        switch status {
        case .verified, .manual:
            return DesignSystem.Colors.ink
        case .partial:
            return DesignSystem.Colors.warning
        case .blocked, .invalid:
            return DesignSystem.Colors.destructive
        case .skipped:
            return DesignSystem.Colors.ink2
        }
    }

    private func statusBackgroundColor(for status: ResearchValidationStatus) -> Color {
        switch status {
        case .verified, .manual:
            return DesignSystem.Colors.ink.opacity(0.12)
        case .partial:
            return DesignSystem.Colors.warning.opacity(0.14)
        case .blocked, .invalid:
            return DesignSystem.Colors.destructive.opacity(0.12)
        case .skipped:
            return DesignSystem.Colors.ink2.opacity(0.12)
        }
    }

    private func comparisonGroup(title: String, rows: [CompanyCompensationComparisonRow]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .typography(.body).fontWeight(.semibold)

            ForEach(rows) { row in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(row.label)
                            .typography(.body).fontWeight(.medium)
                        Spacer()
                        Text(row.rangeText)
                            .typography(.body).fontWeight(.semibold)
                    }
                    Text(row.sourceLabel)
                        .typography(.caption)
                        .foregroundColor(DesignSystem.Colors.ink2)
                    if let secondaryText = row.secondaryText {
                        Text(secondaryText)
                            .typography(.caption)
                            .foregroundColor(DesignSystem.Colors.ink2)
                    }
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(DesignSystem.Colors.inset)
                )
            }
        }
    }

    private func salarySnapshotRow(_ snapshot: CompanySalarySnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(snapshot.roleTitle) · \(snapshot.location)")
                        .typography(.body).fontWeight(.semibold)
                    HStack(spacing: 6) {
                        Text(snapshot.sourceName)
                            .typography(.caption)
                            .foregroundColor(DesignSystem.Colors.ink2)
                        if let seniority = snapshot.effectiveSeniority {
                            Text(seniority.title)
                                .typography(.caption).fontWeight(.semibold)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(DesignSystem.Colors.ink2.opacity(0.12))
                                .clipShape(Capsule())
                        }
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 8) {
                    if let totalRange = snapshot.totalRangeText ?? snapshot.baseRangeText {
                        Text(totalRange)
                            .typography(.body).fontWeight(.semibold)
                    }
                    HStack(spacing: 10) {
                        Button("Edit") {
                            editingSalarySnapshot = snapshot
                            showingSalaryEditor = true
                        }
                        .buttonStyle(.plain)
                        .foregroundColor(DesignSystem.Colors.ink)
                        .interactiveHandCursor()

                        Button("Delete", role: .destructive) {
                            deleteSalarySnapshot(snapshot)
                        }
                        .buttonStyle(.plain)
                        .interactiveHandCursor()
                    }
                    .typography(.caption)
                }
            }

            if let confidenceNotes = snapshot.confidenceNotes {
                Text(confidenceNotes)
                    .typography(.caption)
                    .foregroundColor(DesignSystem.Colors.ink2)
            }
            if let sourceURLString = snapshot.sourceURLString,
               let url = URL(string: sourceURLString) {
                Button {
                    openURL(url)
                } label: {
                    Label(URLHelpers.displayURL(sourceURLString), systemImage: "arrow.up.right.square")
                }
                .buttonStyle(.plain)
                .typography(.caption)
                .foregroundColor(DesignSystem.Colors.ink)
                .interactiveHandCursor()
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(DesignSystem.Colors.inset)
        )
    }

    private func saveProfile() {
        do {
            try detailViewModel.saveCompanyProfile(
                company,
                name: draft.name,
                websiteURL: normalized(draft.websiteURL),
                linkedInURL: normalized(draft.linkedInURL),
                glassdoorURL: normalized(draft.glassdoorURL),
                levelsFYIURL: normalized(draft.levelsFYIURL),
                teamBlindURL: normalized(draft.teamBlindURL),
                industry: normalized(draft.industry),
                sizeBand: draft.sizeBand,
                headquarters: normalized(draft.headquarters),
                userRating: draft.userRating,
                notesMarkdown: normalized(draft.notesMarkdown),
                context: modelContext
            )
            draft = CompanyProfileDraft(company: company)
        } catch {
            saveErrorMessage = error.localizedDescription
        }
    }

    private func deleteSalarySnapshot(_ snapshot: CompanySalarySnapshot) {
        do {
            try detailViewModel.deleteCompanySalarySnapshot(snapshot, context: modelContext)
            Task {
                await researchViewModel.refreshComparison(baseCurrency: settingsViewModel.analyticsBaseCurrency)
            }
        } catch {
            saveErrorMessage = error.localizedDescription
        }
    }

    private func deleteResearchSource(_ source: CompanyResearchSource) {
        do {
            try detailViewModel.deleteCompanyResearchSource(source, context: modelContext)
        } catch {
            saveErrorMessage = error.localizedDescription
        }
    }

    private func deleteResearchSnapshot(_ snapshot: CompanyResearchSnapshot) {
        do {
            try detailViewModel.deleteCompanyResearchSnapshot(snapshot, context: modelContext)
            Task {
                await researchViewModel.refreshComparison(baseCurrency: settingsViewModel.analyticsBaseCurrency)
            }
        } catch {
            saveErrorMessage = error.localizedDescription
        }
    }

    private func normalized(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

private struct CompanySalarySnapshotEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let company: CompanyProfile
    let detailViewModel: ApplicationDetailViewModel
    let snapshot: CompanySalarySnapshot?

    @State private var roleTitle: String
    @State private var location: String
    @State private var sourceName: String
    @State private var sourceURLString: String
    @State private var notes: String
    @State private var confidenceNotes: String
    @State private var currency: Currency
    @State private var seniority: SeniorityBand?
    @State private var minBaseCompensation: String
    @State private var maxBaseCompensation: String
    @State private var minTotalCompensation: String
    @State private var maxTotalCompensation: String
    @State private var saveErrorMessage: String?

    init(
        company: CompanyProfile,
        detailViewModel: ApplicationDetailViewModel,
        snapshot: CompanySalarySnapshot? = nil
    ) {
        self.company = company
        self.detailViewModel = detailViewModel
        self.snapshot = snapshot
        _roleTitle = State(initialValue: snapshot?.roleTitle ?? "")
        _location = State(initialValue: snapshot?.location ?? "")
        _sourceName = State(initialValue: snapshot?.sourceName ?? "Manual")
        _sourceURLString = State(initialValue: snapshot?.sourceURLString ?? "")
        _notes = State(initialValue: snapshot?.notes ?? "")
        _confidenceNotes = State(initialValue: snapshot?.confidenceNotes ?? "")
        _currency = State(initialValue: snapshot?.currency ?? .usd)
        _seniority = State(initialValue: snapshot?.seniority)
        _minBaseCompensation = State(initialValue: snapshot?.minBaseCompensation.map(String.init) ?? "")
        _maxBaseCompensation = State(initialValue: snapshot?.maxBaseCompensation.map(String.init) ?? "")
        _minTotalCompensation = State(initialValue: snapshot?.minTotalCompensation.map(String.init) ?? "")
        _maxTotalCompensation = State(initialValue: snapshot?.maxTotalCompensation.map(String.init) ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Role") {
                    TextField("Role title", text: $roleTitle)
                    TextField("Location", text: $location)
                }

                Section("Source") {
                    TextField("Source name", text: $sourceName)
                    TextField("Source URL", text: $sourceURLString)
                    Picker("Currency", selection: $currency) {
                        ForEach(Currency.allCases) { currency in
                            Text(currency.rawValue).tag(currency)
                        }
                    }
                    Picker("Seniority", selection: $seniority) {
                        Text("Auto").tag(nil as SeniorityBand?)
                        ForEach(SeniorityBand.allCases) { band in
                            Text(band.title).tag(band as SeniorityBand?)
                        }
                    }
                }

                Section("Compensation") {
                    TextField("Min base", text: $minBaseCompensation)
                    TextField("Max base", text: $maxBaseCompensation)
                    TextField("Min total", text: $minTotalCompensation)
                    TextField("Max total", text: $maxTotalCompensation)
                }

                Section {
                    TextEditor(text: $notes)
                        .frame(minHeight: 120)
                    TextEditor(text: $confidenceNotes)
                        .frame(minHeight: 100)
                } header: {
                    Text("Notes / Confidence")
                }
            }
            .navigationTitle(snapshot == nil ? "Add salary snapshot" : "Edit salary snapshot")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(snapshot == nil ? "Save" : "Update") {
                        save()
                    }
                }
            }
            #if os(macOS)
            .frame(minWidth: 520, idealWidth: 620, minHeight: 560, idealHeight: 640)
            #endif
        }
        .alert("Unable to Save Salary Snapshot", isPresented: Binding(
            get: { saveErrorMessage != nil },
            set: { if !$0 { saveErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(saveErrorMessage ?? "Unknown error")
        }
    }

    private func save() {
        do {
            try detailViewModel.saveCompanySalarySnapshot(
                snapshot,
                company: company,
                roleTitle: roleTitle,
                location: location,
                sourceName: sourceName,
                sourceURLString: normalized(sourceURLString),
                notes: normalized(notes),
                confidenceNotes: normalized(confidenceNotes),
                currency: currency,
                seniority: seniority,
                minBaseCompensation: parseInteger(minBaseCompensation),
                maxBaseCompensation: parseInteger(maxBaseCompensation),
                minTotalCompensation: parseInteger(minTotalCompensation),
                maxTotalCompensation: parseInteger(maxTotalCompensation),
                context: modelContext
            )
            dismiss()
        } catch {
            saveErrorMessage = error.localizedDescription
        }
    }

    private func parseInteger(_ value: String) -> Int? {
        let trimmed = value.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : Int(trimmed)
    }

    private func normalized(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

private struct ApplicationOverviewNotesSection: View {
    @Environment(\.modelContext) private var modelContext
    @Bindable var application: JobApplication
    let viewModel: ApplicationDetailViewModel

    @State private var isEditing = false
    @State private var draftMarkdown: String = ""
    @State private var saveErrorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ApplicationSectionHeader(title: "Notes") {
                if isEditing {
                    HStack(spacing: 8) {
                        Button("Cancel") {
                            draftMarkdown = application.overviewMarkdown ?? ""
                            isEditing = false
                        }
                        .buttonStyle(.ghost)
                        Button("Save") { saveNotes() }
                            .buttonStyle(.ink)
                    }
                    .controlSize(.small)
                    .interactiveHandCursor()
                } else {
                    Button {
                        draftMarkdown = application.overviewMarkdown ?? ""
                        isEditing = true
                    } label: {
                        HStack(spacing: 6) {
                            Icon(application.overviewMarkdown?.isEmpty == false ? .edit : .add, size: 14)
                            Text(application.overviewMarkdown?.isEmpty == false ? "Edit" : "Add notes")
                        }
                    }
                    .buttonStyle(.quiet)
                    .controlSize(.small)
                    .interactiveHandCursor()
                }
            }

            if isEditing {
                TextEditor(text: $draftMarkdown)
                    .scrollContentBackground(.hidden)
                    .typography(.body)
                    .frame(minHeight: 180)
                    .padding(8)
                    .background(DesignSystem.Colors.inset, in: RoundedRectangle(cornerRadius: DesignSystem.Radius.field, style: .continuous))
                Text("Markdown supported. Use headings, lists, emphasis, and links for a living application summary.")
                    .typography(.caption)
                    .foregroundStyle(DesignSystem.Colors.ink3)
            } else if let overview = normalized(application.overviewMarkdown) {
                MarkdownPreviewText(markdown: overview)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text("Capture recruiter context, interview themes, role-fit thinking, or anything you want to keep outside the dated timeline.")
                    .typography(.footnote)
                    .foregroundStyle(DesignSystem.Colors.ink2)
            }
        }
        .onAppear {
            draftMarkdown = application.overviewMarkdown ?? ""
        }
        .alert("Unable to Save Notes", isPresented: Binding(
            get: { saveErrorMessage != nil },
            set: { if !$0 { saveErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(saveErrorMessage ?? "An unknown error occurred.")
        }
    }

    private func saveNotes() {
        do {
            try viewModel.saveOverviewMarkdown(
                normalized(draftMarkdown),
                for: application,
                context: modelContext
            )
            draftMarkdown = application.overviewMarkdown ?? ""
            isEditing = false
        } catch {
            saveErrorMessage = error.localizedDescription
        }
    }

    private func normalized(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

private struct MarkdownPreviewText: View {
    let markdown: String

    private var renderedMarkdown: AttributedString {
        (try? AttributedString(markdown: markdown)) ?? AttributedString(markdown)
    }

    var body: some View {
        Text(renderedMarkdown)
            .typography(.body)
            .foregroundStyle(DesignSystem.Colors.ink)
            .textSelection(.enabled)
    }
}

struct ApplicationTaskEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme

    let application: JobApplication
    let taskToEdit: ApplicationTask?

    @State private var title: String
    @State private var notes: String
    @State private var priority: Priority
    @State private var dueDate: Date
    @State private var hasDueDate: Bool
    @State private var saveErrorMessage: String?

    private let viewModel = ApplicationDetailViewModel()

    private var navigationTitle: String {
        taskToEdit == nil ? "New task" : "Edit task"
    }

    private var primaryActionTitle: String {
        taskToEdit == nil ? "Save" : "Update"
    }

    private var optionalDueDate: Binding<Date?> {
        Binding(
            get: { hasDueDate ? dueDate : nil },
            set: { newValue in
                if let newValue { dueDate = newValue }
                hasDueDate = newValue != nil
            }
        )
    }

    init(application: JobApplication, taskToEdit: ApplicationTask? = nil) {
        self.application = application
        self.taskToEdit = taskToEdit
        _title = State(initialValue: taskToEdit?.title ?? "")
        _notes = State(initialValue: taskToEdit?.notes ?? "")
        _priority = State(initialValue: taskToEdit?.priority ?? .medium)
        _dueDate = State(initialValue: taskToEdit?.dueDate ?? Date())
        _hasDueDate = State(initialValue: taskToEdit?.dueDate != nil)
    }

    var body: some View {
        NavigationStack {
            #if os(macOS)
            VStack(spacing: 0) {
                // Header
                HStack {
                    Text(navigationTitle)
                        .typography(.headline).fontWeight(.semibold)
                    Spacer()
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 16)

                Divider().overlay(DesignSystem.Colors.line)

                // Content
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        // Task Details Card
                        VStack(alignment: .leading, spacing: 14) {
                            Text("Task details")
                                .typography(.section)
                                .foregroundStyle(DesignSystem.Colors.ink3)

                            VStack(alignment: .leading, spacing: 12) {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("Title")
                                        .typography(.caption).fontWeight(.medium)
                                        .foregroundColor(DesignSystem.Colors.ink2)
                                    TextField("What needs to be done?", text: $title)
                                        .textFieldStyle(.plain)
                                        .appInput()
                                }

                                HStack(spacing: 16) {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text("Priority")
                                            .typography(.caption).fontWeight(.medium)
                                            .foregroundColor(DesignSystem.Colors.ink2)
                                        PriorityPicker(selection: $priority)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)

                                    VStack(alignment: .leading, spacing: 6) {
                                        Text("Due date")
                                            .typography(.caption).fontWeight(.medium)
                                            .foregroundColor(DesignSystem.Colors.ink2)
                                        DateField("Due date", date: optionalDueDate)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }
                        .padding(DesignSystem.Spacing.md)
                        .appCard(elevated: true)

                        // Notes Card
                        VStack(alignment: .leading, spacing: 14) {
                            Text("Notes")
                                .typography(.section)
                                .foregroundStyle(DesignSystem.Colors.ink3)

                            TextEditor(text: $notes)
                                .typography(.body)
                                .frame(minHeight: 120)
                                .scrollContentBackground(.hidden)
                                .padding(10)
                                .background(
                                    RoundedRectangle(cornerRadius: DesignSystem.Radius.control, style: .continuous)
                                        .fill(DesignSystem.Colors.inset)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: DesignSystem.Radius.control, style: .continuous)
                                        .stroke(DesignSystem.Colors.line, lineWidth: 1)
                                )
                        }
                        .padding(DesignSystem.Spacing.md)
                        .appCard(elevated: true)
                    }
                    .padding(24)
                }

                Divider().overlay(DesignSystem.Colors.line)

                // Footer
                HStack {
                    Button("Cancel") { dismiss() }
                        .buttonStyle(.quiet)
                        .interactiveHandCursor()

                    Spacer()

                    Button(primaryActionTitle) { saveTask() }
                        .buttonStyle(.ink)
                        .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .interactiveHandCursor()
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 14)
            }
            .frame(minWidth: 560, idealWidth: 640, minHeight: 480, idealHeight: 540)
            .background(DesignSystem.Colors.ground)
            #else
            Form {
                Section("Task") {
                    TextField("Title", text: $title)
                    PriorityPicker(selection: $priority)
                    LabeledContent("Due date") {
                        DateField("Due date", date: optionalDueDate)
                    }
                }
                Section("Notes") {
                    TextEditor(text: $notes)
                        .frame(minHeight: 140)
                }
            }
            .navigationTitle(navigationTitle)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(primaryActionTitle) { saveTask() }
                }
            }
            #endif
        }
        .alert("Unable to Save Task", isPresented: Binding(
            get: { saveErrorMessage != nil },
            set: { if !$0 { saveErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(saveErrorMessage ?? "An unknown error occurred.")
        }
    }

    private func saveTask() {
        do {
            try viewModel.saveTask(
                taskToEdit,
                title: title,
                notes: normalized(notes),
                dueDate: hasDueDate ? dueDate : nil,
                priority: priority,
                for: application,
                context: modelContext
            )
            dismiss()
        } catch {
            saveErrorMessage = error.localizedDescription
        }
    }

    private func normalized(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

private struct ApplicationChecklistSection: View {
    @Environment(\.modelContext) private var modelContext
    @Bindable var application: JobApplication
    let viewModel: ApplicationDetailViewModel
    let onEditTask: (ApplicationTask) -> Void
    let onOpenTaskAction: (ApplicationTask) -> Void
    let onError: (String) -> Void

    @State private var showingCompletedTasks = false

    private var openTasks: [ApplicationTask] {
        application.sortedChecklistTasks.filter { !$0.isCompleted }
    }

    private var completedTasks: [ApplicationTask] {
        application.sortedChecklistTasks.filter(\.isCompleted)
    }

    private var emptyMessage: String {
        switch application.status {
        case .saved:
            return "Checklist items will appear automatically as you prep this role."
        case .applied:
            return "Pipeline will keep stage-based application follow-through here."
        case .interviewing:
            return "Interview prep steps will appear here when they apply to this role."
        case .offered:
            return "Offer-stage checklist items will appear here when they apply."
        case .rejected, .archived, .custom(_):
            return "No smart checklist items are active for this application."
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if openTasks.isEmpty {
                Text(emptyMessage)
                    .typography(.footnote)
                    .foregroundStyle(DesignSystem.Colors.ink2)
                    .padding(.vertical, 8)
            }
            ForEach(Array((openTasks + (showingCompletedTasks ? completedTasks : [])).enumerated()), id: \.element.id) { index, task in
                if index > 0 { Hairline() }
                ApplicationTaskRow(
                    task: task,
                    actionLabel: task.actionKind == .none ? nil : "Open",
                    deleteLabel: "Dismiss",
                    deleteConfirmationTitle: "Dismiss checklist item",
                    deleteConfirmationMessage: "This checklist item will stay hidden for this application.",
                    onToggleCompletion: { setCompletion(!task.isCompleted, for: task) },
                    onAction: { onOpenTaskAction(task) },
                    onEdit: { onEditTask(task) },
                    onDelete: { deleteTask(task) }
                )
            }
            if !completedTasks.isEmpty {
                CompletedTasksToggle(count: completedTasks.count, isExpanded: $showingCompletedTasks)
            }
        }
    }

    private func setCompletion(_ isCompleted: Bool, for task: ApplicationTask) {
        do {
            try viewModel.setTaskCompletion(isCompleted, for: task, in: application, context: modelContext)
        } catch {
            onError(error.localizedDescription)
        }
    }

    private func deleteTask(_ task: ApplicationTask) {
        do {
            try viewModel.deleteTask(task, from: application, context: modelContext)
        } catch {
            onError(error.localizedDescription)
        }
    }
}

private struct ApplicationTasksSection: View {
    @Environment(\.modelContext) private var modelContext
    @Bindable var application: JobApplication
    let viewModel: ApplicationDetailViewModel
    let onAddTask: () -> Void
    let onEditTask: (ApplicationTask) -> Void
    let onError: (String) -> Void

    @State private var showingCompletedTasks = false

    private var openTasks: [ApplicationTask] {
        application.sortedManualTasks.filter { !$0.isCompleted }
    }

    private var completedTasks: [ApplicationTask] {
        application.sortedManualTasks.filter(\.isCompleted)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if openTasks.isEmpty {
                Text("No open tasks. Track prep work, follow-through, and deadlines specific to this application.")
                    .typography(.footnote)
                    .foregroundStyle(DesignSystem.Colors.ink2)
                    .padding(.vertical, 8)
            }
            ForEach(Array((openTasks + (showingCompletedTasks ? completedTasks : [])).enumerated()), id: \.element.id) { index, task in
                if index > 0 { Hairline() }
                ApplicationTaskRow(
                    task: task,
                    onToggleCompletion: { setCompletion(!task.isCompleted, for: task) },
                    onEdit: { onEditTask(task) },
                    onDelete: { deleteTask(task) }
                )
            }
            if !completedTasks.isEmpty {
                CompletedTasksToggle(count: completedTasks.count, isExpanded: $showingCompletedTasks)
            }
            Button {
                onAddTask()
            } label: {
                HStack(spacing: 6) { Icon(.add, size: 14); Text("Add task") }
            }
            .accessibilityIdentifier("Add Task")
            .buttonStyle(.quiet)
            .controlSize(.small)
            .padding(.top, 8)
            .interactiveHandCursor()
        }
    }

    private func setCompletion(_ isCompleted: Bool, for task: ApplicationTask) {
        do {
            try viewModel.setTaskCompletion(isCompleted, for: task, in: application, context: modelContext)
        } catch {
            onError(error.localizedDescription)
        }
    }

    private func deleteTask(_ task: ApplicationTask) {
        do {
            try viewModel.deleteTask(task, from: application, context: modelContext)
        } catch {
            onError(error.localizedDescription)
        }
    }
}

private struct SmartFollowUpSection: View {
    @Environment(\.modelContext) private var modelContext
    @Bindable var application: JobApplication
    let viewModel: ApplicationDetailViewModel
    let onGenerate: (FollowUpStep) -> Void
    let onError: (String) -> Void

    @State private var showingHistory = false

    private var activeSteps: [FollowUpStep] {
        application.activeFollowUpSteps
    }

    private var inactiveSteps: [FollowUpStep] {
        application.sortedFollowUpSteps.filter { !$0.isActive }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Follow-ups")
                    .typography(.headline)
                    .foregroundStyle(DesignSystem.Colors.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if !activeSteps.isEmpty {
                    Text("\(activeSteps.count) active")
                        .typography(.footnote)
                        .foregroundStyle(DesignSystem.Colors.ink3)
                }
            }

            if application.sortedFollowUpSteps.isEmpty {
                Text("When this application reaches Applied, Pipeline builds a staged follow-up cadence here.")
                    .typography(.footnote)
                    .foregroundStyle(DesignSystem.Colors.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(Array(activeSteps.enumerated()), id: \.element.id) { index, step in
                    FollowUpStepRow(
                        step: step,
                        application: application,
                        isExpanded: index == 0,
                        onGenerate: step.kind.supportsDraftGeneration ? { onGenerate(step) } : nil,
                        onSnooze: {
                            snooze(step)
                        },
                        onMarkDone: {
                            markDone(step)
                        },
                        onArchive: step.kind == .archiveSuggestion ? {
                            archiveApplication()
                        } : nil,
                        onDismiss: step.kind == .archiveSuggestion ? {
                            dismiss(step)
                        } : nil
                    )
                    Hairline()
                }
            }

            if !inactiveSteps.isEmpty {
                Button {
                    showingHistory.toggle()
                } label: {
                    HStack(spacing: 6) {
                        Text("History").fontWeight(.semibold)
                        Text("\(inactiveSteps.count)").monospacedDigit()
                        Icon(.forward, size: 12).rotationEffect(.degrees(showingHistory ? 90 : 0))
                    }
                    .typography(.body)
                    .foregroundStyle(DesignSystem.Colors.ink2)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(showingHistory ? "Shown" : "Hidden")
                if showingHistory {
                    ForEach(inactiveSteps) { step in
                        FollowUpStepRow(step: step, application: application)
                        Hairline()
                    }
                }
            }
        }
    }

    private func snooze(_ step: FollowUpStep) {
        do {
            try viewModel.snoozeFollowUpStep(
                step,
                by: step.kind == .archiveSuggestion ? 7 : 3,
                for: application,
                context: modelContext
            )
        } catch {
            onError(error.localizedDescription)
        }
    }

    private func markDone(_ step: FollowUpStep) {
        do {
            try viewModel.markFollowUpStepDone(step, for: application, context: modelContext)
        } catch {
            onError(error.localizedDescription)
        }
    }

    private func dismiss(_ step: FollowUpStep) {
        do {
            try viewModel.dismissFollowUpStep(step, for: application, context: modelContext)
        } catch {
            onError(error.localizedDescription)
        }
    }

    private func archiveApplication() {
        do {
            try viewModel.archive(application, context: modelContext)
        } catch {
            onError(error.localizedDescription)
        }
    }
}

private struct FollowUpStepRow: View {
    let step: FollowUpStep
    let application: JobApplication
    var isExpanded = false
    var onGenerate: (() -> Void)?
    var onSnooze: (() -> Void)?
    var onMarkDone: (() -> Void)?
    var onArchive: (() -> Void)?
    var onDismiss: (() -> Void)?

    private var dueLabel: String {
        switch step.state {
        case .completed:
            return "Done " + (step.completedAt?.formatted(.dateTime.day().month(.abbreviated)) ?? "")
        case .dismissed:
            return "Dismissed"
        case .snoozed:
            return "Snoozed to " + step.dueDate.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        case .pending:
            if Calendar.current.isDateInToday(step.dueDate) { return "Due today" }
            return "Due " + step.dueDate.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        }
    }

    private var isDueNow: Bool {
        step.state == .pending && Calendar.current.startOfDay(for: step.dueDate) <= Calendar.current.startOfDay(for: Date())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(step.kind.displayName)
                    .typography(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(DesignSystem.Colors.ink)
                Spacer(minLength: 8)
                Text(dueLabel)
                    .typography(.footnote)
                    .fontWeight(isDueNow ? .semibold : .regular)
                    .foregroundStyle(isDueNow ? DesignSystem.Colors.ink : DesignSystem.Colors.ink3)
            }
            Text(step.kind.rationaleText)
                .typography(.footnote)
                .foregroundStyle(DesignSystem.Colors.ink2)
                .fixedSize(horizontal: false, vertical: true)
            if let subject = step.lastGeneratedSubject, !subject.isEmpty {
                Text("Saved draft: \(subject)")
                    .typography(.caption)
                    .foregroundStyle(DesignSystem.Colors.ink3)
                    .lineLimit(1)
            }
            if isExpanded, hasActions {
                HStack(spacing: DesignSystem.Spacing.sm) {
                    if let onGenerate {
                        Button { onGenerate() } label: {
                            HStack(spacing: 6) { Icon(.ai, size: 16); Text("Generate draft") }
                        }
                        .buttonStyle(.ink)
                        .controlSize(.small)
                    }
                    if let onSnooze {
                        Button("Snooze") { onSnooze() }
                            .buttonStyle(.quiet)
                            .controlSize(.small)
                            .accessibilityLabel("Snooze \(step.kind == .archiveSuggestion ? 7 : 3) days")
                    }
                    if let onMarkDone {
                        Button("Done") { onMarkDone() }
                            .buttonStyle(.quiet)
                            .controlSize(.small)
                            .accessibilityLabel("Mark done")
                    }
                    Spacer(minLength: 0)
                    if onArchive != nil || onDismiss != nil { moreMenu }
                }
                .padding(.top, DesignSystem.Spacing.sm)
            }
        }
        .padding(.vertical, 6)
        .contextMenu { if hasActions { menuItems } }
    }

    private var hasActions: Bool {
        onGenerate != nil || onSnooze != nil || onMarkDone != nil || onArchive != nil || onDismiss != nil
    }

    private var moreMenu: some View {
        Menu { menuItems } label: {
            Icon(.more, size: 18)
                .foregroundStyle(DesignSystem.Colors.ink2)
                .frame(width: 44, height: 32)
                .background(DesignSystem.Colors.inset, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("More follow-up actions")
    }

    @ViewBuilder
    private var menuItems: some View {
        if let onGenerate { Button("Generate draft") { onGenerate() } }
        if let onSnooze { Button("Snooze \(step.kind == .archiveSuggestion ? 7 : 3) days") { onSnooze() } }
        if let onMarkDone { Button("Mark done") { onMarkDone() } }
        if let onArchive { Button("Archive application") { onArchive() } }
        if let onDismiss { Button("Dismiss") { onDismiss() } }
    }
}

private struct ApplicationChecklistSuggestionsSection: View {
    @Bindable var viewModel: ChecklistSuggestionsViewModel

    private var buttonTitle: String {
        viewModel.hasGeneratedSuggestions ? "Refresh" : "Suggest"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center) {
                ApplicationSubheading("Suggested tasks")
                Spacer()
                Button {
                    Task { await viewModel.generate() }
                } label: {
                    HStack(spacing: 6) {
                        if viewModel.isLoading { ProgressView().controlSize(.mini) } else { Icon(.ai, size: 14) }
                        Text(buttonTitle)
                    }
                }
                .buttonStyle(.quiet)
                .controlSize(.small)
                .disabled(viewModel.isLoading)
                .accessibilityIdentifier(buttonTitle)
                .interactiveHandCursor()
            }

            if viewModel.isLoading && viewModel.pendingSuggestions.isEmpty {
                Text("Generating role-specific next steps…")
                    .typography(.footnote)
                    .foregroundStyle(DesignSystem.Colors.ink2)
            } else if viewModel.pendingSuggestions.isEmpty {
                Text("Optional, job-specific next steps. Accepted ones become normal tasks and do not change the base checklist. They get better after you add notes, company research or interview context.")
                    .typography(.caption)
                    .foregroundStyle(DesignSystem.Colors.ink3)
            } else {
                ForEach(viewModel.pendingSuggestions) { suggestion in
                    ApplicationChecklistSuggestionRow(
                        suggestion: suggestion,
                        onAccept: { viewModel.accept(suggestion) },
                        onDismiss: { viewModel.dismiss(suggestion) }
                    )
                }
            }
        }
        .padding(.top, 4)
    }
}

/// "Completed 3" row that shows or hides finished tasks.
private struct CompletedTasksToggle: View {
    let count: Int
    @Binding var isExpanded: Bool

    var body: some View {
        Button { isExpanded.toggle() } label: {
            HStack(spacing: 4) {
                Text("Completed \(count)")
                Icon(.forward, size: 12).rotationEffect(.degrees(isExpanded ? 90 : 0))
            }
            .typography(.footnote)
            .fontWeight(.semibold)
            .foregroundStyle(DesignSystem.Colors.ink2)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isExpanded ? "Shown" : "Hidden")
        .interactiveHandCursor()
    }
}

private struct ApplicationTaskRow: View {
    let task: ApplicationTask
    var actionLabel: String? = nil
    var deleteLabel: String = "Delete"
    var deleteConfirmationTitle: String = "Delete task"
    var deleteConfirmationMessage: String = "Are you sure you want to delete this task?"
    let onToggleCompletion: () -> Void
    var onAction: (() -> Void)? = nil
    let onEdit: () -> Void
    let onDelete: () -> Void

    @State private var showingDeleteConfirmation = false

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Button(action: onToggleCompletion) {
                CheckCircle(isOn: task.isCompleted).frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, -10)
            .accessibilityLabel(task.isCompleted ? "Mark not done: \(task.displayTitle)" : "Mark done: \(task.displayTitle)")
            .sensoryFeedback(.success, trigger: task.isCompleted) { _, new in new }
            .interactiveHandCursor()

            VStack(alignment: .leading, spacing: 1) {
                Text(task.displayTitle)
                    .typography(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(task.isCompleted ? DesignSystem.Colors.ink3 : DesignSystem.Colors.ink)
                    .drawnStrike(task.isCompleted)
                if let detail = detailLine {
                    Text(detail)
                        .typography(.footnote)
                        .foregroundStyle(isOverdue ? DesignSystem.Colors.warning : DesignSystem.Colors.ink2)
                }
                if let notes = task.normalizedNotes {
                    Text(notes)
                        .typography(.footnote)
                        .foregroundStyle(DesignSystem.Colors.ink2)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Menu {
                if let actionLabel, let onAction {
                    Button(actionLabel, action: onAction)
                }
                Button("Edit", action: onEdit)
                Button(deleteLabel, role: .destructive) { showingDeleteConfirmation = true }
            } label: {
                Icon(.more, size: 18).foregroundStyle(DesignSystem.Colors.ink2).frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .menuIndicatorHiddenOnMac()
            .accessibilityLabel("More for \(task.displayTitle)")
        }
        .padding(.vertical, 2)
        .confirmationDialog(
            deleteConfirmationTitle,
            isPresented: $showingDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button(deleteLabel, role: .destructive) { onDelete() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(deleteConfirmationMessage)
        }
    }

    private var isOverdue: Bool {
        guard let dueDate = task.dueDate, !task.isCompleted else { return false }
        return dueDate < Calendar.current.startOfDay(for: Date())
    }

    /// "Due today · High priority".
    private var detailLine: String? {
        var parts: [String] = []
        if let dueDate = task.dueDate {
            if Calendar.current.isDateInToday(dueDate) {
                parts.append("Due today")
            } else {
                parts.append((isOverdue ? "Overdue since " : "Due ") + dueDate.formatted(.dateTime.day().month(.abbreviated)))
            }
        }
        if task.priority != .medium { parts.append("\(task.priority.rawValue) priority") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

private struct ApplicationChecklistSuggestionRow: View {
    let suggestion: ApplicationChecklistSuggestion
    let onAccept: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(suggestion.displayTitle)
                .typography(.body).fontWeight(.semibold)

            if let rationale = suggestion.normalizedRationale {
                Text(rationale)
                    .typography(.caption)
                    .foregroundColor(DesignSystem.Colors.ink2)
            }

            HStack(spacing: 12) {
                Button("Add as Task") {
                    onAccept()
                }
                .buttonStyle(.plain)
                .foregroundColor(DesignSystem.Colors.ink)
                .interactiveHandCursor()

                Button("Dismiss", role: .destructive) {
                    onDismiss()
                }
                .buttonStyle(.plain)
                .interactiveHandCursor()
            }
            .typography(.caption).fontWeight(.semibold)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .appCard(cornerRadius: 14, elevated: true, shadow: false)
    }
}

struct JobPostingSection: View {
    let urlString: String
    @Environment(\.openURL) private var openURL

    private var displayURL: String {
        urlString.replacingOccurrences(of: #"^https?://(www\.)?"#, with: "", options: .regularExpression)
    }

    var body: some View {
        if let url = URL(string: urlString) {
            ApplicationLinkRow(icon: nil, title: "Open the original posting", subtitle: displayURL, trailingIcon: .openExternal) {
                openURL(url)
            }
        } else {
            Text(urlString)
                .typography(.footnote)
                .foregroundStyle(DesignSystem.Colors.ink2)
                .lineLimit(2)
                .truncationMode(.middle)
        }
    }
}

private struct JobDescriptionDenoiseReviewSheet: View {
    let originalDescription: String
    let cleanedDescription: String
    let onCancel: () -> Void
    let onReplace: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Group {
            #if os(macOS)
            VStack(spacing: 0) {
                header
                Divider().overlay(DesignSystem.Colors.line)
                comparisonBody
                Divider().overlay(DesignSystem.Colors.line)
                footer
            }
            .frame(width: 980, height: 680)
            .background(DesignSystem.Colors.ground)
            #else
            NavigationStack {
                comparisonBody
                    .navigationTitle("Review denoised description")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") {
                                onCancel()
                                dismiss()
                            }
                        }

                        ToolbarItem(placement: .confirmationAction) {
                            Button("Replace") {
                                onReplace()
                            }
                        }
                    }
            }
            .presentationDetents([.large])
            #endif
        }
    }

    #if os(macOS)
    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("Review denoised description")
                    .typography(.headline).fontWeight(.semibold)
                Text("Compare the original import against the cleaned version before replacing it.")
                    .typography(.body)
                    .foregroundStyle(DesignSystem.Colors.ink2)
            }

            Spacer()

            Button {
                onCancel()
                dismiss()
            } label: {
                Icon(.close, size: 13)
                    .frame(width: 28, height: 28)
                    .foregroundColor(DesignSystem.Colors.ink2)
                    .background(DesignSystem.Colors.inset)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .interactiveHandCursor()
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Spacer()

            Button("Cancel") {
                onCancel()
                dismiss()
            }
            .buttonStyle(.quiet)
            .interactiveHandCursor()

            Button("Replace description") {
                onReplace()
            }
            .buttonStyle(.ink)
            .interactiveHandCursor()
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .background(DesignSystem.Colors.inset)
    }
    #endif

    private var comparisonBody: some View {
        ScrollView {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 16) {
                    comparisonPane(title: "Original", description: originalDescription)
                    comparisonPane(title: "Cleaned", description: cleanedDescription)
                }

                VStack(spacing: 16) {
                    comparisonPane(title: "Original", description: originalDescription)
                    comparisonPane(title: "Cleaned", description: cleanedDescription)
                }
            }
            .padding(20)
        }
        .background(DesignSystem.Colors.ground)
    }

    private func comparisonPane(title: String, description: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .typography(.headline)

            ScrollView {
                Text(description)
                    .typography(.body)
                    .foregroundStyle(DesignSystem.Colors.ink2)
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 260, maxHeight: .infinity, alignment: .topLeading)
        .appCard(cornerRadius: 14, elevated: true, shadow: false)
    }
}

private struct InterviewLearningsSection: View {
    let application: JobApplication
    let applications: [JobApplication]
    let latestSnapshot: InterviewLearningSnapshot?
    let onDebriefLatest: () -> Void
    let onViewLearnings: () -> Void

    private let builder = InterviewLearningContextBuilder()

    private var context: InterviewLearningContext {
        builder.build(from: applications)
    }

    private var previewSignals: [String] {
        if let latestSnapshot {
            let combined = latestSnapshot.strengths + latestSnapshot.growthAreas
            if !combined.isEmpty {
                return Array(combined.prefix(3))
            }
        }

        return Array(builder.fallbackInsights(from: context).recommendedFocusAreas.prefix(3))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.ms) {
            ApplicationSectionHeader(title: "Interview learnings")
            ForEach(previewSignals, id: \.self) { signal in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Icon(.ai, size: 14).foregroundStyle(DesignSystem.Colors.ink)
                    Text(signal).foregroundStyle(DesignSystem.Colors.ink2)
                }
                .typography(.footnote)
            }
            VStack(spacing: 0) {
                row("View learnings", value: "\(context.companyCount) compan\(context.companyCount == 1 ? "y" : "ies")", action: onViewLearnings)
                Hairline()
                row("Debrief the latest interview", value: pendingText, action: onDebriefLatest)
                Hairline()
                row("Question bank", value: "\(context.questionCount) question\(context.questionCount == 1 ? "" : "s")", action: onViewLearnings)
            }
            .appCard(cornerRadius: DesignSystem.Radius.card, shadow: true)
            if previewSignals.isEmpty {
                Text("Save a few interview debriefs to surface personalized strengths, patterns, and prep prompts.")
                    .typography(.caption)
                    .foregroundStyle(DesignSystem.Colors.ink3)
                    .padding(.horizontal, 4)
            }
        }
    }

    private var pendingText: String {
        let count = application.pendingInterviewDebriefs.count
        return count == 0 ? "" : "\(count) pending"
    }

    private func row(_ title: String, value: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            CardRow {
                Text(title).typography(.body).foregroundStyle(DesignSystem.Colors.ink).frame(maxWidth: .infinity, alignment: .leading)
                if !value.isEmpty {
                    Text(value).typography(.footnote).monospacedDigit().foregroundStyle(DesignSystem.Colors.ink2).lineLimit(1)
                }
                Icon(.forward, size: 16).foregroundStyle(DesignSystem.Colors.ink3)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .interactiveHandCursor()
    }
}

private struct InterviewDebriefSheet: View {
    @State var viewModel: InterviewDebriefViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        @Bindable var bindableViewModel = viewModel

        NavigationStack {
            #if os(macOS)
            VStack(spacing: 0) {
                // Header
                HStack {
                    Text("Interview debrief")
                        .typography(.headline).fontWeight(.semibold)
                    Spacer()
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 16)

                Divider().overlay(DesignSystem.Colors.line)

                // Content
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        // Questions Card
                        VStack(alignment: .leading, spacing: 14) {
                            Text("Questions asked")
                                .typography(.section)
                                .foregroundStyle(DesignSystem.Colors.ink3)

                            VStack(alignment: .leading, spacing: 14) {
                                ForEach($bindableViewModel.questions) { $question in
                                    VStack(alignment: .leading, spacing: 10) {
                                        TextField("Question asked", text: $question.prompt, axis: .vertical)
                                            .lineLimit(2 ... 4)
                                            .textFieldStyle(.plain)
                                            .appInput()

                                        Picker("Category", selection: $question.category) {
                                            ForEach(InterviewQuestionCategory.allCases) { category in
                                                Text(category.displayName).tag(category)
                                            }
                                        }

                                        TextField("How did you answer?", text: $question.answerNotes, axis: .vertical)
                                            .lineLimit(2 ... 4)
                                            .textFieldStyle(.plain)
                                            .appInput()

                                        TextField("Interviewer hint or context", text: $question.interviewerHint, axis: .vertical)
                                            .lineLimit(1 ... 3)
                                            .textFieldStyle(.plain)
                                            .appInput()

                                        HStack {
                                            Spacer()
                                            Button("Remove", role: .destructive) {
                                                viewModel.removeQuestion(id: question.id)
                                            }
                                            .typography(.caption)
                                        }
                                    }
                                    .padding(14)
                                    .appCard()
                                }

                                Button {
                                    viewModel.addQuestion()
                                } label: {
                                    AppLabel("Add question", icon: .add)
                                        .typography(.body).fontWeight(.medium)
                                        .foregroundColor(DesignSystem.Colors.ink)
                                }
                                .buttonStyle(.plain)
                                .interactiveHandCursor()
                            }
                        }
                        .padding(DesignSystem.Spacing.md)
                        .appCard(elevated: true)

                        // Confidence Card
                        VStack(alignment: .leading, spacing: 14) {
                            Text("Confidence")
                                .typography(.section)
                                .foregroundStyle(DesignSystem.Colors.ink3)

                            Stepper(value: $bindableViewModel.confidence, in: 1 ... 5) {
                                HStack {
                                    Text("How confident do you feel?")
                                        .typography(.body)
                                    Spacer()
                                    Text("\(viewModel.confidence)/5")
                                        .typography(.body).fontWeight(.semibold)
                                        .foregroundColor(DesignSystem.Colors.ink2)
                                }
                            }
                        }
                        .padding(DesignSystem.Spacing.md)
                        .appCard(elevated: true)

                        // Reflection Card
                        VStack(alignment: .leading, spacing: 14) {
                            Text("Reflection")
                                .typography(.section)
                                .foregroundStyle(DesignSystem.Colors.ink3)

                            VStack(alignment: .leading, spacing: 12) {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("What went well?")
                                        .typography(.caption).fontWeight(.medium)
                                        .foregroundColor(DesignSystem.Colors.ink2)
                                    TextField("", text: $bindableViewModel.whatWentWell, axis: .vertical)
                                        .lineLimit(2 ... 5)
                                        .textFieldStyle(.plain)
                                        .appInput()
                                }

                                VStack(alignment: .leading, spacing: 6) {
                                    Text("What would you do differently?")
                                        .typography(.caption).fontWeight(.medium)
                                        .foregroundColor(DesignSystem.Colors.ink2)
                                    TextField("", text: $bindableViewModel.wouldDoDifferently, axis: .vertical)
                                        .lineLimit(2 ... 5)
                                        .textFieldStyle(.plain)
                                        .appInput()
                                }

                                VStack(alignment: .leading, spacing: 6) {
                                    Text("Anything else to remember?")
                                        .typography(.caption).fontWeight(.medium)
                                        .foregroundColor(DesignSystem.Colors.ink2)
                                    TextField("", text: $bindableViewModel.overallNotes, axis: .vertical)
                                        .lineLimit(2 ... 5)
                                        .textFieldStyle(.plain)
                                        .appInput()
                                }
                            }
                        }
                        .padding(DesignSystem.Spacing.md)
                        .appCard(elevated: true)

                        // Follow-up Action Items Card
                        VStack(alignment: .leading, spacing: 14) {
                            HStack {
                                Text("Follow-up action items")
                                    .typography(.section)
                                    .foregroundStyle(DesignSystem.Colors.ink3)
                                Spacer()
                            }

                            Text("These become real tasks when you save the debrief.")
                                .typography(.caption)
                                .foregroundColor(DesignSystem.Colors.ink2)

                            VStack(alignment: .leading, spacing: 10) {
                                ForEach($bindableViewModel.followUpItems) { $item in
                                    VStack(alignment: .leading, spacing: 8) {
                                        TextField("Action item", text: $item.title)
                                            .textFieldStyle(.plain)
                                            .appInput()

                                        TextField("Optional notes", text: $item.notes, axis: .vertical)
                                            .lineLimit(1 ... 3)
                                            .textFieldStyle(.plain)
                                            .appInput()

                                        HStack {
                                            Spacer()
                                            Button("Remove", role: .destructive) {
                                                viewModel.removeFollowUpItem(id: item.id)
                                            }
                                            .typography(.caption)
                                        }
                                    }
                                    .padding(14)
                                    .appCard()
                                }

                                Button {
                                    viewModel.addFollowUpItem()
                                } label: {
                                    AppLabel("Add action item", icon: .add)
                                        .typography(.body).fontWeight(.medium)
                                        .foregroundColor(DesignSystem.Colors.ink)
                                }
                                .buttonStyle(.plain)
                                .interactiveHandCursor()
                            }
                        }
                        .padding(DesignSystem.Spacing.md)
                        .appCard(elevated: true)
                    }
                    .padding(24)
                }

                Divider().overlay(DesignSystem.Colors.line)

                // Footer
                HStack {
                    Button("Cancel") { dismiss() }
                        .buttonStyle(.quiet)
                        .interactiveHandCursor()

                    Spacer()

                    Button("Save") {
                        do {
                            try viewModel.save()
                            dismiss()
                        } catch {
                            viewModel.errorMessage = error.localizedDescription
                        }
                    }
                    .buttonStyle(.ink)
                    .interactiveHandCursor()
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 14)
            }
            .frame(minWidth: 640, idealWidth: 740, minHeight: 660, idealHeight: 780)
            .background(DesignSystem.Colors.ground)
            #else
            Form {
                Section("Questions asked") {
                    ForEach($bindableViewModel.questions) { $question in
                        VStack(alignment: .leading, spacing: 10) {
                            TextField("Question asked", text: $question.prompt, axis: .vertical)
                                .lineLimit(2 ... 4)
                            Picker("Category", selection: $question.category) {
                                ForEach(InterviewQuestionCategory.allCases) { category in
                                    Text(category.displayName).tag(category)
                                }
                            }
                            TextField("How did you answer?", text: $question.answerNotes, axis: .vertical)
                                .lineLimit(2 ... 4)
                            TextField("Interviewer hint or context", text: $question.interviewerHint, axis: .vertical)
                                .lineLimit(1 ... 3)
                            HStack {
                                Spacer()
                                Button("Remove", role: .destructive) {
                                    viewModel.removeQuestion(id: question.id)
                                }
                                .typography(.caption)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    Button {
                        viewModel.addQuestion()
                    } label: {
                        AppLabel("Add question", icon: .add)
                    }
                }
                Section("Confidence") {
                    Stepper(value: $bindableViewModel.confidence, in: 1 ... 5) {
                        HStack {
                            Text("How confident do you feel?")
                            Spacer()
                            Text("\(viewModel.confidence)/5")
                                .foregroundColor(DesignSystem.Colors.ink2)
                        }
                    }
                }
                Section("Reflection") {
                    TextField("What went well?", text: $bindableViewModel.whatWentWell, axis: .vertical)
                        .lineLimit(2 ... 5)
                    TextField("What would you do differently?", text: $bindableViewModel.wouldDoDifferently, axis: .vertical)
                        .lineLimit(2 ... 5)
                    TextField("Anything else to remember?", text: $bindableViewModel.overallNotes, axis: .vertical)
                        .lineLimit(2 ... 5)
                }
                Section("Follow-up action items") {
                    Text("These become real tasks when you save the debrief.")
                        .typography(.caption)
                        .foregroundColor(DesignSystem.Colors.ink2)
                    ForEach($bindableViewModel.followUpItems) { $item in
                        VStack(alignment: .leading, spacing: 10) {
                            TextField("Action item", text: $item.title)
                            TextField("Optional notes", text: $item.notes, axis: .vertical)
                                .lineLimit(1 ... 3)
                            HStack {
                                Spacer()
                                Button("Remove", role: .destructive) {
                                    viewModel.removeFollowUpItem(id: item.id)
                                }
                                .typography(.caption)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    Button {
                        viewModel.addFollowUpItem()
                    } label: {
                        AppLabel("Add action item", icon: .add)
                    }
                }
            }
            .navigationTitle("Interview debrief")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        do {
                            try viewModel.save()
                            dismiss()
                        } catch {
                            viewModel.errorMessage = error.localizedDescription
                        }
                    }
                }
            }
            #endif
        }
        .alert("Unable to Save Debrief", isPresented: Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "An unknown error occurred.")
        }
    }
}

private struct InterviewLearningsView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case patterns = "Patterns"
        case questionBank = "Question bank"

        var id: String { rawValue }
    }

    @State var viewModel: InterviewLearningsViewModel
    @State private var selectedTab: Tab = .patterns
    @State private var searchText = ""
    @State private var selectedCategory: InterviewQuestionCategory?
    @State private var selectedCompany = "All companies"
    @State private var selectedStage = "All stages"
    @Environment(\.dismiss) private var dismiss

    private var effectiveSnapshot: InterviewLearningSnapshot? {
        viewModel.snapshot ?? viewModel.fallbackSnapshot
    }

    private var availableCompanies: [String] {
        ["All companies"] + Array(Set(viewModel.questionBankEntries.map(\.companyName))).sorted()
    }

    private var availableStages: [String] {
        ["All stages"] + Array(
            Set(viewModel.questionBankEntries.compactMap { $0.interviewStage?.displayName })
        ).sorted()
    }

    private var filteredEntries: [InterviewQuestionBankEntry] {
        viewModel.questionBankEntries.filter { entry in
            let matchesSearch = searchText.isEmpty ||
                entry.question.localizedCaseInsensitiveContains(searchText) ||
                entry.companyName.localizedCaseInsensitiveContains(searchText) ||
                entry.role.localizedCaseInsensitiveContains(searchText) ||
                (entry.answerNotes?.localizedCaseInsensitiveContains(searchText) ?? false)

            let matchesCategory = selectedCategory == nil || entry.category == selectedCategory
            let matchesCompany = selectedCompany == "All companies" || entry.companyName == selectedCompany
            let matchesStage = selectedStage == "All stages" || entry.interviewStage?.displayName == selectedStage
            return matchesSearch && matchesCategory && matchesCompany && matchesStage
        }
    }

    private var groupedEntries: [(InterviewQuestionCategory, [InterviewQuestionBankEntry])] {
        Dictionary(grouping: filteredEntries, by: \.category)
            .map { category, entries in
                (category, entries.sorted { $0.occurredAt > $1.occurredAt })
            }
            .sorted { $0.0.displayName < $1.0.displayName }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("View", selection: $selectedTab) {
                    ForEach(Tab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .padding()

                if selectedTab == .patterns {
                    patternsView
                } else {
                    questionBankView
                }
            }
            .navigationTitle("Interview learnings")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .automatic) {
                    Button {
                        Task { await viewModel.refresh() }
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .disabled(viewModel.isLoading)
                }
            }
            #if os(macOS)
            .frame(minWidth: 760, idealWidth: 900, minHeight: 640, idealHeight: 760)
            #endif
        }
        .task {
            viewModel.load()
        }
        .alert("Interview learnings error", isPresented: Binding(
            get: { viewModel.error != nil },
            set: { if !$0 { viewModel.error = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.error ?? "An unknown error occurred.")
        }
    }

    private var patternsView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if viewModel.isLoading {
                    ProgressView("Refreshing interview learnings…")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                if let effectiveSnapshot {
                    patternCard("Strengths", items: effectiveSnapshot.strengths, icon: "bolt.fill", tint: DesignSystem.Colors.ink)
                    patternCard("Growth areas", items: effectiveSnapshot.growthAreas, icon: "scope", tint: DesignSystem.Colors.ink)
                    patternCard("Recurring themes", items: effectiveSnapshot.recurringThemes, icon: "repeat", tint: DesignSystem.Colors.ink)
                    patternCard("Company patterns", items: effectiveSnapshot.companyPatterns, icon: "building.2.fill", tint: DesignSystem.Colors.ink)
                    patternCard("Recommended focus", items: effectiveSnapshot.recommendedFocusAreas, icon: "target", tint: DesignSystem.Colors.ink)
                } else {
                    ContentUnavailableView(
                        "No learnings yet",
                        systemImage: "brain",
                        description: Text("Complete at least one interview debrief to build your personal question bank and patterns.")
                    )
                    .frame(maxWidth: .infinity, minHeight: 260)
                }
            }
            .padding(20)
        }
    }

    private var questionBankView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SearchBar(text: $searchText, placeholder: "Search questions, companies, or notes...")

                HStack(spacing: 12) {
                    Menu {
                        Button("All categories") { selectedCategory = nil }
                        ForEach(InterviewQuestionCategory.allCases) { category in
                            Button(category.displayName) {
                                selectedCategory = category
                            }
                        }
                    } label: {
                        filterLabel(selectedCategory?.displayName ?? "All categories")
                    }
                    .interactiveHandCursor()

                    Menu {
                        ForEach(availableCompanies, id: \.self) { company in
                            Button(company) { selectedCompany = company }
                        }
                    } label: {
                        filterLabel(selectedCompany)
                    }
                    .interactiveHandCursor()

                    Menu {
                        ForEach(availableStages, id: \.self) { stage in
                            Button(stage) { selectedStage = stage }
                        }
                    } label: {
                        filterLabel(selectedStage)
                    }
                    .interactiveHandCursor()

                    Spacer()
                }

                if filteredEntries.isEmpty {
                    ContentUnavailableView(
                        "No matching questions",
                        systemImage: "text.book.closed",
                        description: Text("Adjust your filters or complete more debriefs to build the question bank.")
                    )
                    .frame(maxWidth: .infinity, minHeight: 260)
                } else {
                    ForEach(groupedEntries, id: \.0) { category, entries in
                        VStack(alignment: .leading, spacing: 12) {
                            Text(category.displayName)
                                .typography(.headline)

                            ForEach(entries, id: \.id) { entry in
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(entry.question)
                                        .typography(.body).fontWeight(.semibold)
                                    Text("\(entry.companyName) • \(entry.role)")
                                        .typography(.caption)
                                        .foregroundColor(DesignSystem.Colors.ink2)
                                    if let stage = entry.interviewStage {
                                        Text(stage.displayName)
                                            .typography(.caption)
                                            .foregroundColor(DesignSystem.Colors.ink2)
                                    }
                                    if let answerNotes = entry.answerNotes, !answerNotes.isEmpty {
                                        Text(answerNotes)
                                            .typography(.caption)
                                            .foregroundColor(DesignSystem.Colors.ink2)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(14)
                                .appCard(cornerRadius: 14, elevated: true, shadow: false)
                            }
                        }
                    }
                }
            }
            .padding(20)
        }
    }

    private func patternCard(_ title: String, items: [String], icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .foregroundColor(tint)
                Text(title)
                    .typography(.headline)
            }

            if items.isEmpty {
                Text("Not enough history yet.")
                    .typography(.caption)
                    .foregroundColor(DesignSystem.Colors.ink2)
            } else {
                ForEach(items, id: \.self) { item in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "circle.fill")
                            .font(.system(size: 6))
                            .foregroundColor(tint)
                            .padding(.top, 6)
                        Text(item)
                            .typography(.caption)
                            .foregroundColor(DesignSystem.Colors.ink2)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard(cornerRadius: 14, elevated: true, shadow: false)
    }

    private func filterLabel(_ title: String) -> some View {
        HStack(spacing: 6) {
            Text(title)
            Icon(.expand, size: 16)
                .typography(.caption)
        }
        .typography(.caption).fontWeight(.semibold)
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(DesignSystem.Colors.ink2.opacity(0.12))
        .clipShape(Capsule())
    }
}

private struct RejectionAnalysisSection: View {
    @Environment(\.colorScheme) private var colorScheme

    let application: JobApplication
    let latestSnapshot: RejectionLearningSnapshot?
    let recoverySuggestions: [RejectionRecoverySuggestion]
    let hasConfiguredAI: Bool
    let isAnalyzing: Bool
    let onFillLog: () -> Void
    let onAnalyze: () -> Void

    private var latestLog: RejectionLog? {
        application.latestRejectionLog
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                AppLabel("Rejection analysis", icon: .refresh)
                    .typography(.headline)

                Spacer()

                if application.latestRejectionActivity != nil {
                    Button(latestLog == nil ? "Complete log" : "Edit log") {
                        onFillLog()
                    }
                    .buttonStyle(.plain)
                    .foregroundColor(DesignSystem.Colors.ink)
                    .interactiveHandCursor()
                }
            }

            if application.needsRejectionLog {
                bannerCard(
                    title: "Rejection log missing",
                    body: "Capture the stage, likely reason, and any feedback so Pipeline can turn this rejection into a useful learning signal.",
                    accent: DesignSystem.Colors.warning,
                    actionTitle: "Complete log",
                    action: onFillLog
                )
            } else if let latestLog {
                loggedState(log: latestLog)
            }

            if !recoverySuggestions.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Recovery suggestions")
                        .typography(.body).fontWeight(.semibold)

                    ForEach(recoverySuggestions) { suggestion in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(suggestion.title)
                                .typography(.body).fontWeight(.medium)
                            Text(suggestion.body)
                                .typography(.caption)
                                .foregroundColor(DesignSystem.Colors.ink2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(DesignSystem.Colors.inset)
                        )
                    }
                }
            }

            if let latestSnapshot, latestSnapshot.rejectionCount >= 3 {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Global signals")
                            .typography(.body).fontWeight(.semibold)

                        Spacer()

                        Button {
                            onAnalyze()
                        } label: {
                            AppLabel("Refresh", icon: .refresh)
                        }
                        .buttonStyle(.plain)
                        .foregroundColor(DesignSystem.Colors.ink)
                        .disabled(isAnalyzing)
                        .interactiveHandCursor()
                    }

                    if isAnalyzing {
                        ProgressView("Refreshing rejection learnings…")
                            .typography(.caption)
                    }

                    signalGroup(title: "Patterns", items: latestSnapshot.patternSignals, icon: "waveform.path.ecg")
                    signalGroup(title: "Targeting", items: latestSnapshot.targetingSignals, icon: "scope")
                    signalGroup(title: "Process", items: latestSnapshot.processSignals, icon: "list.clipboard")
                }
            } else if application.latestRejectionLog != nil {
                bannerCard(
                    title: hasConfiguredAI ? "Analyze patterns after a few more rejections" : "Configure AI to analyze rejection patterns",
                    body: hasConfiguredAI
                        ? "Pipeline will start surfacing higher-confidence rejection learnings once you have at least 3 logged rejections."
                        : "Capture rejection logs now, then add an AI provider in Settings when you want Pipeline to synthesize patterns and recovery ideas.",
                    accent: hasConfiguredAI ? DesignSystem.Colors.ink : DesignSystem.Colors.ink2,
                    actionTitle: hasConfiguredAI ? "Analyze now" : nil,
                    action: onAnalyze
                )
            }
        }
        .padding(16)
        .appCard(cornerRadius: 14, elevated: true, shadow: false)
    }

    private func loggedState(log: RejectionLog) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                capsule(log.stageCategory.displayName)
                capsule(log.reasonCategory.displayName)
                capsule(log.feedbackSource.displayName)
                if log.doNotReapply {
                    capsule("Do not reapply", tint: DesignSystem.Colors.destructive)
                }
            }

            if let feedback = log.feedbackText {
                detailBlock(title: "Feedback", body: feedback)
            }

            if let reflection = log.candidateReflection {
                detailBlock(title: "Reflection", body: reflection)
            }
        }
    }

    private func signalGroup(title: String, items: [String], icon: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: icon)
                .typography(.caption).fontWeight(.semibold)
                .foregroundColor(DesignSystem.Colors.ink2)

            if items.isEmpty {
                Text("No \(title.lowercased()) yet.")
                    .typography(.caption)
                    .foregroundColor(DesignSystem.Colors.ink2)
            } else {
                ForEach(items, id: \.self) { item in
                    HStack(alignment: .top, spacing: 8) {
                        Icon(.ai, size: 16)
                            .typography(.caption)
                            .foregroundColor(DesignSystem.Colors.ink)
                            .padding(.top, 2)
                        Text(item)
                            .typography(.caption)
                            .foregroundColor(DesignSystem.Colors.ink2)
                    }
                }
            }
        }
    }

    private func bannerCard(
        title: String,
        body: String,
        accent: Color,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .typography(.body).fontWeight(.semibold)

            Text(body)
                .typography(.caption)
                .foregroundColor(DesignSystem.Colors.ink2)

            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.ink)
                    .controlSize(.small)
                    .interactiveHandCursor()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(accent.opacity(colorScheme == .dark ? 0.16 : 0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(accent.opacity(0.25), lineWidth: 1)
        )
    }

    private func detailBlock(title: String, body: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .typography(.caption).fontWeight(.semibold)
                .foregroundColor(DesignSystem.Colors.ink2)
            Text(body)
                .typography(.caption)
                .foregroundColor(DesignSystem.Colors.ink2)
        }
    }

    private func capsule(_ text: String, tint: Color = DesignSystem.Colors.ink2) -> some View {
        Text(text)
            .typography(.caption).fontWeight(.semibold)
            .foregroundColor(tint)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(tint.opacity(colorScheme == .dark ? 0.18 : 0.10))
            .clipShape(Capsule())
    }
}

struct RejectionLogSheet: View {
    @State var viewModel: RejectionLogEditorViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    let onSaved: (() -> Void)?

    var body: some View {
        @Bindable var bindableViewModel = viewModel

        NavigationStack {
            #if os(macOS)
            VStack(spacing: 0) {
                // Header
                HStack {
                    Text("Rejection log")
                        .typography(.headline).fontWeight(.semibold)
                    Spacer()
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 16)

                Divider().overlay(DesignSystem.Colors.line)

                // Content
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        // Stage Card
                        VStack(alignment: .leading, spacing: 14) {
                            Text("Stage")
                                .typography(.section)
                                .foregroundStyle(DesignSystem.Colors.ink3)

                            VStack(alignment: .leading, spacing: 6) {
                                Text("Rejected at")
                                    .typography(.caption).fontWeight(.medium)
                                    .foregroundColor(DesignSystem.Colors.ink2)
                                Picker("", selection: $bindableViewModel.stageCategory) {
                                    ForEach(RejectionStageCategory.allCases) { stage in
                                        Text(stage.displayName).tag(stage)
                                    }
                                }
                                .labelsHidden()
                            }
                        }
                        .padding(DesignSystem.Spacing.md)
                        .appCard(elevated: true)

                        // Reason Card
                        VStack(alignment: .leading, spacing: 14) {
                            Text("Reason")
                                .typography(.section)
                                .foregroundStyle(DesignSystem.Colors.ink3)

                            VStack(alignment: .leading, spacing: 12) {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("Likely reason")
                                        .typography(.caption).fontWeight(.medium)
                                        .foregroundColor(DesignSystem.Colors.ink2)
                                    Picker("", selection: $bindableViewModel.reasonCategory) {
                                        ForEach(RejectionReasonCategory.allCases) { reason in
                                            Text(reason.displayName).tag(reason)
                                        }
                                    }
                                    .labelsHidden()
                                }

                                VStack(alignment: .leading, spacing: 6) {
                                    Text("Feedback source")
                                        .typography(.caption).fontWeight(.medium)
                                        .foregroundColor(DesignSystem.Colors.ink2)
                                    Picker("", selection: $bindableViewModel.feedbackSource) {
                                        ForEach(RejectionFeedbackSource.allCases) { source in
                                            Text(source.displayName).tag(source)
                                        }
                                    }
                                    .labelsHidden()
                                }
                            }
                        }
                        .padding(DesignSystem.Spacing.md)
                        .appCard(elevated: true)

                        // Notes Card
                        VStack(alignment: .leading, spacing: 14) {
                            Text("Notes")
                                .typography(.section)
                                .foregroundStyle(DesignSystem.Colors.ink3)

                            VStack(alignment: .leading, spacing: 12) {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("Feedback received")
                                        .typography(.caption).fontWeight(.medium)
                                        .foregroundColor(DesignSystem.Colors.ink2)
                                    TextField("What did they say?", text: $bindableViewModel.feedbackText, axis: .vertical)
                                        .lineLimit(2 ... 5)
                                        .textFieldStyle(.plain)
                                        .appInput()
                                }

                                VStack(alignment: .leading, spacing: 6) {
                                    Text("Your reflection")
                                        .typography(.caption).fontWeight(.medium)
                                        .foregroundColor(DesignSystem.Colors.ink2)
                                    TextField("What did you learn?", text: $bindableViewModel.candidateReflection, axis: .vertical)
                                        .lineLimit(2 ... 5)
                                        .textFieldStyle(.plain)
                                        .appInput()
                                }

                                Toggle("Do not suggest re-applying here", isOn: $bindableViewModel.doNotReapply)
                                    .inkSwitchOnPhone()
                                    .typography(.body)
                            }
                        }
                        .padding(DesignSystem.Spacing.md)
                        .appCard(elevated: true)
                    }
                    .padding(24)
                }

                Divider().overlay(DesignSystem.Colors.line)

                // Footer
                HStack {
                    Button("Skip") { dismiss() }
                        .buttonStyle(.quiet)
                        .interactiveHandCursor()

                    Spacer()

                    Button(viewModel.isSaving ? "Saving…" : "Save") {
                        Task {
                            do {
                                try await viewModel.save()
                                onSaved?()
                                dismiss()
                            } catch {
                                viewModel.errorMessage = error.localizedDescription
                            }
                        }
                    }
                    .buttonStyle(.ink)
                    .disabled(viewModel.isSaving)
                    .interactiveHandCursor()
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 14)
            }
            .frame(minWidth: 560, idealWidth: 640, minHeight: 540, idealHeight: 640)
            .background(DesignSystem.Colors.ground)
            #else
            Form {
                Section("Stage") {
                    Picker("Rejected at", selection: $bindableViewModel.stageCategory) {
                        ForEach(RejectionStageCategory.allCases) { stage in
                            Text(stage.displayName).tag(stage)
                        }
                    }
                }
                Section("Reason") {
                    Picker("Likely reason", selection: $bindableViewModel.reasonCategory) {
                        ForEach(RejectionReasonCategory.allCases) { reason in
                            Text(reason.displayName).tag(reason)
                        }
                    }
                    Picker("Feedback source", selection: $bindableViewModel.feedbackSource) {
                        ForEach(RejectionFeedbackSource.allCases) { source in
                            Text(source.displayName).tag(source)
                        }
                    }
                }
                Section("Notes") {
                    TextField("Feedback received", text: $bindableViewModel.feedbackText, axis: .vertical)
                        .lineLimit(2 ... 5)
                    TextField("Your reflection", text: $bindableViewModel.candidateReflection, axis: .vertical)
                        .lineLimit(2 ... 5)
                    Toggle("Do not suggest re-applying here", isOn: $bindableViewModel.doNotReapply)
                        .inkSwitchOnPhone()
                }
            }
            .navigationTitle("Rejection log")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Skip") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(viewModel.isSaving ? "Saving…" : "Save") {
                        Task {
                            do {
                                try await viewModel.save()
                                onSaved?()
                                dismiss()
                            } catch {
                                viewModel.errorMessage = error.localizedDescription
                            }
                        }
                    }
                    .disabled(viewModel.isSaving)
                }
            }
            #endif
        }
        .alert("Unable to Save Rejection Log", isPresented: Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "An unknown error occurred.")
        }
    }
}

private struct ReferralTrackerSection: View {
    let suggestions: [NetworkReferralSuggestion]
    let attempts: [ReferralAttempt]
    let onPromote: (NetworkReferralSuggestion) -> Void
    let onLink: (NetworkReferralSuggestion) -> Void
    let onAsk: (NetworkReferralSuggestion) -> Void
    let onDismiss: (NetworkReferralSuggestion) -> Void
    let onStatusChange: (ReferralAttempt, ReferralAttemptStatus) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ApplicationSectionHeader(title: "Referrals")

            ForEach(suggestions) { suggestion in
                ReferralSuggestionCard(
                    suggestion: suggestion,
                    onPromote: { onPromote(suggestion) },
                    onLink: { onLink(suggestion) },
                    onAsk: { onAsk(suggestion) },
                    onDismiss: { onDismiss(suggestion) }
                )
            }

            if !attempts.isEmpty {
                ApplicationSubheading("Referral tracking")
                    .padding(.top, suggestions.isEmpty ? 0 : 10)
                    .padding(.horizontal, 4)
                ForEach(attempts) { attempt in
                    ReferralAttemptRow(
                        attempt: attempt,
                        onStatusChange: { status in
                            onStatusChange(attempt, status)
                        }
                    )
                }
            }
        }
    }
}

/// Initials on a round inset tile, as the contact rows show them.
private struct InitialsAvatar: View {
    let name: String

    var body: some View {
        let letters = name.split(whereSeparator: \.isWhitespace).prefix(2).compactMap { $0.first.map(String.init) }.joined()
        Text(letters.isEmpty ? "?" : letters.uppercased())
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(DesignSystem.Colors.ink)
            .frame(width: 44, height: 44)
            .background(DesignSystem.Colors.inset, in: Circle())
            .accessibilityHidden(true)
    }
}

private struct ReferralSuggestionCard: View {
    let suggestion: NetworkReferralSuggestion
    let onPromote: () -> Void
    let onLink: () -> Void
    let onAsk: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                InitialsAvatar(name: suggestion.displayName)
                VStack(alignment: .leading, spacing: 1) {
                    Text(suggestion.isPromoted ? "In your saved contacts" : "Suggested from your contacts")
                        .typography(.caption)
                        .foregroundStyle(DesignSystem.Colors.ink3)
                    Text(suggestion.displayName)
                        .typography(.body)
                        .fontWeight(.semibold)
                        .foregroundStyle(DesignSystem.Colors.ink)
                        .lineLimit(1)
                    Text(detailLine)
                        .typography(.footnote)
                        .foregroundStyle(DesignSystem.Colors.ink2)
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Menu {
                    Button(suggestion.isPromoted ? "Refresh contact" : "Save as contact", action: onPromote)
                } label: {
                    Icon(.more, size: 18).foregroundStyle(DesignSystem.Colors.ink2).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .menuIndicatorHiddenOnMac()
                .accessibilityLabel("More for \(suggestion.displayName)")
            }

            if let email = suggestion.email, !email.isEmpty {
                Text(email)
                    .typography(.footnote)
                    .foregroundStyle(DesignSystem.Colors.ink2)
                    .lineLimit(1)
            } else {
                ApplicationStateLine(text: "No email on file", tone: .warning)
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { actionButtons }
                VStack(alignment: .leading, spacing: 8) { actionButtons }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard(cornerRadius: DesignSystem.Radius.card, shadow: true)
    }

    private var detailLine: String {
        [suggestion.title, suggestion.reason]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    @ViewBuilder
    private var actionButtons: some View {
        Button("Ask for a referral", action: onAsk)
            .buttonStyle(.ink)
            .controlSize(.small)
            .interactiveHandCursor()
        Button("Link", action: onLink)
            .buttonStyle(.quiet)
            .controlSize(.small)
            .accessibilityLabel("Link \(suggestion.displayName) to this application")
            .interactiveHandCursor()
        Button("Dismiss", action: onDismiss)
            .buttonStyle(.quiet)
            .controlSize(.small)
            .accessibilityLabel("Dismiss this suggestion")
            .interactiveHandCursor()
    }
}

private extension View {
    @ViewBuilder
    func menuIndicatorHiddenOnMac() -> some View {
        #if os(macOS)
        self.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        #else
        self
        #endif
    }
}

private struct ReferralAttemptRow: View {
    let attempt: ReferralAttempt
    let onStatusChange: (ReferralAttemptStatus) -> Void

    private var dateLine: String? {
        var parts: [String] = []
        if let askedAt = attempt.askedAt {
            parts.append("Asked " + askedAt.formatted(.dateTime.day().month(.abbreviated)))
        }
        if let followUp = attempt.followUpNeededAt {
            parts.append("follow up by " + followUp.formatted(.dateTime.day().month(.abbreviated)))
        }
        if parts.isEmpty, attempt.status == .asked { parts.append("Asked") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(attempt.displayName)
                    .typography(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(DesignSystem.Colors.ink)
                if let dateLine {
                    Text(dateLine)
                        .typography(.footnote)
                        .monospacedDigit()
                        .foregroundStyle(DesignSystem.Colors.ink2)
                }
            }
            SegmentedControl(
                selection: Binding(get: { attempt.status }, set: onStatusChange),
                options: [(.pending, "Pending"), (.received, "Received"), (.declined, "Declined")]
            )
        }
        .padding(.top, 14)
        .padding([.horizontal, .bottom], 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard(cornerRadius: DesignSystem.Radius.card, shadow: true)
    }
}

#Preview {
    NavigationStack {
        JobDetailView(
            application: JobApplication(
                companyName: "Apple",
                role: "Senior iOS Developer",
                location: "Cupertino, CA",
                jobURL: "https://jobs.apple.com/12345",
                jobDescription: "We are looking for an experienced iOS developer to join our team...",
                status: .interviewing,
                priority: .high,
                source: .companyWebsite,
                platform: .linkedin,
                interviewStage: .technicalRound1,
                currency: .usd,
                salaryMin: 180000,
                salaryMax: 250000,
                appliedDate: Date().addingTimeInterval(-86400 * 14),
                nextFollowUpDate: Date().addingTimeInterval(86400 * 2)
            )
        )
    }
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
            AIModelRate.self
        ],
        inMemory: true
    )
}
