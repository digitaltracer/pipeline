import SwiftUI
import SwiftData
import PipelineKit

private typealias DS = DesignSystem

/// The launch screen: what needs doing now, interviews this week, and everything due later.
struct TodayView: View {
    @Environment(\.modelContext) private var modelContext

    let applications: [JobApplication]
    @Binding var selectedApplication: JobApplication?
    @Binding var searchText: String
    @Bindable var settingsViewModel: SettingsViewModel
    let currentResumeRevisionID: UUID?
    var highlightApplyQueue = false
    var onOpenThisWeek: () -> Void = {}
    var onAddApplication: () -> Void = {}
    var onOpenDiscover: () -> Void = {}

    @State private var editingTask: ApplicationTask?
    @State private var deletingTask: (task: ApplicationTask, application: JobApplication)?
    @State private var draftingFollowUpStep: FollowUpStep?
    @State private var draftingApplication: JobApplication?
    @State private var reviewingResumeApplication: JobApplication?
    @State private var prepApplication: JobApplication?
    @State private var actionErrorMessage: String?
    @State private var isPreparingQueue = false
    @State private var showingExpired = false
    @State private var showingSearch = false

    private let detailViewModel = ApplicationDetailViewModel()

    private var agenda: TodayAgenda { agenda(matching: searchText) }

    private func agenda(matching search: String) -> TodayAgenda {
        TodayAgenda(
            applications: applications,
            searchText: search,
            dailyTarget: settingsViewModel.applyQueueDailyTarget,
            currentResumeRevisionID: currentResumeRevisionID,
            matchPreferences: settingsViewModel.jobMatchPreferences
        )
    }

