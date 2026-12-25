import SwiftUI
import SwiftData
import PipelineKit

private typealias DS = DesignSystem

struct DiscoverView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.openURL) private var openURL
    @Query(filter: #Predicate<CompanyProfile> { $0.isWatched == true }) private var watchedCompanies: [CompanyProfile]
    @Query(filter: #Predicate<JobApplication> { $0.discoverySourceKey != nil }) private var discoveredApplications: [JobApplication]
    @Query(filter: #Predicate<JobApplication> { $0.jobURL != nil }) private var linkedApplications: [JobApplication]
    @Bindable var settingsViewModel: SettingsViewModel
    let onOpenApplication: (JobApplication) -> Void
    let onOpenSettings: () -> Void

    @State private var jobs: [DiscoveredJob] = []
    @State private var selectedKey: String?
    @State private var showingWatchlist = false
    @State private var savedApplication: JobApplication?
    @State private var pendingDuplicate: PendingDuplicate?
    @State private var saveErrorMessage: String?

    private struct PendingDuplicate {
        let job: DiscoveredJob
        let match: JobApplication
        let reason: String
    }

    private var coordinator: DiscoveryCoordinator { .shared }

    private var reloadToken: String {
        let savedKeys = discoveredApplications.compactMap(\.discoverySourceKey).sorted().joined(separator: ",")
        let watchedKeys = watchedCompanies.compactMap { $0.jobBoardReference?.key }.sorted().joined(separator: ",")
        // Any saved job URL can hide a posting by canonical URL, e.g. an alert job saved through the extension.
        let jobURLs = Set(linkedApplications.compactMap(\.jobURL)).hashValue
        return "\(coordinator.inboxRevision)|\(savedKeys)|\(watchedKeys)|\(jobURLs)"
    }

    /// Pruning can delete postings before the next reload runs, so never render a detached model.
    private var liveJobs: [DiscoveredJob] {
        jobs.filter { $0.modelContext != nil && !$0.isDeleted }
    }

    private var hasSources: Bool {
        !watchedCompanies.isEmpty || settingsViewModel.hasEnabledDiscoverySearchSources
    }

    private var companyNamesByID: [UUID: String] {
        Dictionary(watchedCompanies.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    }

    private func companyName(_ job: DiscoveredJob) -> String {
        job.watchedCompanyID.flatMap { companyNamesByID[$0] } ?? job.companyName ?? "Unknown Company"
    }

    var body: some View {
        layout
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .task(id: reloadToken) {
                jobs = coordinator.reloadInbox(sharedContext: modelContext)
            }
            .sheet(isPresented: $showingWatchlist) {
                DiscoveryWatchlistView(settingsViewModel: settingsViewModel)
            }
            .alert(
                "Saved to Applications",
                isPresented: Binding(get: { savedApplication != nil }, set: { if !$0 { savedApplication = nil } }),
                presenting: savedApplication
            ) { application in
                Button("Open Application") {
                    onOpenApplication(application)
                }
                Button("OK", role: .cancel) {}
            } message: { application in
                Text("\(application.role) at \(application.companyName) is now a Saved application.")
            }
            .alert(
                "Possible Duplicate",
                isPresented: Binding(get: { pendingDuplicate != nil }, set: { if !$0 { pendingDuplicate = nil } }),
                presenting: pendingDuplicate
            ) { pending in
                Button("Open existing") {
                    onOpenApplication(pending.match)
                }
                Button("Save anyway") {
                    save(pending.job, allowPossibleDuplicate: true)
                }
                Button("Cancel", role: .cancel) {}
            } message: { pending in
                Text("\(pending.reason): \(pending.match.role) at \(pending.match.companyName) is already in your tracker.")
            }
            .alert(
                "Couldn't Save Posting",
                isPresented: Binding(get: { saveErrorMessage != nil }, set: { if !$0 { saveErrorMessage = nil } })
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(saveErrorMessage ?? "")
            }
    }

    @ViewBuilder
    private var layout: some View {
        #if os(macOS)
        macLayout
        #else
        phoneLayout
        #endif
    }

    // MARK: - iPhone

    #if os(iOS)
    private var phoneLayout: some View {
        let shown = liveJobs
        return ScrollView {
            VStack(alignment: .leading, spacing: DS.Spacing.md) {
                phoneHeader(shown.count)
                warnings
                if !hasSources && shown.isEmpty {
                    noSourcesState
                } else if shown.isEmpty {
                    noPostingsState
                } else {
                    ForEach(shown, id: \.sourceKey) { job in
                        DiscoverPostingCard(
                            job: job,
                            companyName: companyName(job),
                            onSave: { save(job) },
                            onDismiss: { coordinator.dismiss(job) }
                        )
                    }
                }
                if hasSources || !shown.isEmpty { phoneNotes(shown) }
            }
            .padding(.horizontal, DS.Spacing.margin)
            .padding(.top, DS.Spacing.sm)
            .padding(.bottom, DS.Spacing.lg)
        }
        .background(DS.Colors.ground.ignoresSafeArea())
    }

    private func phoneHeader(_ count: Int) -> some View {
        HStack(alignment: .bottom, spacing: DS.Spacing.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text(count > 0 ? countLine(count) : checkedCaption)
                    .typography(.caption)
                    .foregroundStyle(DS.Colors.ink3)
                    .lineLimit(1)
                Text("Discover")
                    .typography(.largeTitle)
                    .foregroundStyle(DS.Colors.ink)
                    .lineLimit(1)
                    .fixedSize()
                    .accessibilityAddTraits(.isHeader)
            }
            .layoutPriority(1)
            Spacer(minLength: DS.Spacing.sm)
            IconButton(icon: .list, label: "Watchlist") { showingWatchlist = true }
                .accessibilityIdentifier("Watchlist")
            refreshButton
        }
    }

    @ViewBuilder
    private var refreshButton: some View {
        if coordinator.isRunning {
            ProgressView()
                .frame(width: 44, height: 44)
                .accessibilityLabel("Checking for new postings")
        } else {
            IconButton(icon: .refresh, label: "Check for new postings") { refresh() }
                .disabled(!hasSources)
                .opacity(hasSources ? 1 : 0.4)
        }
    }

    /// After the last job: when boards were checked, where scores come from, and the credit Adzuna's terms ask for.
    private func phoneNotes(_ shown: [DiscoveredJob]) -> some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            Text((shown.isEmpty ? "" : checkedCaption + ". ") + (settingsViewModel.discoverySearchProfile.isEmpty
                 ? "Scores come from your search profile. Without target titles or skills, every posting shows and ranking is by recency only."
                 : "Ranked against your search profile."))
                .typography(.footnote)
                .foregroundStyle(DS.Colors.ink2)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                profileLink
                Spacer(minLength: DS.Spacing.sm)
                if shown.contains(where: { $0.boardKey == AdzunaSearchSource.pseudoBoardKey }) { AdzunaBadge() }
            }
        }
        .padding(.top, DS.Spacing.md)
        .overlay(alignment: .top) { Hairline() }
        .padding(.top, DS.Spacing.sm)
    }
    #endif

    // MARK: - Mac

    #if os(macOS)
    private var macLayout: some View {
        let shown = liveJobs
        let selected = shown.first { $0.sourceKey == selectedKey } ?? shown.first
        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: DS.Spacing.md) {
                macHeader(count: shown.count)
                HStack(spacing: DS.Spacing.ms) {
                    Text(macCheckedLine(hasPostings: !shown.isEmpty))
                        .typography(.footnote)
                        .foregroundStyle(DS.Colors.ink2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if shown.contains(where: { $0.boardKey == AdzunaSearchSource.pseudoBoardKey }) {
                        AdzunaBadge()
                    }
                }
                warnings
                if !hasSources && shown.isEmpty {
                    noSourcesState
                    Spacer(minLength: 0)
                } else if shown.isEmpty {
                    noPostingsState
                    Spacer(minLength: 0)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(shown, id: \.sourceKey) { job in
                                DiscoverPostingRow(
                                    job: job,
                                    companyName: companyName(job),
                                    isSelected: job.sourceKey == selected?.sourceKey,
                                    onSelect: { selectedKey = job.sourceKey }
                                )
                                .contextMenu {
                                    Button("Save") { save(job) }
                                    Button("Dismiss") { coordinator.dismiss(job) }
                                    Button("Open posting") { open(job) }
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                    .padding(.horizontal, -16)
                }
                macFooter
            }
            .padding(EdgeInsets(top: 26, leading: 28, bottom: 20, trailing: 16))
            .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            if let selected {
                Rectangle().fill(DS.Colors.line).frame(width: 1)
                DiscoverPostingPanel(
                    job: selected,
                    companyName: companyName(selected),
                    onSave: { save(selected) },
                    onDismiss: { coordinator.dismiss(selected) },
                    onOpen: { open(selected) }
                )
                .frame(minWidth: 360, idealWidth: 440, maxWidth: 500)
            }
        }
        .background(DS.Colors.surface)
    }

    private func macHeader(count: Int) -> some View {
        HStack(spacing: DS.Spacing.sm) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Discover")
                    .typography(.title)
                    .foregroundStyle(DS.Colors.ink)
                    .accessibilityAddTraits(.isHeader)
                Text("\(count) new posting\(count == 1 ? "" : "s")")
                    .typography(.footnote)
                    .foregroundStyle(DS.Colors.ink2)
            }
            .fixedSize()
            Spacer(minLength: DS.Spacing.sm)
            if coordinator.isRunning {
                ProgressView().controlSize(.small)
            }
            Button { showingWatchlist = true } label: {
                HStack(spacing: 6) {
                    Icon(.list, size: 14)
                    Text("Watchlist")
                }
            }
            .buttonStyle(.quiet)
            .fixedSize()
            .accessibilityIdentifier("Watchlist")
            Button { refresh() } label: {
                HStack(spacing: 6) {
                    Icon(.refresh, size: 14)
                    Text("Refresh")
                }
            }
            .buttonStyle(.quiet)
            .fixedSize()
            .disabled(coordinator.isRunning || !hasSources)
            .help("Check the boards for new postings")
        }
    }

    private var macFooter: some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Spacing.sm) {
            Text(settingsViewModel.discoverySearchProfile.isEmpty
                 ? "Scores come from your search profile. Without target titles or skills, ranking is by recency only."
                 : "Scores come from your search profile.")
                .typography(.footnote)
                .foregroundStyle(DS.Colors.ink2)
                .frame(maxWidth: .infinity, alignment: .leading)
            profileLink
        }
        .padding(.top, 14)
        .overlay(alignment: .top) { Hairline() }
    }

    private func macCheckedLine(hasPostings: Bool) -> String {
        let boards = watchedCompanies.count
        let across = boards > 0 ? " across \(boards) board\(boards == 1 ? "" : "s")" : ""
        let checked: String
        if let lastRunAt = coordinator.lastRunAt {
            checked = "Checked \(lastRunAt.formatted(.relative(presentation: .named)))\(across)."
        } else {
            checked = hasSources ? "Not checked yet." : "Nothing watched yet."
        }
        return hasPostings ? "\(checked) Best match first." : checked
    }
    #endif

    // MARK: - Shared

    private var profileLink: some View {
        Button("Edit search profile", action: onOpenSettings)
            .buttonStyle(.plain)
            .typography(.footnote)
            .fontWeight(.semibold)
            .foregroundStyle(DS.Colors.ink)
            .interactiveHandCursor()
    }

    private var warnings: some View {
        ForEach(statusLines, id: \.text) { line in
            ApplicationStateLine(text: line.text, tone: line.isWarning ? .warning : .neutral)
        }
    }

    private var noSourcesState: some View {
        // Alert postings can arrive with nothing watched and no feed turned on.
        DiscoverEmptyState(
            title: "No watched companies",
            message: "Add companies that hire through Greenhouse, Lever, Ashby, Workable or SmartRecruiters, and Discover will check their job boards for you. You can also turn on job feeds such as Remotive or Hacker News in Settings.",
            actionTitle: "Add companies",
            action: { showingWatchlist = true }
        )
    }

    private var noPostingsState: some View {
        DiscoverEmptyState(
            title: "No new postings",
            message: "New postings from your watched companies and job feeds that match your search profile show up here."
        )
    }

    private func countLine(_ count: Int) -> String {
        switch count {
        case 1: "1 new posting"
        default: "\(count) new postings, best match first"
        }
    }

    private var checkedCaption: String {
        let boards = watchedCompanies.count
        let boardText = boards > 0 ? " · \(boards) board\(boards == 1 ? "" : "s")" : ""
        if let lastRunAt = coordinator.lastRunAt {
            return "Checked \(lastRunAt.formatted(.relative(presentation: .named)))\(boardText)"
        }
        return hasSources ? "Not checked yet\(boardText)" : "Nothing watched yet"
    }

    /// Warnings and notices from the last check; the time of the check is in the header.
    private var statusLines: [(text: String, isWarning: Bool)] {
        var lines: [(String, Bool)] = []

        if let summary = coordinator.lastSummary {
            let failed = summary.boardErrors.count
            if failed > 0 {
                lines.append(("\(failed) board\(failed == 1 ? "" : "s") failed to load on the last check.", true))
            }
            for message in summary.searchSourceErrors.values.sorted() {
                lines.append((message, true))
            }
            for message in summary.searchSourceNotices.values.sorted() {
                lines.append((message, false))
            }
            let invalid = summary.invalidBoardKeys.count
            if invalid > 0 {
                lines.append(("\(invalid) board\(invalid == 1 ? " seems" : "s seem") to be gone. Check the watchlist.", true))
            }
            if let saveError = summary.saveErrorMessage {
                lines.append(("Couldn't store the last results: \(saveError)", true))
            }
        }

        if let containerError = coordinator.containerErrorMessage {
            lines.append(("Discover storage is unavailable: \(containerError)", true))
        }

        return lines
    }

    // MARK: - Actions

    private func refresh() {
        Task {
            await coordinator.runIfDue(
                sharedContext: modelContext,
                settingsViewModel: settingsViewModel,
                force: true
            )
        }
    }

    private func save(_ job: DiscoveredJob, allowPossibleDuplicate: Bool = false) {
        do {
            let outcome = try DiscoverySaveService.save(
                job,
                companyID: job.watchedCompanyID,
                in: modelContext,
                allowPossibleDuplicate: allowPossibleDuplicate
            )
            switch outcome {
            case .created(let application), .existing(let application):
                coordinator.markSaved(job, applicationID: application.id)
                savedApplication = application
            case .possibleDuplicate(let match, let reason):
                pendingDuplicate = PendingDuplicate(job: job, match: match, reason: reason)
            }
        } catch {
            saveErrorMessage = error.localizedDescription
        }
    }

    private func open(_ job: DiscoveredJob) {
        guard let url = URL(string: job.url) else { return }
        openURL(url)
    }
}
