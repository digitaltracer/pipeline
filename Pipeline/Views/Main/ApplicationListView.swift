import SwiftUI
import SwiftData
import PipelineKit
#if os(macOS)
import AppKit
#endif

struct ApplicationListView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let sections: [PipelineSection]
    let listViewModel: ApplicationListViewModel
    @Binding var selectedApplication: JobApplication?
    @Binding var searchText: String
    let currentResumeRevisionID: UUID?
    let matchPreferences: JobMatchPreferences
    var onboardingProgress: OnboardingProgress? = nil
    var onOnboardingAction: ((OnboardingAction) -> Void)? = nil
    var onHideOnboardingGuidance: (() -> Void)? = nil
    /// Scrolls with the list on iPhone: the Pipeline title and tabs.
    var header: AnyView? = nil
    /// Scores applications that have no match score.
    var onScore: (([JobApplication]) async -> Void)? = nil
    @State private var actionErrorMessage: String?
    @State private var rejectionPromptActivity: ApplicationActivity?
    private let detailViewModel = ApplicationDetailViewModel()

    #if os(macOS)
    @State private var columns = PipelineColumns(width: 900)
    #endif

    private var applications: [JobApplication] { sections.flatMap(\.applications) }

    private var unscored: [JobApplication] {
        applications.filter { $0.matchAssessment == nil && $0.status != .rejected && $0.status != .archived }
    }

    private var statusMenuOptions: [ApplicationStatus] {
        let defaults = ApplicationStatus.allCases.sorted { $0.sortOrder < $1.sortOrder }
        let customs = CustomValuesStore.customStatuses()
            .map { ApplicationStatus(rawValue: $0) }
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }

        var seen = Set<String>()
        return (defaults + customs).filter { status in
            let key = status.rawValue.lowercased()
            guard !seen.contains(key) else { return false }
            seen.insert(key)
            return true
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            #if os(macOS)
            if !applications.isEmpty {
                PipelineTableHeader(columns: columns, listViewModel: listViewModel)
                    .padding(.horizontal, Self.margin)
            }
            #endif
            list
        }
        .alert("Action Failed", isPresented: Binding(
            get: { actionErrorMessage != nil },
            set: { if !$0 { actionErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(actionErrorMessage ?? "An unknown error occurred.")
        }
        .sheet(item: $rejectionPromptActivity) { activity in
            RejectionLogSheet(
                viewModel: RejectionLogEditorViewModel(
                    activity: activity,
                    application: activity.application ?? JobApplication(
                        companyName: "",
                        role: "",
                        location: ""
                    ),
                    modelContext: modelContext,
                    settingsViewModel: SettingsViewModel()
                ),
                onSaved: nil
            )
        }
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let header { header }
                if applications.isEmpty {
                    emptyState
                } else {
                    rows
                }
            }
            .padding(.bottom, DesignSystem.Spacing.md)
        }
        // Rows that leave a filter close up; a cross-fade under Reduce Motion.
        .animation(DesignSystem.Motion.standard(0.4, reduceMotion: reduceMotion), value: applications.map(\.id))
    }

    private static let margin: CGFloat = DesignSystem.dense(DesignSystem.Spacing.margin, mac: 28)

    private var rows: some View {
        VStack(spacing: 0) {
            #if os(macOS)
            Color.clear
                .frame(height: 0)
                .onGeometryChange(for: PipelineColumns.self) { PipelineColumns(width: $0.size.width) } action: { columns = $0 }
            #endif
            LazyVStack(spacing: 0) {
                ForEach(lines) { line in
                    switch line.content {
                    case .heading(let section):
                        PipelineSectionHeader(title: section.title ?? "", detail: section.detail, stage: section.stage)
                    case .application(let application, let isLast):
                        row(application, isLast: isLast)
                    }
                }
            }
            if let onScore, !unscored.isEmpty {
                PipelineUnscoredRow(applications: unscored, onScore: onScore)
            }
        }
        .padding(.horizontal, Self.margin)
    }

    /// Headings and applications in one list, so a row that changes group is updated rather than left as it was.
    private struct Line: Identifiable {
        enum Content {
            case heading(PipelineSection)
            case application(JobApplication, isLast: Bool)
        }

        let id: String
        let content: Content
    }

    private var lines: [Line] {
        sections.flatMap { section in
            (section.title == nil ? [] : [Line(id: section.id, content: .heading(section))])
                + section.applications.map { application in
                    Line(id: application.id.uuidString, content: .application(application, isLast: application.id == section.applications.last?.id))
                }
        }
    }

    private func row(_ application: JobApplication, isLast: Bool) -> some View {
        rowContent(application, isLast: isLast)
            .applicationCardHandCursor()
            .zoomSource(id: application.id)
            .transition(.opacity)
            .onTapGesture {
                openDetails(for: application)
            }
            .contextMenu {
                contextMenuItems(for: application)
            }
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { openDetails(for: application) }
    }

    private func rowContent(_ application: JobApplication, isLast: Bool) -> some View {
        let score = listViewModel.freshMatchScore(
            for: application,
            currentResumeRevisionID: currentResumeRevisionID,
            preferences: matchPreferences
        )
        #if os(macOS)
        return PipelineTableRow(
            application: application, columns: columns, score: score,
            isSelected: selectedApplication?.id == application.id, isLast: isLast
        )
        #else
        return PipelineListRow(application: application, score: score, isLast: isLast)
        #endif
    }

    @ViewBuilder
    private var emptyState: some View {
        if searchText.isEmpty {
            if let onboardingProgress, onboardingProgress.shouldShowSetupGuidance, let onOnboardingAction {
                VStack(alignment: .leading, spacing: 18) {
                    OnboardingChecklistCard(
                        title: "Build your pipeline",
                        progress: onboardingProgress,
                        onAction: onOnboardingAction,
                        onMute: onHideOnboardingGuidance
                    )

                    OnboardingFeatureCalloutCard(
                        title: "Start with one real application",
                        message: "As soon as you add one job, Pipeline can power the grid, details panel, reminders, match scoring, and downstream analytics from the same record.",
                        icon: .pipeline,
                        actions: [
                            OnboardingCardAction(
                                id: "add-application",
                                title: "Add application",
                                icon: .add,
                                action: .addApplication,
                                isProminent: true
                            )
                        ],
                        onAction: onOnboardingAction
                    )
                }
                .padding(20)
            } else {
                ContentUnavailableView {
                    Label("No Applications", systemImage: "briefcase")
                } description: {
                    Text("Add your first job application to get started")
                }
                .frame(minHeight: 320)
            }
        } else {
            ContentUnavailableView.search(text: searchText)
                .frame(minHeight: 320)
        }
    }

    @ViewBuilder
    private func contextMenuItems(for application: JobApplication) -> some View {
        Button {
            openDetails(for: application)
        } label: {
            Label("View details", systemImage: "eye")
        }

        Divider()

        Menu("Change status") {
            Picker("Status", selection: Binding(get: { application.status }, set: { applyStatus($0, to: application) })) {
                ForEach(statusMenuOptions) { StageMenuLabel(status: $0).tag($0) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }

        Menu("Set priority") {
            Picker("Priority", selection: Binding(get: { application.priority }, set: { applyPriority($0, to: application) })) {
                ForEach(Priority.allCases) { Text($0.displayName).tag($0) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }

        Divider()

        if application.status == .saved {
            Button {
                do {
                    try detailViewModel.setApplyQueueMembership(
                        !application.isQueuedForApplyLater,
                        for: application,
                        context: modelContext
                    )
                } catch {
                    actionErrorMessage = error.localizedDescription
                }
            } label: {
                Label(
                    application.isQueuedForApplyLater ? "Remove from apply queue" : "Add to apply queue",
                    systemImage: application.isQueuedForApplyLater ? "bookmark.slash" : "bookmark"
                )
            }
        }

        if application.status != .archived {
            Button {
                applyStatus(.archived, to: application)
            } label: {
                Label("Archive", systemImage: "archivebox")
            }
        }

        Button(role: .destructive) {
            delete(application)
        } label: {
            Label("Delete", systemImage: "trash")
        }
    }

    private func applyStatus(_ status: ApplicationStatus, to application: JobApplication) {
        do {
            let result = try detailViewModel.updateStatus(status, for: application, context: modelContext)
            if result.needsRejectionLogPrompt, let activityID = result.statusActivityID {
                rejectionPromptActivity = application.sortedActivities.first(where: { $0.id == activityID })
            }
        } catch {
            actionErrorMessage = error.localizedDescription
        }
    }

    private func applyPriority(_ priority: Priority, to application: JobApplication) {
        let previousPriority = application.priority
        application.priority = priority
        application.updateTimestamp()

        do {
            try modelContext.save()
        } catch {
            application.priority = previousPriority
            actionErrorMessage = error.localizedDescription
        }
    }

    private func delete(_ application: JobApplication) {
        if selectedApplication?.id == application.id {
            selectedApplication = nil
        }

        modelContext.delete(application)
        do {
            try modelContext.save()
            Task { await NotificationService.shared.removeNotifications(for: application.id) }
        } catch {
            modelContext.rollback()
            actionErrorMessage = error.localizedDescription
        }
    }

    private func openDetails(for application: JobApplication) {
        selectedApplication = application
    }
}

private extension View {
#if os(macOS)
    func applicationCardHandCursor() -> some View {
        onContinuousHover { phase in
            switch phase {
            case .active:
                NSCursor.pointingHand.set()
            case .ended:
                NSCursor.arrow.set()
            }
        }
    }
#else
    func applicationCardHandCursor() -> some View { self }
#endif
}

#Preview {
    ApplicationListView(
        sections: [],
        listViewModel: ApplicationListViewModel(),
        selectedApplication: .constant(nil),
        searchText: .constant(""),
        currentResumeRevisionID: nil,
        matchPreferences: JobMatchPreferences()
    )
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
            ATSCompatibilityScanRun.self
        ],
        inMemory: true
    )
}