    var body: some View {
        content(agenda)
            .sheet(item: $editingTask) { task in
                if let application = task.application {
                    ApplicationTaskEditorView(application: application, taskToEdit: task)
                }
            }
            .sheet(item: $draftingApplication) { application in
                FollowUpDrafterView(
                    viewModel: FollowUpDrafterViewModel(
                        application: application,
                        settingsViewModel: settingsViewModel,
                        modelContext: modelContext,
                        followUpStep: draftingFollowUpStep
                    )
                )
            }
            .sheet(item: $reviewingResumeApplication) { application in
                ResumeTailoringView(application: application)
            }
            .sheet(item: $prepApplication) { application in
                InterviewPrepView(
                    viewModel: InterviewPrepViewModel(
                        application: application,
                        settingsViewModel: settingsViewModel,
                        modelContext: modelContext
                    )
                )
            }
            .confirmationDialog(
                "Delete Task",
                isPresented: Binding(get: { deletingTask != nil }, set: { if !$0 { deletingTask = nil } }),
                titleVisibility: .visible
            ) {
                Button("Delete", role: .destructive) {
                    if let deletingTask {
                        run { try detailViewModel.deleteTask(deletingTask.task, from: deletingTask.application, context: modelContext) }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Are you sure you want to delete this task?")
            }
            .alert("Action Failed", isPresented: Binding(
                get: { actionErrorMessage != nil },
                set: { if !$0 { actionErrorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(actionErrorMessage ?? "An unknown error occurred.")
            }
    }

    private var suggestions: [QuietDaySuggestion] {
        QuietDaySuggestionService().suggestions(
            from: applications,
            snoozedUntil: settingsViewModel.snoozedTodaySuggestions,
            currentResumeRevisionID: currentResumeRevisionID,
            matchPreferences: settingsViewModel.jobMatchPreferences
        )
    }

    private func perform(_ suggestion: QuietDaySuggestion, _ action: TodaySuggestionAction) {
        let application = suggestion.application
        switch action {
        case .open:
            selectedApplication = application
        case .addToToday:
            run { try detailViewModel.setApplyQueueMembership(true, for: application, context: modelContext) }
        case .draftFollowUp:
            draftingFollowUpStep = nil
            draftingApplication = application
        case .notNow:
            settingsViewModel.snoozeTodaySuggestion(for: application)
        }
    }

    @ViewBuilder
    private func content(_ agenda: TodayAgenda) -> some View {
        if agenda.query.isEmpty ? agenda.isQuiet : self.agenda(matching: "").isQuiet {
            TodayQuietLayout(
                agenda: agenda,
                hasApplications: !applications.isEmpty,
                suggestions: suggestions,
                searchText: $searchText,
                showingSearch: $showingSearch,
                showingExpired: $showingExpired,
                onSuggestion: perform,
                onAction: perform,
                onOpenPrep: { prepApplication = $0 },
                onOpenApplication: { selectedApplication = $0 },
                onOpenThisWeek: onOpenThisWeek,
                onAddApplication: onAddApplication,
                onOpenDiscover: onOpenDiscover
            )
        } else {
            busyContent(agenda)
        }
    }

    @ViewBuilder
    private func busyContent(_ agenda: TodayAgenda) -> some View {
        #if os(macOS)
        TodayMacLayout(
            agenda: agenda,
            searchText: $searchText,
            highlightApplyQueue: highlightApplyQueue,
            isPreparingQueue: isPreparingQueue,
            showingExpired: $showingExpired,
            onPrepareAll: { prepareAll(agenda) },
            onAction: perform,
            onOpenPrep: { prepApplication = $0 },
            onOpenApplication: { selectedApplication = $0 },
            onOpenThisWeek: onOpenThisWeek
        )
        #else
        TodayPhoneLayout(
            agenda: agenda,
            searchText: $searchText,
            showingSearch: $showingSearch,
            highlightApplyQueue: highlightApplyQueue,
            isPreparingQueue: isPreparingQueue,
            showingExpired: $showingExpired,
            onPrepareAll: { prepareAll(agenda) },
            onAction: perform,
            onOpenPrep: { prepApplication = $0 },
            onOpenApplication: { selectedApplication = $0 }
        )
        #endif
    }

    private func perform(_ entry: TodayEntry, _ action: TodayAction) {
        let application = entry.application
        switch (action, entry) {
        case (.open, _):
            selectedApplication = application
        case (.prepare, _):
            Task { await prepare([application]) }
        case (.reviewResume, _):
            reviewingResumeApplication = application
        case (.markApplied, _):
            run { _ = try detailViewModel.markAppliedFromQueue(for: application, context: modelContext) }
        case (.removeFromQueue, _):
            run { try detailViewModel.setApplyQueueMembership(false, for: application, context: modelContext) }
        case (.completeTask, .due(let item)):
            if let task = item.task {
                run { try detailViewModel.setTaskCompletion(true, for: task, in: application, context: modelContext) }
            }
        case (.editTask, .due(let item)):
            editingTask = item.task
        case (.deleteTask, .due(let item)):
            if let task = item.task { deletingTask = (task, application) }
        case (.draftFollowUp, .due(let item)):
            draftingFollowUpStep = item.followUpStep
            draftingApplication = application
        case (.snooze(let days), .due(let item)):
            if let step = item.followUpStep {
                run { try detailViewModel.snoozeFollowUpStep(step, by: days, for: application, context: modelContext) }
            }
        case (.markFollowUpDone, .due(let item)):
            if let step = item.followUpStep {
                run { try detailViewModel.markFollowUpStepDone(step, for: application, context: modelContext) }
            }
        case (.clearFollowUp, _):
            run { try detailViewModel.clearFollowUp(for: application, context: modelContext) }
        case (.archiveApplication, _):
            run { try detailViewModel.archive(application, context: modelContext) }
        case (.dismissFollowUp, .due(let item)):
            if let step = item.followUpStep {
                run { try detailViewModel.dismissFollowUpStep(step, for: application, context: modelContext) }
            }
        default:
            break
        }
    }

    private func run(_ work: () throws -> Void) {
        do {
            try work()
        } catch {
            actionErrorMessage = error.localizedDescription
        }
    }

    private func prepareAll(_ agenda: TodayAgenda) {
        Task { await prepare(agenda.todayQueue.map(\.application)) }
    }

    private func prepare(_ applications: [JobApplication]) async {
        guard !applications.isEmpty else { return }
        isPreparingQueue = true
        let results = await ApplyQueuePreparationCoordinator.shared.prepare(
            applications: applications,
            modelContext: modelContext,
            settingsViewModel: settingsViewModel
        )
        isPreparingQueue = false
        if let message = results.flatMap(\.messages).first {
            actionErrorMessage = message
        }
    }
}

// MARK: - Sections

private struct TodayDoNow: View {
    let agenda: TodayAgenda
    let highlighted: Bool
    let onAction: (TodayEntry, TodayAction) -> Void

    var body: some View {
        TodayCard(highlighted: highlighted) {
            if agenda.doNow.isEmpty {
                Text("Nothing is due today. Add saved roles to the apply queue to pace your applications.")
                    .typography(.footnote)
                    .foregroundStyle(DS.Colors.ink2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(DS.Spacing.md)
            } else {
                TodayRowList(entries: agenda.doNow, onAction: onAction)
            }
        }
    }
}

/// Overdue, soon and later items, then the expired queue behind a link.
private struct TodayLater: View {
    let agenda: TodayAgenda
    @Binding var showingExpired: Bool
    let onAction: (TodayEntry, TodayAction) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DS.dense(18, mac: 0)) {
            group("Overdue", agenda.overdue, warning: true)
            group("Soon", agenda.soon, warning: false)
            group("After next week", agenda.later, warning: false)
            if !agenda.expired.isEmpty {
                TodayExpired(entries: agenda.expired, isShown: $showingExpired, onAction: onAction)
            }
        }
    }

    @ViewBuilder
    private func group(_ title: String, _ entries: [TodayEntry], warning: Bool) -> some View {
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: DS.dense(10, mac: 0)) {
                Text(title)
                    .typography(.section)
                    .foregroundStyle(DS.Colors.ink3)
                    .padding(.horizontal, DS.dense(4, mac: 16))
                    .padding(.top, DS.dense(0, mac: 18))
                    .padding(.bottom, DS.dense(0, mac: 8))
                #if os(macOS)
                Hairline()
                TodayRowList(entries: entries, trailing: Self.trailing, trailingIsWarning: warning, onAction: onAction)
                #else
                TodayCard { TodayRowList(entries: entries, onAction: onAction) }
                #endif
            }
        }
    }

    static func trailing(_ entry: TodayEntry) -> String? {
        switch entry {
        case .queued(_, let expired):
            return expired ? nil : "In the queue"
        case .due(let item):
            if item.section == .overdue {
                return "Due " + item.dueDate.formatted(.relative(presentation: .named))
            }
            return item.dueDate.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        }
    }
}

/// Roles whose deadline passed while queued, behind a link.
struct TodayExpired: View {
    let entries: [TodayEntry]
    @Binding var isShown: Bool
    let onAction: (TodayEntry, TodayAction) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            Button {
                isShown.toggle()
            } label: {
                HStack(spacing: 4) {
                    Text("\(entries.count) queued \(entries.count == 1 ? "role" : "roles") expired")
                    Icon(.forward, size: 12).rotationEffect(.degrees(isShown ? 90 : 0))
                }
                .typography(.footnote)
                .foregroundStyle(DS.Colors.ink2)
                .frame(minHeight: 44)
                .padding(.horizontal, DS.dense(4, mac: 16))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isShown ? "Shown" : "Hidden")
            if isShown {
                TodayCard { TodayRowList(entries: entries, onAction: onAction) }
            }
        }
    }
}

