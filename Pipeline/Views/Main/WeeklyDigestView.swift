import SwiftUI
import SwiftData
import PipelineKit

private typealias DS = DesignSystem

/// Insights > This week: the latest digest leads, then the schedule and earlier digests.
struct WeeklyDigestView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \WeeklyDigestSnapshot.weekStart, order: .reverse) private var digests: [WeeklyDigestSnapshot]
    @Query(sort: \JobApplication.updatedAt, order: .reverse) private var applications: [JobApplication]
    @Query(sort: \ResumeMasterRevision.createdAt, order: .reverse) private var resumeRevisions: [ResumeMasterRevision]

    @Bindable var settingsViewModel: SettingsViewModel
    let onOpenApplication: (JobApplication) -> Void
    var onOpenNotificationSettings: (() -> Void)? = nil
    var highlightedDigestID: UUID? = nil
    var onHandledNotificationOpenRequest: (() -> Void)? = nil

    @State private var highlightedSnapshotID: UUID?
    @State private var expandedDigestIDs: Set<UUID> = []
    @State private var generationError: String?

    private let digestService = WeeklyDigestService()

    private var latestDigest: WeeklyDigestSnapshot? { digests.first }
    private var historyDigests: [WeeklyDigestSnapshot] { Array(digests.dropFirst()) }

    private var currentResumeRevision: ResumeMasterRevision? {
        resumeRevisions.first(where: \.isCurrent) ?? resumeRevisions.first
    }

    private var isLatestDigestMissing: Bool {
        let interval = digestService.latestCompletedInterval(asOf: Date(), schedule: settingsViewModel.weeklyDigestSchedule)
        return !digests.contains(where: { abs($0.weekStart.timeIntervalSince(interval.start)) < 1 })
    }

    private var nextScheduledRun: Date {
        digestService.nextScheduledRun(after: Date(), schedule: settingsViewModel.weeklyDigestSchedule)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.md) {
            if let latestDigest {
                DeferredSection {
                    DigestRangeHeader(
                        digest: latestDigest,
                        isStale: isLatestDigestMissing,
                        onGenerate: isLatestDigestMissing ? { Task { await generateNow() } } : nil
                    )
                }
                DeferredSection {
                    DigestBody(
                        digest: latestDigest,
                        applications: applications,
                        isHighlighted: highlightedSnapshotID == latestDigest.id,
                        onOpenApplication: onOpenApplication
                    )
                }
            } else {
                DigestEmptyState(nextRun: nextScheduledRun) { Task { await generateNow() } }
            }
            DeferredSection {
                DigestScheduleRows(
                    nextRun: nextScheduledRun,
                    alertsOn: settingsViewModel.weeklyDigestNotificationsEnabled,
                    onOpenSettings: onOpenNotificationSettings
                )
                .padding(.top, 6)
            }
            if !historyDigests.isEmpty {
                DeferredSection { earlierDigests }
            }
        }
        .task { handleHighlightedDigestIfNeeded() }
        .onChange(of: highlightedDigestID) { _, _ in handleHighlightedDigestIfNeeded() }
        .alert("Weekly Digest Error", isPresented: Binding(
            get: { generationError != nil },
            set: { if !$0 { generationError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(generationError ?? "An unknown error occurred.")
        }
    }

    private var earlierDigests: some View {
        InsightsSection(title: "Earlier digests") {
            VStack(spacing: 0) {
                ForEach(Array(historyDigests.enumerated()), id: \.element.id) { index, digest in
                    if index > 0 { Hairline() }
                    DigestHistoryRow(
                        digest: digest,
                        isExpanded: expandedDigestIDs.contains(digest.id),
                        isHighlighted: highlightedSnapshotID == digest.id,
                        applications: applications,
                        onToggle: { toggle(digest.id) },
                        onOpenApplication: onOpenApplication
                    )
                }
            }
            .appCard(shadow: true)
        }
        .padding(.top, 6)
    }

    private func toggle(_ id: UUID) {
        if expandedDigestIDs.contains(id) {
            expandedDigestIDs.remove(id)
        } else {
            expandedDigestIDs.insert(id)
        }
    }

    @MainActor
    private func generateNow(referenceDate: Date = Date()) async {
        do {
            _ = try digestService.generateLatestDigestIfNeeded(
                applications: applications,
                existingDigests: digests,
                in: modelContext,
                currentResumeRevisionID: currentResumeRevision?.id,
                matchPreferences: settingsViewModel.jobMatchPreferences,
                schedule: settingsViewModel.weeklyDigestSchedule,
                referenceDate: referenceDate
            )
        } catch {
            generationError = error.localizedDescription
        }
    }

    private func handleHighlightedDigestIfNeeded() {
        guard let highlightedDigestID else { return }
        highlightedSnapshotID = highlightedDigestID
        if highlightedDigestID != latestDigest?.id {
            expandedDigestIDs.insert(highlightedDigestID)
        }
        onHandledNotificationOpenRequest?()
    }
}

// MARK: - Parts

private struct DigestRangeHeader: View {
    let digest: WeeklyDigestSnapshot
    let isStale: Bool
    let onGenerate: (() -> Void)?

    var body: some View {
        HStack(alignment: .center, spacing: DS.Spacing.ms) {
            VStack(alignment: .leading, spacing: 1) {
                Text(DigestFormat.range(digest.weekStart, digest.weekEnd))
                    .typography(.body).fontWeight(.semibold).monospacedDigit().foregroundStyle(DS.Colors.ink)
                Text(generatedText)
                    .typography(.footnote).monospacedDigit()
                    .foregroundStyle(isStale ? DS.Colors.warning : DS.Colors.ink2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let onGenerate {
                Button(action: onGenerate) {
                    HStack(spacing: 6) {
                        Icon(.refresh, size: 16)
                        Text("Generate now")
                    }
                }
                .buttonStyle(.quiet)
                .controlSize(.small)
                .accessibilityIdentifier("Generate now")
            }
        }
    }

    private var generatedText: String {
        let generated = "Generated \(DigestFormat.day(digest.generatedAt)) at \(digest.generatedAt.formatted(date: .omitted, time: .shortened))"
        return isStale ? "\(generated). A newer week is ready." : generated
    }
}

/// The insight, the six figures, supporting signals and next week's actions.
private struct DigestBody: View {
    let digest: WeeklyDigestSnapshot
    let applications: [JobApplication]
    var isHighlighted = false
    let onOpenApplication: (JobApplication) -> Void

    var body: some View {
        let insights = digest.sortedInsights
        VStack(alignment: .leading, spacing: DS.Spacing.md) {
            if let insight = insights.first {
                DigestInsight(insight: insight)
                    .padding(isHighlighted ? DS.Spacing.ms : 0)
                    .overlay {
                        if isHighlighted {
                            RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous)
                                .stroke(DS.Colors.ink, lineWidth: 2)
                        }
                    }
                    .padding(.top, 6)
            }
            DigestFigures(digest: digest).padding(.top, 6)
            if insights.count > 1 {
                DigestSignals(insights: Array(insights.dropFirst())).padding(.top, DS.Spacing.ms)
            }
            if !digest.sortedActionItems.isEmpty {
                DigestActions(digest: digest, applications: applications, onOpenApplication: onOpenApplication)
                    .padding(.top, 6)
            }
        }
    }
}

private struct DigestInsight: View {
    let insight: WeeklyDigestInsight

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Insight").typography(.caption).foregroundStyle(DS.Colors.ink3)
            Text(insight.title)
                .typography(.title)
                .foregroundStyle(DS.Colors.ink)
                .fixedSize(horizontal: false, vertical: true)
            if !insight.body.isEmpty {
                Text(insight.body)
                    .typography(.body)
                    .foregroundStyle(DS.Colors.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let evidence = insight.evidenceText, !evidence.isEmpty {
                (Text("Evidence. ").fontWeight(.semibold).foregroundColor(DS.Colors.ink) + Text(evidence).foregroundColor(DS.Colors.ink2))
                    .typography(.footnote)
                    .monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, DS.Spacing.ms)
                    .overlay(alignment: .leading) { Rectangle().fill(DS.Colors.line2).frame(width: 2) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct DigestFigures: View {
    let digest: WeeklyDigestSnapshot

    private var cells: [(label: String, value: String, caption: String)] {
        [
            ("Applications", "\(digest.newApplicationsCount)", DigestFormat.countDelta(digest.newApplicationsDelta)),
            ("Response rate", "\(Int((digest.responseRate * 100).rounded()))%", DigestFormat.pointsDelta(Int((digest.responseRateDelta * 100).rounded()))),
            ("Interviews", "\(digest.interviewsCompletedCount)", "\(digest.interviewsScheduledCount) booked next week"),
            ("Follow-ups", "\(digest.followUpsDueCount)", digest.overdueFollowUpsCount == 0 ? "Nothing overdue" : "\(digest.overdueFollowUpsCount) overdue"),
            ("Average match", digest.averageMatchScore.map { "\(Int($0.rounded()))" } ?? "—", digest.matchScoreDelta.map { DigestFormat.countDelta(Int($0.rounded())) } ?? "No earlier score"),
            ("Needs tailoring", "\(digest.needsTailoringCount)", "Recent applications")
        ]
    }

    var body: some View {
        let all = cells
        VStack(spacing: 0) {
            ForEach(0..<(all.count / 2), id: \.self) { row in
                HStack(spacing: 0) {
                    cell(all[row * 2]).padding(.trailing, DS.Spacing.md)
                    cell(all[row * 2 + 1])
                        .padding(.leading, DS.Spacing.md)
                        .overlay(alignment: .leading) { Rectangle().fill(DS.Colors.line).frame(width: 1) }
                }
                .overlay(alignment: .bottom) { Hairline() }
            }
        }
        .overlay(alignment: .top) { Hairline() }
    }

    private func cell(_ item: (label: String, value: String, caption: String)) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: DS.Spacing.sm) {
                Text(item.label).typography(.footnote).foregroundStyle(DS.Colors.ink2).lineLimit(1)
                Spacer(minLength: 0)
                Text(item.value).typography(.headline).monospacedDigit().foregroundStyle(DS.Colors.ink)
            }
            Text(item.caption).typography(.caption).foregroundStyle(DS.Colors.ink3).lineLimit(1).minimumScaleFactor(0.85)
        }
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct DigestSignals: View {
    let insights: [WeeklyDigestInsight]

    var body: some View {
        InsightsSection(title: "Supporting signals", spacing: DS.Spacing.xs) {
            VStack(spacing: 0) {
                ForEach(Array(insights.enumerated()), id: \.element.id) { index, insight in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(insight.title).typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink)
                        Text(insight.body).typography(.footnote).monospacedDigit().foregroundStyle(DS.Colors.ink2)
                        if let evidence = insight.evidenceText, !evidence.isEmpty {
                            Text(evidence).typography(.footnote).monospacedDigit().foregroundStyle(DS.Colors.ink3)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, DS.Spacing.ms)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .bottom) { if index < insights.count - 1 { Hairline() } }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

private struct DigestActions: View {
    let digest: WeeklyDigestSnapshot
    let applications: [JobApplication]
    let onOpenApplication: (JobApplication) -> Void

    var body: some View {
        let items = digest.sortedActionItems
        InsightsSection(title: "Next week", trailing: DigestFormat.range(digest.weekEnd, digest.weekEnd.addingTimeInterval(7 * 86_400))) {
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    if index > 0 { Hairline() }
                    row(item)
                }
            }
            .appCard(shadow: true)
        }
    }

    private func row(_ item: WeeklyDigestActionItem) -> some View {
        CardRow {
            Icon(icon(item.kind)).foregroundStyle(DS.Colors.ink)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink).lineLimit(1)
                detail(item).typography(.footnote).monospacedDigit().lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let id = item.applicationID, let application = applications.first(where: { $0.id == id }) {
                Button("Open") { onOpenApplication(application) }
                    .buttonStyle(.quiet)
                    .controlSize(.small)
                    .accessibilityLabel("Open \(application.companyName)")
            }
        }
    }

    private func detail(_ item: WeeklyDigestActionItem) -> Text {
        let due = item.dueDate.map { $0.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) }
        if item.isOverdue {
            let rest = [item.subtitle.flatMap { $0.isEmpty ? nil : $0 }, due.map { "was due \($0)" }].compactMap { $0 }
            return Text("Overdue").fontWeight(.semibold).foregroundColor(DS.Colors.warning)
                + Text(rest.isEmpty ? "" : " · " + rest.joined(separator: " · ")).foregroundColor(DS.Colors.ink2)
        }
        let parts = [item.subtitle.flatMap { $0.isEmpty ? nil : $0 }, item.dueDate.map { $0.formatted(date: .abbreviated, time: .shortened) }].compactMap { $0 }
        return Text(parts.joined(separator: " · ")).foregroundColor(DS.Colors.ink2)
    }

    private func icon(_ kind: WeeklyDigestActionKind) -> AppIcon {
        switch kind {
        case .interview: .conversation
        case .followUp: .time
        case .tailoring: .resume
        case .task: .tasks
        case .summary: .list
        }
    }
}

private struct DigestScheduleRows: View {
    let nextRun: Date
    let alertsOn: Bool
    let onOpenSettings: (() -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Next digest").typography(.body).foregroundStyle(DS.Colors.ink)
                Spacer(minLength: DS.Spacing.sm)
                Text(nextRun.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()))
                    .typography(.body).fontWeight(.semibold).monospacedDigit().foregroundStyle(DS.Colors.ink)
            }
            .frame(minHeight: DS.dense(48, mac: 36))
            Hairline()
            if let onOpenSettings {
                InsightsLinkRow(title: "Digest alerts", value: alertsOn ? "On" : "Off", action: onOpenSettings)
            } else {
                HStack {
                    Text("Digest alerts").typography(.body).foregroundStyle(DS.Colors.ink)
                    Spacer()
                    Text(alertsOn ? "On" : "Off").typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink)
                }
                .frame(minHeight: DS.dense(48, mac: 36))
            }
        }
        .overlay(alignment: .top) { Hairline() }
        .overlay(alignment: .bottom) { Hairline() }
    }
}

