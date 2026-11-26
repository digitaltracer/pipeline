import SwiftUI
import SwiftData
import PipelineKit

struct DiscoverView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openURL) private var openURL
    @Query(filter: #Predicate<CompanyProfile> { $0.isWatched == true }) private var watchedCompanies: [CompanyProfile]
    @Query(filter: #Predicate<JobApplication> { $0.discoverySourceKey != nil }) private var discoveredApplications: [JobApplication]
    @Query(filter: #Predicate<JobApplication> { $0.jobURL != nil }) private var linkedApplications: [JobApplication]
    @Bindable var settingsViewModel: SettingsViewModel
    let onOpenApplication: (JobApplication) -> Void
    let onOpenSettings: () -> Void

    @State private var jobs: [DiscoveredJob] = []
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

    var body: some View {
        VStack(spacing: 0) {
            header

            Divider()
                .overlay(DesignSystem.Colors.divider(colorScheme))

            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(DesignSystem.Colors.contentBackground(colorScheme))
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
            Button("Open Existing") {
                onOpenApplication(pending.match)
            }
            Button("Save Anyway") {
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

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text("Discover")
                    .font(.title2)
                    .fontWeight(.semibold)

                Text("\(liveJobs.count) new posting\(liveJobs.count == 1 ? "" : "s")")
                    .font(.subheadline)
                    .foregroundColor(.secondary)

                Spacer()

                if coordinator.isRunning {
                    ProgressView()
                        .controlSize(.small)
                }

                Button {
                    showingWatchlist = true
                } label: {
                    Label("Watchlist", systemImage: "list.bullet.rectangle")
                }
                .buttonStyle(.bordered)

                Button {
                    Task {
                        await coordinator.runIfDue(
                            sharedContext: modelContext,
                            settingsViewModel: settingsViewModel,
                            force: true
                        )
                    }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .disabled(coordinator.isRunning || !hasSources)
            }

            ForEach(statusLines, id: \.text) { line in
                Text(line.text)
                    .font(.caption)
                    .foregroundColor(line.isWarning ? .orange : .secondary)
            }

            if liveJobs.contains(where: { $0.boardKey == AdzunaSearchSource.pseudoBoardKey }) {
                AdzunaAttributionLabel()
            }
        }
        .padding(.horizontal)
        .padding(.top, 20)
        .padding(.bottom, 12)
    }

    private var statusLines: [(text: String, isWarning: Bool)] {
        var lines: [(String, Bool)] = []

        if let lastRunAt = coordinator.lastRunAt {
            lines.append(("Last checked \(lastRunAt.formatted(.relative(presentation: .named))).", false))
        } else if hasSources {
            lines.append(("Not checked yet.", false))
        }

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

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        // Alert postings can arrive with nothing watched and no feed turned on.
        if !hasSources && liveJobs.isEmpty {
            ContentUnavailableView {
                Label("No Watched Companies", systemImage: "binoculars")
            } description: {
                Text("Add companies that hire through Greenhouse, Lever, Ashby, Workable or SmartRecruiters, and Discover will check their job boards for you. You can also turn on job feeds such as Remotive or Hacker News in Settings.")
            } actions: {
                Button("Add Companies") {
                    showingWatchlist = true
                }
                .buttonStyle(.borderedProminent)
                .tint(DesignSystem.Colors.accent)
            }
        } else {
            VStack(spacing: 0) {
                if settingsViewModel.discoverySearchProfile.isEmpty {
                    profileBanner
                }

                if liveJobs.isEmpty {
                    ContentUnavailableView {
                        Label("No New Postings", systemImage: "tray")
                    } description: {
                        Text("New postings from your watched companies and job feeds that match your search profile show up here.")
                    }
                } else {
                    ScrollView {
                        LazyVStack(spacing: 12) {
                            ForEach(liveJobs, id: \.sourceKey) { job in
                                DiscoverPostingRow(
                                    job: job,
                                    companyName: job.watchedCompanyID.flatMap { companyNamesByID[$0] }
                                        ?? job.companyName
                                        ?? "Unknown Company",
                                    onSave: { save(job) },
                                    onDismiss: { coordinator.dismiss(job) },
                                    onOpen: { open(job) }
                                )
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.vertical, 16)
                    }
                }
            }
        }
    }

    private var profileBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "slider.horizontal.3")
                .foregroundColor(DesignSystem.Colors.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text("Set up your search profile")
                    .font(.subheadline.weight(.semibold))
                Text("Without target titles or skills, every posting is shown and ranked only by recency.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Spacer()
            Button("Open Settings", action: onOpenSettings)
                .buttonStyle(.bordered)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(DesignSystem.Colors.surfaceElevated(colorScheme))
        )
        .padding(.horizontal, 20)
        .padding(.top, 12)
    }

    // MARK: - Actions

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

/// Adzuna's terms: "Jobs by Adzuna" at least 116×23 pt, with "Jobs" linking to adzuna.co.uk. Their logo isn't bundled, so "Adzuna" is linked text.
private struct AdzunaAttributionLabel: View {
    var body: some View {
        HStack(spacing: 4) {
            Link("Jobs", destination: AdzunaSearchSource.homeURL)
            Text("by")
                .foregroundColor(.secondary)
            Link("Adzuna", destination: AdzunaSearchSource.homeURL)
                .fontWeight(.bold)
        }
        .font(.subheadline.weight(.semibold))
        .foregroundColor(DesignSystem.Colors.accent)
        .frame(minWidth: 116, minHeight: 23, alignment: .leading)
    }
}

private struct DiscoverPostingRow: View {
    let job: DiscoveredJob
    let companyName: String
    let onSave: () -> Void
    let onDismiss: () -> Void
    let onOpen: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    private var metadata: String {
        [companyName, job.locationText, (job.postedAt ?? job.firstSeenAt).formatted(.relative(presentation: .named))]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    private var excerpt: String {
        String(job.descriptionText.prefix(400))
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(job.title.isEmpty ? "Untitled posting" : job.title)
                    .font(.headline)
                    .lineLimit(2)

                Spacer(minLength: 8)

                Text("Score \(job.localScore)")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(DesignSystem.Colors.accent.opacity(0.15)))
                    .foregroundColor(DesignSystem.Colors.accent)
            }

            Text(metadata)
                .font(.subheadline)
                .foregroundColor(.secondary)
                .lineLimit(1)

            HStack(spacing: 12) {
                eligibilityBadge
                sourceBadge
            }

            if !excerpt.isEmpty {
                Text(excerpt)
                    .font(.callout)
                    .foregroundColor(.secondary)
                    .lineLimit(2)
            }

            HStack(spacing: 8) {
                Button("Save", action: onSave)
                    .buttonStyle(.borderedProminent)
                    .tint(DesignSystem.Colors.accent)
                Button("Dismiss", action: onDismiss)
                    .buttonStyle(.bordered)
                Button(action: onOpen) {
                    Label("Open Posting", systemImage: "arrow.up.right.square")
                }
                .buttonStyle(.bordered)
                Spacer()
            }
            .controlSize(.small)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(DesignSystem.Colors.surfaceElevated(colorScheme))
        )
    }

    private var eligibilityBadge: some View {
        let (icon, color): (String, Color) = switch job.eligibility {
        case .pass: ("checkmark.seal", .green)
        case .unknown: ("questionmark.circle", .orange)
        case .fail: ("xmark.octagon", .red)
        }
        return Label(job.eligibility.displayName, systemImage: icon)
            .font(.caption.weight(.medium))
            .foregroundColor(color)
    }

    /// Feeds such as Remotive and Remote OK require naming them and linking back to their posting page.
    @ViewBuilder
    private var sourceBadge: some View {
        if job.boardKey == AdzunaSearchSource.pseudoBoardKey {
            AdzunaAttributionLabel()
        } else if job.origin != .board, let sourceName = job.sourceName {
            if let url = URL(string: job.attributionURL ?? job.url) {
                Link(destination: url) {
                    Label("via \(sourceName)", systemImage: "link")
                }
                .font(.caption.weight(.medium))
                .foregroundColor(DesignSystem.Colors.accent)
            } else {
                Label(sourceName, systemImage: "globe")
                    .font(.caption.weight(.medium))
                    .foregroundColor(.secondary)
            }
        }
    }
}