// MARK: - Headers

struct TodayPhoneHeader: View {
    @Binding var searchText: String
    @Binding var showingSearch: Bool
    var canSearch = true

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.lg) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Date().formatted(.dateTime.weekday(.wide).day().month(.wide)))
                        .typography(.caption)
                        .foregroundStyle(DS.Colors.ink3)
                    Text("Today")
                        .typography(.largeTitle)
                        .foregroundStyle(DS.Colors.ink)
                        .accessibilityAddTraits(.isHeader)
                }
                Spacer()
                #if os(iOS)
                PasteImportButton()
                #endif
                if canSearch {
                    IconButton(icon: showingSearch ? .close : .search, label: showingSearch ? "Close search" : "Search") {
                        showingSearch.toggle()
                        if !showingSearch { searchText = "" }
                    }
                }
            }
            if canSearch && showingSearch {
                InsetField(icon: .search, prompt: "Search the queue, tasks, companies or roles", text: $searchText)
            }
        }
    }
}

struct TodayMacHeader: View {
    @Binding var searchText: String
    var canSearch = true

    var body: some View {
        HStack(spacing: DS.Spacing.ms) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Today").typography(.title).foregroundStyle(DS.Colors.ink)
                Text(Date().formatted(.dateTime.weekday(.wide).day().month(.wide)))
                    .typography(.footnote)
                    .foregroundStyle(DS.Colors.ink2)
            }
            Spacer(minLength: DS.Spacing.md)
            if canSearch {
                InsetField(icon: .search, prompt: "Search the queue, tasks, companies or roles", text: $searchText)
                    .frame(maxWidth: 340)
            }
        }
        .frame(minHeight: 32)
    }
}

// MARK: - iPhone