private struct DigestHistoryRow: View {
    let digest: WeeklyDigestSnapshot
    let isExpanded: Bool
    let isHighlighted: Bool
    let applications: [JobApplication]
    let onToggle: () -> Void
    let onOpenApplication: (JobApplication) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: onToggle) {
                CardRow {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(DigestFormat.range(digest.weekStart, digest.weekEnd))
                            .typography(.body).fontWeight(.semibold).monospacedDigit().foregroundStyle(DS.Colors.ink)
                        Text(digest.sortedInsights.first?.title ?? "Generated \(DigestFormat.day(digest.generatedAt))")
                            .typography(.footnote).foregroundStyle(DS.Colors.ink2).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Icon(.forward, size: 14)
                        .foregroundStyle(DS.Colors.ink3)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .animation(DS.Motion.standard(0.25, reduceMotion: reduceMotion), value: isExpanded)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
            if isExpanded {
                DigestBody(digest: digest, applications: applications, onOpenApplication: onOpenApplication)
                    .padding(.horizontal, DS.Spacing.md)
                    .padding(.bottom, DS.Spacing.md)
            }
        }
        .overlay {
            if isHighlighted {
                RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous).stroke(DS.Colors.ink, lineWidth: 2)
            }
        }
    }
}

private struct DigestEmptyState: View {
    let nextRun: Date
    let onGenerate: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            Text("No weekly digest yet").typography(.headline).foregroundStyle(DS.Colors.ink)
            Text("Pipeline writes your first digest after the next weekly slot, or now if you ask.")
                .typography(.footnote)
                .foregroundStyle(DS.Colors.ink2)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: onGenerate) {
                HStack(spacing: 6) {
                    Icon(.refresh, size: 16)
                    Text("Generate now")
                }
            }
            .buttonStyle(.ink)
            .controlSize(.small)
            .padding(.top, DS.Spacing.xs)
            .accessibilityIdentifier("Generate now")
        }
        .padding(.top, DS.Spacing.sm)
    }
}

enum DigestFormat {
    /// "23–29 November" in the reader's locale; months shorten when the week spans two. The end is exclusive.
    static func range(_ start: Date, _ end: Date) -> String {
        let calendar = Calendar.current
        let last = max(start, calendar.date(byAdding: .second, value: -1, to: end) ?? end)
        let month: Date.FormatStyle.Symbol.Month = calendar.isDate(start, equalTo: last, toGranularity: .month) ? .wide : .abbreviated
        return (start..<last).formatted(.interval.day().month(month))
    }

    static func day(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "today" }
        if calendar.isDateInYesterday(date) { return "yesterday" }
        return "on \(date.formatted(.dateTime.day().month(.abbreviated)))"
    }

    static func countDelta(_ delta: Int) -> String {
        if delta == 0 { return "Same as the week before" }
        return "\(delta > 0 ? "Up" : "Down") \(abs(delta)) on the week before"
    }

    static func pointsDelta(_ points: Int) -> String {
        if points == 0 { return "No change" }
        return "\(points > 0 ? "Up" : "Down") \(abs(points)) point\(abs(points) == 1 ? "" : "s")"
    }
}