private struct TodayPhoneLayout: View {
    let agenda: TodayAgenda
    @Binding var searchText: String
    @Binding var showingSearch: Bool
    let highlightApplyQueue: Bool
    let isPreparingQueue: Bool
    @Binding var showingExpired: Bool
    let onPrepareAll: () -> Void
    let onAction: (TodayEntry, TodayAction) -> Void
    let onOpenPrep: (JobApplication) -> Void
    let onOpenApplication: (JobApplication) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Spacing.lg) {
                TodayPhoneHeader(searchText: $searchText, showingSearch: $showingSearch)
                TodaySummary(agenda: agenda)
                VStack(alignment: .leading, spacing: 10) {
                    doNowHeader
                    TodayDoNow(agenda: agenda, highlighted: highlightApplyQueue, onAction: onAction)
                }
                VStack(alignment: .leading, spacing: 10) {
                    sectionTitle("This week")
                    TodayWeekCard(interviews: agenda.interviews, onOpenPrep: onOpenPrep, onOpenApplication: onOpenApplication)
                }
                TodayLater(agenda: agenda, showingExpired: $showingExpired, onAction: onAction)
            }
            .padding(.horizontal, DS.Spacing.margin)
            .padding(.top, DS.Spacing.sm)
            .padding(.bottom, DS.Spacing.lg)
        }
        .background(DS.Colors.ground.ignoresSafeArea())
    }

    private var doNowHeader: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                sectionTitle("Do now")
                Spacer()
                if !agenda.todayQueue.isEmpty {
                    Button(isPreparingQueue ? "Preparing…" : "Prepare all", action: onPrepareAll)
                        .buttonStyle(.quiet)
                        .controlSize(.small)
                        .disabled(isPreparingQueue)
                }
            }
            if let summary = agenda.queueSummary {
                Text(summary)
                    .typography(.footnote)
                    .foregroundStyle(DS.Colors.ink2)
                    .padding(.horizontal, 4)
            }
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .typography(.section)
            .foregroundStyle(DS.Colors.ink3)
            .padding(.horizontal, 4)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Mac

private struct TodayMacLayout: View {
    let agenda: TodayAgenda
    @Binding var searchText: String
    let highlightApplyQueue: Bool
    let isPreparingQueue: Bool
    @Binding var showingExpired: Bool
    let onPrepareAll: () -> Void
    let onAction: (TodayEntry, TodayAction) -> Void
    let onOpenPrep: (JobApplication) -> Void
    let onOpenApplication: (JobApplication) -> Void
    let onOpenThisWeek: () -> Void

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Spacing.md) {
                    TodayMacHeader(searchText: $searchText)
                    TodaySummary(agenda: agenda).padding(.top, 10).padding(.bottom, 8)
                    if proxy.size.width > 900 {
                        HStack(alignment: .top, spacing: 28) {
                            primaryColumn
                            secondaryColumn.frame(width: min(440, max(320, proxy.size.width * 0.34)))
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 28) {
                            primaryColumn
                            secondaryColumn
                        }
                    }
                }
                .padding(.horizontal, 28)
                .padding(.top, 26)
                .padding(.bottom, 28)
            }
        }
        .background(DS.Colors.surface)
    }

    private var primaryColumn: some View {
        VStack(alignment: .leading, spacing: 28) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Text("Do now").typography(.headline).foregroundStyle(DS.Colors.ink)
                    if let summary = agenda.queueSummary {
                        Text(summary).typography(.footnote).foregroundStyle(DS.Colors.ink2).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if !agenda.todayQueue.isEmpty {
                        Button(isPreparingQueue ? "Preparing…" : "Prepare all", action: onPrepareAll)
                            .buttonStyle(.quiet)
                            .disabled(isPreparingQueue)
                    }
                }
                .frame(minHeight: 32)
                TodayDoNow(agenda: agenda, highlighted: highlightApplyQueue, onAction: onAction)
            }
            if !(agenda.overdue.isEmpty && agenda.soon.isEmpty && agenda.later.isEmpty && agenda.expired.isEmpty) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Later").typography(.headline).foregroundStyle(DS.Colors.ink).padding(.bottom, 4)
                    TodayLater(agenda: agenda, showingExpired: $showingExpired, onAction: onAction)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var secondaryColumn: some View {
        VStack(alignment: .leading, spacing: 28) {
            VStack(alignment: .leading, spacing: 10) {
                Text("This week").typography(.headline).foregroundStyle(DS.Colors.ink).frame(minHeight: 32)
                TodayWeekCard(interviews: agenda.interviews, onOpenPrep: onOpenPrep, onOpenApplication: onOpenApplication)
            }
            TodayWeeksRead(onOpen: onOpenThisWeek)
        }
    }
}

/// The latest weekly digest's first insight.
private struct TodayWeeksRead: View {
    @Query(sort: \WeeklyDigestSnapshot.weekStart, order: .reverse) private var digests: [WeeklyDigestSnapshot]
    let onOpen: () -> Void

    var body: some View {
        if let insight = digests.first?.sortedInsights.first {
            VStack(alignment: .leading, spacing: 10) {
                Text("Last week's read").typography(.caption).foregroundStyle(DS.Colors.ink3)
                Text(insight.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(DS.Colors.ink).fixedSize(horizontal: false, vertical: true)
                if !insight.body.isEmpty {
                    Text(insight.body).font(.system(size: 12.5)).foregroundStyle(DS.Colors.ink2).fixedSize(horizontal: false, vertical: true)
                }
                Button("Open this week", action: onOpen)
                    .buttonStyle(.quiet)
                    .padding(.top, 6)
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .appCard(cornerRadius: DS.Radius.card, shadow: false)
        }
    }
}
