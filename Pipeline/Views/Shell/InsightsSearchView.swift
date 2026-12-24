import SwiftUI
import SwiftData
import PipelineKit

private typealias DS = DesignSystem

/// Insights > Search, the old Dashboard: what the board shows leads, every other Dashboard section follows.
struct InsightsSearchView: View {
    @Query(sort: \JobApplication.updatedAt, order: .reverse) private var applications: [JobApplication]
    @Query(sort: \JobSearchCycle.updatedAt, order: .reverse) private var cycles: [JobSearchCycle]
    @Query(sort: \SearchGoal.updatedAt, order: .reverse) private var goals: [SearchGoal]
    @Query(sort: \ResumeMasterRevision.createdAt, order: .reverse) private var resumeRevisions: [ResumeMasterRevision]
    @Query(sort: \RejectionLearningSnapshot.generatedAt, order: .reverse) private var rejectionLearningSnapshots: [RejectionLearningSnapshot]
    @Query(sort: \WeeklyDigestSnapshot.weekStart, order: .reverse) private var digests: [WeeklyDigestSnapshot]
    @State private var viewModel = DashboardViewModel()

    let settingsViewModel: SettingsViewModel
    let context: InsightsPageContext
    var onboardingProgress: OnboardingProgress?
    var onOnboardingAction: ((OnboardingAction) -> Void)?
    var onHideOnboardingGuidance: (() -> Void)?

    private var currentResumeRevision: ResumeMasterRevision? {
        resumeRevisions.first(where: \.isCurrent) ?? resumeRevisions.first
    }

    private var refreshToken: String {
        let appToken = applications.map { "\($0.id.uuidString)-\($0.updatedAt.timeIntervalSinceReferenceDate)" }.joined(separator: "|")
        let cycleToken = cycles.map { "\($0.id.uuidString)-\($0.updatedAt.timeIntervalSinceReferenceDate)" }.joined(separator: "|")
        let goalToken = goals.map { "\($0.id.uuidString)-\($0.updatedAt.timeIntervalSinceReferenceDate)" }.joined(separator: "|")
        return "\(context.scope.rawValue)|\(settingsViewModel.analyticsBaseCurrency.rawValue)|\(currentResumeRevision?.id.uuidString ?? "none")|\(settingsViewModel.jobMatchPreferences.fingerprint)|\(appToken)|\(cycleToken)|\(goalToken)"
    }

    var body: some View {
        Group {
            if let analytics = viewModel.analytics {
                #if os(macOS)
                SearchMacLayout(analytics: analytics, page: page)
                #else
                SearchPhoneLayout(analytics: analytics, page: page)
                #endif
            } else if viewModel.isRefreshing {
                SearchLoadingState()
            } else {
                SearchEmptyState(
                    onboardingProgress: onboardingProgress,
                    onOnboardingAction: onOnboardingAction,
                    onHideOnboardingGuidance: onHideOnboardingGuidance,
                    onOpenCycles: context.openCycles
                )
            }
        }
        .task(id: refreshToken) {
            viewModel.selectedScope = context.scope
            await viewModel.refresh(
                token: refreshToken,
                applications: applications,
                cycles: cycles,
                goals: goals,
                baseCurrency: settingsViewModel.analyticsBaseCurrency,
                rejectionLearningSnapshot: rejectionLearningSnapshots.first,
                currentResumeRevisionID: currentResumeRevision?.id,
                matchPreferences: settingsViewModel.jobMatchPreferences
            )
        }
        .onDisappear { viewModel.cancelRefresh() }
    }

    private var page: SearchPage {
        SearchPage(
            currency: settingsViewModel.analyticsBaseCurrency,
            readInsight: digests.first?.sortedInsights.first,
            openCycles: context.openCycles,
            openThisWeek: { context.openTab(.thisWeek) }
        )
    }
}

/// Values every block may need besides the analytics.
struct SearchPage {
    let currency: Currency
    let readInsight: WeeklyDigestInsight?
    let openCycles: () -> Void
    let openThisWeek: () -> Void
}

// MARK: - Layouts

private struct SearchPhoneLayout: View {
    let analytics: DashboardAnalyticsResult
    let page: SearchPage

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.md) {
            DeferredSection { SearchResponseFigure(analytics: analytics) }
            DeferredSection {
                FigureStrip(items: SearchFormat.figures(analytics))
            }
            DeferredSection { SearchStandBlock(analytics: analytics).padding(.top, DS.Spacing.ms) }
            Hairline()
            DeferredSection { SearchGoalsBlock(analytics: analytics, openCycles: page.openCycles) }
            Hairline()
            DeferredSection { SearchCadenceBlock(cells: analytics.cadenceHeatmap) }
            Hairline()
            DeferredSection { SearchTimeBlock(analytics: analytics) }
            if let insight = page.readInsight {
                SearchReadPanel(insight: insight, onOpen: page.openThisWeek).padding(.top, DS.Spacing.sm)
            }
            Hairline().padding(.top, DS.Spacing.sm)
            DeferredSection { SearchPayBlock(analytics: analytics, currency: page.currency) }
            SearchMoreBlocks(analytics: analytics, page: page)
        }
    }
}

/// The Dashboard sections the board doesn't draw, in the same language.
private struct SearchMoreBlocks: View {
    let analytics: DashboardAnalyticsResult
    let page: SearchPage

    var body: some View {
        Hairline()
        DeferredSection { SearchReferralBlock(analytics: analytics) }
        Hairline()
        DeferredSection { SearchRejectionBlock(summary: analytics.rejectionSummary) }
        Hairline()
        DeferredSection { SearchChecklistBlock(analytics: analytics) }
        Hairline()
        DeferredSection { SearchMatchBlock(analytics: analytics) }
        Hairline()
        DeferredSection { SearchCycleBlock(cycle: analytics.activeCycle, openCycles: page.openCycles) }
    }
}

#if os(macOS)
private struct SearchMacLayout: View {
    let analytics: DashboardAnalyticsResult
    let page: SearchPage

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.md) {
            MacCardRow {
                DeferredSection {
                    VStack(alignment: .leading, spacing: 14) {
                        SearchResponseFigure(analytics: analytics, showsLabel: true)
                        Spacer(minLength: 0)
                        FigureStrip(items: SearchFormat.figures(analytics), bottomRule: false)
                    }
                    .insightsCard()
                }
                .frame(minWidth: 360, idealWidth: 360, maxWidth: 470)
                DeferredSection { SearchStandBlock(analytics: analytics).insightsCard() }
                    .frame(minWidth: 420, idealWidth: 420, maxWidth: .infinity)
            }
            MacCardRow {
                DeferredSection {
                    SearchGoalsBlock(analytics: analytics, openCycles: page.openCycles, showsChecklist: true).insightsCard()
                }
                .macColumn()
                DeferredSection { SearchCadenceBlock(cells: analytics.cadenceHeatmap).insightsCard() }.macColumn()
                DeferredSection { SearchTimeBlock(analytics: analytics, showsCaption: true).insightsCard() }.macColumn()
            }
            MacCardRow {
                if let insight = page.readInsight {
                    SearchReadPanel(insight: insight, onOpen: page.openThisWeek).macColumn(380)
                }
                DeferredSection { SearchPayBlock(analytics: analytics, currency: page.currency).insightsCard() }.macColumn(380)
            }
            MacCardRow {
                DeferredSection { SearchReferralBlock(analytics: analytics).insightsCard() }.macColumn()
                DeferredSection { SearchRejectionBlock(summary: analytics.rejectionSummary).insightsCard() }.macColumn()
                DeferredSection { SearchChecklistBlock(analytics: analytics).insightsCard() }.macColumn()
            }
            MacCardRow {
                DeferredSection { SearchMatchBlock(analytics: analytics).insightsCard() }.macColumn()
                DeferredSection { SearchCycleBlock(cycle: analytics.activeCycle, openCycles: page.openCycles).insightsCard() }.macColumn()
            }
        }
    }
}

/// Cards side by side with equal heights, stacked when the window is too narrow.
private struct MacCardRow<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: DS.Spacing.md) { content }
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: DS.Spacing.md) { content }
        }
    }
}

private extension View {
    func macColumn(_ width: CGFloat = 300) -> some View {
        frame(minWidth: width, idealWidth: width, maxWidth: .infinity)
    }
}
#endif

// MARK: - Board blocks

private struct SearchResponseFigure: View {
    let analytics: DashboardAnalyticsResult
    var showsLabel = false

    var body: some View {
        VStack(alignment: .leading, spacing: DS.dense(DS.Spacing.sm, mac: 6)) {
            if showsLabel {
                Text("Response rate").typography(.caption).foregroundStyle(DS.Colors.ink3)
            }
            RollingFigure(value: SearchFormat.percent(analytics.currentSnapshot.responseRate))
                .accessibilityLabel("Response rate \(SearchFormat.percent(analytics.currentSnapshot.responseRate)) percent")
            (Text("of applications got a reply. ").fontWeight(.semibold).foregroundColor(DS.Colors.ink)
                + Text(SearchFormat.delta(analytics)).foregroundColor(DS.Colors.ink3))
                .typography(.body)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, DS.dense(6, mac: 0))
    }
}

private struct SearchStandBlock: View {
    let analytics: DashboardAnalyticsResult

    var body: some View {
        let largest = max(analytics.funnel.map(\.count).max() ?? 0, 1)
        VStack(alignment: .leading, spacing: DS.dense(DS.Spacing.ms, mac: DS.Spacing.md)) {
            InsightsHeading(title: "Where applications stand")
            VStack(spacing: DS.dense(DS.Spacing.sm, mac: 10)) {
                ForEach(analytics.funnel) { item in
                    InsightsBarRow(
                        label: item.status.displayName,
                        fraction: Double(item.count) / Double(largest),
                        value: "\(item.count)",
                        color: DS.Stage(item.status)?.fill ?? DS.Colors.line2,
                        valueWidth: DS.dense(18, mac: 20)
                    )
                }
            }
            #if os(macOS)
            Spacer(minLength: 0)
            FigureStrip(items: SearchFormat.rates(analytics).map { ($0.value, "Applied to \($0.label)") }, bottomRule: false)
            #else
            Text(SearchFormat.rates(analytics).enumerated().map { index, rate in
                index == 0 ? "Reply \(rate.value)" : "to \(rate.label) \(rate.value)"
            }.joined(separator: " · "))
                .typography(.footnote)
                .foregroundStyle(DS.Colors.ink2)
            #endif
        }
    }
}

private struct SearchGoalsBlock: View {
    let analytics: DashboardAnalyticsResult
    let openCycles: () -> Void
    var showsChecklist = false

    var body: some View {
        InsightsSection(title: title, spacing: DS.dense(DS.Spacing.ms, mac: 14)) {
            if analytics.goalProgress.isEmpty {
                InsightsNote(
                    text: analytics.activeCycle == nil
                        ? "Start or activate a search cycle to track weekly or monthly goals."
                        : "Set weekly or monthly goals for \(analytics.activeCycle?.name ?? "the active cycle") to track them here.",
                    actionTitle: analytics.activeCycle == nil ? "Manage cycles" : "Create goals",
                    action: openCycles
                )
            } else {
                ForEach(analytics.goalProgress) { goal in
                    InsightsProgressRow(
                        label: goal.title,
                        value: "\(goal.progress) of \(goal.target)",
                        fraction: Double(min(goal.progress, goal.target)) / Double(max(goal.target, 1)),
                        caption: allWeekly ? nil : goal.periodLabel
                    )
                }
            }
            if showsChecklist, analytics.currentChecklist.totalItems > 0 {
                InsightsProgressRow(
                    label: "Checklist tasks done",
                    value: "\(analytics.currentChecklist.completedItems) of \(analytics.currentChecklist.totalItems)",
                    fraction: analytics.currentChecklist.completionRate
                )
            }
        }
    }

    private var allWeekly: Bool {
        analytics.goalProgress.allSatisfy { $0.cadence == .weekly }
    }

    private var title: String {
        if analytics.goalProgress.isEmpty { return "Goals" }
        if allWeekly { return "Goals this week" }
        if analytics.goalProgress.allSatisfy({ $0.cadence == .monthly }) { return "Goals this month" }
        return "Goals"
    }
}

private struct SearchCadenceBlock: View {
    let cells: [DashboardHeatmapCell]

    private var weeks: [(start: Date, cells: [DashboardHeatmapCell])] {
        Dictionary(grouping: cells, by: \.weekStart)
            .map { (start: $0.key, cells: $0.value.sorted { $0.weekdayIndex < $1.weekdayIndex }) }
            .sorted { $0.start < $1.start }
    }

    var body: some View {
        InsightsSection(title: "When you applied", trailing: "Last 12 weeks", spacing: DS.dense(DS.Spacing.ms, mac: 14)) {
            let columns = weeks
            if columns.isEmpty {
                InsightsNote(text: "Submitted applications show here as a pattern of days.")
            } else {
                HStack(spacing: 4) {
                    ForEach(columns, id: \.start) { week in
                        VStack(spacing: 4) {
                            ForEach(week.cells) { cell in
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(DS.Colors.ink)
                                    .opacity(Self.strength(cell.count))
                                    .frame(height: DS.dense(15, mac: 14))
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .accessibilityElement()
                .accessibilityLabel("Applications per day over the last 12 weeks: \(cells.reduce(0) { $0 + $1.count }) in all")
                HStack {
                    Text(columns.first?.start.formatted(.dateTime.day().month(.abbreviated)) ?? "")
                    Spacer()
                    Text("This week")
                }
                .typography(.caption)
                .foregroundStyle(DS.Colors.ink3)
            }
        }
    }

    /// Ink at four strengths.
    static func strength(_ count: Int) -> Double {
        switch count {
        case ...0: 0.08
        case 1: 0.22
        case 2: 0.45
        default: 0.85
        }
    }
}

private struct SearchTimeBlock: View {
    let analytics: DashboardAnalyticsResult
    var showsCaption = false

    var body: some View {
        let longest = max(analytics.timeInStage.map(\.averageDays).max() ?? 0, 1)
        InsightsSection(title: "Average time in a stage", spacing: DS.dense(DS.Spacing.ms, mac: 14)) {
            if analytics.timeInStage.isEmpty {
                InsightsNote(text: "Stage timing shows once applications move through the pipeline.")
            } else {
                VStack(spacing: DS.dense(DS.Spacing.sm, mac: DS.Spacing.ms)) {
                    ForEach(analytics.timeInStage) { item in
                        let days = Int(item.averageDays.rounded())
                        InsightsBarRow(
                            label: item.status.displayName,
                            fraction: item.averageDays / longest,
                            value: "\(days) day\(days == 1 ? "" : "s")",
                            color: DS.Stage(item.status)?.fill ?? DS.Colors.ink3,
                            barHeight: DS.dense(6, mac: 8)
                        )
                    }
                }
                if showsCaption {
                    Spacer(minLength: 0)
                    Text("Average days since applying, for applications in each stage now.")
                        .typography(.footnote)
                        .foregroundStyle(DS.Colors.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

private struct SearchReadPanel: View {
    let insight: WeeklyDigestInsight
    let onOpen: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DS.dense(DS.Spacing.ms, mac: 14)) {
            VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                Text("This week's read")
                    .font(.system(size: DS.dense(12, mac: 11.5), weight: .semibold))
                    .foregroundStyle(DS.Colors.ink3)
                Text(insight.title)
                    .typography(DS.dense(.headline, mac: .title))
                    .foregroundStyle(DS.Colors.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            #if os(macOS)
            if !insight.body.isEmpty {
                Text(insight.body)
                    .font(.system(size: 13))
                    .foregroundStyle(DS.Colors.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            #endif
            Button("Open this week", action: onOpen)
                .buttonStyle(.quiet)
                .controlSize(DS.dense(.regular, mac: .small))
        }
        .padding(DS.dense(18, mac: 22))
        .frame(maxWidth: .infinity, maxHeight: DS.dense(nil, mac: .infinity), alignment: .topLeading)
        .appCard(cornerRadius: DS.Radius.card, shadow: false)
    }
}

private struct SearchPayBlock: View {
    let analytics: DashboardAnalyticsResult
    let currency: Currency

    var body: some View {
        InsightsSection(title: "Pay", trailing: currency.rawValue, spacing: DS.Spacing.md) {
            if analytics.salaryDistribution.isEmpty && analytics.averageExpectedComp == nil && analytics.averageOfferedComp == nil {
                InsightsNote(text: "Add posted, expected or offered pay to applications to see pay here.")
            } else {
                HStack(alignment: .top, spacing: 28) {
                    figure(analytics.averageExpectedComp, label: "Average you asked for")
                    figure(analytics.averageOfferedComp, label: "Average offered")
                }
                if !analytics.salaryDistribution.isEmpty {
                    SearchPayBars(bins: analytics.salaryDistribution)
                }
                if let note = fxNote {
                    ApplicationStateLine(text: note, tone: .warning)
                }
            }
        }
    }

    private var fxNote: String? {
        if analytics.fxUsedFallback { return "Using cached exchange rates to convert to \(currency.rawValue)." }
        let missing = analytics.missingSalaryConversionCount
        if missing > 0 { return "\(missing) amount\(missing == 1 ? "" : "s") couldn't be converted to \(currency.rawValue)." }
        return nil
    }

    private func figure(_ value: Double?, label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value.map { currency.format(Int($0.rounded())) } ?? "—")
                .typography(.title)
                .monospacedDigit()
                .foregroundStyle(DS.Colors.ink)
            Text(label).typography(.caption).foregroundStyle(DS.Colors.ink3)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct SearchPayBars: View {
    let bins: [DashboardSalaryBin]

    var body: some View {
        let largest = max(bins.map(\.count).max() ?? 0, 1)
        // Capped so one band is one modest bar; each label sits under its own bar.
        let barWidth: CGFloat = DS.dense(56, mac: 96)
        HStack(alignment: .bottom, spacing: 10) {
            ForEach(bins) { bin in
                VStack(spacing: DS.Spacing.sm) {
                    UnevenRoundedRectangle(topLeadingRadius: 6, bottomLeadingRadius: 2, bottomTrailingRadius: 2, topTrailingRadius: 6, style: .continuous)
                        .fill(DS.Colors.ink.opacity(0.85))
                        .frame(height: max(4, 84 * CGFloat(bin.count) / CGFloat(largest)))
                        .frame(height: 84, alignment: .bottom)
                    Text(bin.label)
                        .typography(.caption)
                        .monospacedDigit()
                        .foregroundStyle(DS.Colors.ink3)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                .frame(maxWidth: barWidth)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement()
        .accessibilityLabel("Applications by pay: " + bins.map { "\($0.label), \($0.count)" }.joined(separator: "; "))
    }
}

// MARK: - Sections the board doesn't draw

private struct SearchReferralBlock: View {
    let analytics: DashboardAnalyticsResult

    var body: some View {
        let referrals = analytics.referralSummary
        InsightsSection(title: "Referrals", trailing: SearchFormat.percentText(referrals.interviewReferralRate)) {
            Text("\(referrals.interviewingApplicationsWithReferral) of \(analytics.currentSnapshot.interviewingApplications) interviews came through a referral you received.")
                .typography(.footnote)
                .foregroundStyle(DS.Colors.ink2)
                .fixedSize(horizontal: false, vertical: true)
            ApplicationDefinitionList(rows: [
                ("Referred", "\(referrals.applicationsWithReceivedReferral) application\(referrals.applicationsWithReceivedReferral == 1 ? "" : "s")"),
                ("Interviews", "\(referrals.interviewingApplicationsWithReferral) from referrals"),
                ("Received", "\(referrals.receivedReferralAttempts) referral\(referrals.receivedReferralAttempts == 1 ? "" : "s")"),
                ("Conversion", "\(SearchFormat.percentText(referrals.interviewReferralRate)) to interview")
            ])
        }
    }
}

private struct SearchRejectionBlock: View {
    let summary: DashboardRejectionSummary

    var body: some View {
        InsightsSection(title: "Rejection learnings", trailing: summary.hasFreshInsights ? "Analysis ready" : nil) {
            if summary.rejectedApplications == 0 {
                InsightsNote(text: "Learnings show once rejected applications fall in this window.")
            } else {
                ApplicationDefinitionList(rows: [("Logged", "\(summary.loggedRejections) of \(summary.rejectedApplications) rejections")])
                Text(message)
                    .typography(.footnote)
                    .foregroundStyle(DS.Colors.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                if summary.hasFreshInsights, summary.loggedRejections >= 3 {
                    if let signal = summary.topSignal {
                        learning("Pattern", signal)
                    }
                    if let recovery = summary.topRecoverySuggestion {
                        learning("Recovery", recovery)
                    }
                }
            }
        }
    }

    private var message: String {
        let missing = summary.missingLogCount
        let missingText = missing == 0 ? "Every rejection is logged." : "\(missing) still need a rejection log."
        if summary.loggedRejections < 3 {
            return "\(missingText) Log at least 3 to find patterns with more confidence."
        }
        if !summary.hasFreshInsights {
            return "\(missingText) The latest analysis is missing or out of date."
        }
        return missingText
    }

    private func learning(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink)
            Text(text).typography(.footnote).foregroundStyle(DS.Colors.ink2).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, DS.Spacing.ms)
        .overlay(alignment: .leading) { Rectangle().fill(DS.Colors.line2).frame(width: 2) }
    }
}

private struct SearchChecklistBlock: View {
    let analytics: DashboardAnalyticsResult

    var body: some View {
        let checklist = analytics.currentChecklist
        InsightsSection(title: "Checklist", trailing: checklist.totalItems > 0 ? SearchFormat.percentText(checklist.completionRate) : nil) {
            if checklist.totalItems == 0 {
                InsightsNote(text: "No checklist items fall in this window.")
            } else {
                checklistRows(checklist)
            }
        }
    }

    @ViewBuilder
    private func checklistRows(_ checklist: DashboardChecklistSnapshot) -> some View {
            InsightsProgressRow(
                label: "Done",
                value: "\(checklist.completedItems) of \(checklist.totalItems)",
                fraction: checklist.completionRate
            )
            ApplicationDefinitionList(rows: [
                ("Open", "\(checklist.openItems) item\(checklist.openItems == 1 ? "" : "s")"),
                ("Overdue", "\(checklist.overdueItems) past due")
            ])
            Text(SearchFormat.checklistDelta(analytics))
                .typography(.footnote)
                .foregroundStyle(DS.Colors.ink2)
    }
}

private struct SearchMatchBlock: View {
    let analytics: DashboardAnalyticsResult

    var body: some View {
        InsightsSection(title: "Match scores") {
            HStack(spacing: DS.Spacing.ms) {
                if let average = analytics.averageMatchScore {
                    MatchRing(score: Int(average.rounded()), size: .regular)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(analytics.averageMatchScore.map { "Average match \(Int($0.rounded()))" } ?? "No match scores yet")
                        .typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink)
                    Text(staleText)
                        .typography(.footnote).foregroundStyle(DS.Colors.ink2)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var staleText: String {
        if analytics.averageMatchScore == nil { return "Scored applications show their average here." }
        let stale = analytics.staleMatchCount
        return stale > 0 ? "\(stale) score\(stale == 1 ? " is" : "s are") out of date" : "Every score is up to date"
    }
}

private struct SearchCycleBlock: View {
    let cycle: JobSearchCycle?
    let openCycles: () -> Void

    var body: some View {
        InsightsSection(title: "Search cycle", trailing: cycle?.name) {
            if let cycle {
                let apps = cycle.applications ?? []
                Text(summary(apps))
                    .typography(.footnote)
                    .foregroundStyle(DS.Colors.ink2)
                    .monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("No active cycle. Start one to group applications and set goals.")
                    .typography(.footnote)
                    .foregroundStyle(DS.Colors.ink2)
            }
            Button("Cycles and goals", action: openCycles)
                .buttonStyle(.quiet)
                .controlSize(.small)
        }
    }

    private func summary(_ apps: [JobApplication]) -> String {
        let counts: [(ApplicationStatus, String)] = [(.saved, "saved"), (.applied, "applied"), (.interviewing, "interviewing"), (.offered, "offered")]
        let parts = counts.map { status, word in "\(apps.filter { $0.status == status }.count) \(word)" }
        return "\(apps.count) in the pipeline: " + parts.joined(separator: ", ") + "."
    }
}

// MARK: - States

private struct SearchLoadingState: View {
    var body: some View {
        HStack(spacing: DS.Spacing.ms) {
            ProgressView().controlSize(.small)
            Text("Working out your numbers…").typography(.footnote).foregroundStyle(DS.Colors.ink2)
        }
        .padding(.vertical, DS.Spacing.xl)
    }
}

private struct SearchEmptyState: View {
    let onboardingProgress: OnboardingProgress?
    let onOnboardingAction: ((OnboardingAction) -> Void)?
    let onHideOnboardingGuidance: (() -> Void)?
    let onOpenCycles: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.md) {
            if let onboardingProgress, onboardingProgress.shouldShowSetupGuidance, let onOnboardingAction {
                OnboardingChecklistCard(
                    title: "Finish core setup",
                    progress: onboardingProgress,
                    onAction: onOnboardingAction,
                    onMute: onHideOnboardingGuidance
                )
            }
            VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                Text("No numbers yet").typography(.headline).foregroundStyle(DS.Colors.ink)
                Text("Add applications or start a search cycle, and your response rate, goals and pay show here.")
                    .typography(.footnote)
                    .foregroundStyle(DS.Colors.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: DS.Spacing.sm) {
                if let onOnboardingAction {
                    Button("Add application") { onOnboardingAction(.addApplication) }
                        .buttonStyle(.ink)
                        .controlSize(.small)
                }
                Button("Cycles and goals", action: onOpenCycles)
                    .buttonStyle(.quiet)
                    .controlSize(.small)
            }
        }
        .padding(.top, DS.Spacing.sm)
    }
}

// MARK: - Formatting

enum SearchFormat {
    static func percent(_ value: Double) -> Int { Int((value * 100).rounded()) }

    static func percentText(_ value: Double) -> String { "\(percent(value))%" }

    static func figures(_ analytics: DashboardAnalyticsResult) -> [(value: String, label: String)] {
        [
            ("\(analytics.currentSnapshot.submittedApplications)", "Submitted"),
            ("\(analytics.currentSnapshot.interviewingApplications)", "Interviews"),
            ("\(analytics.currentSnapshot.offeredApplications)", "Offers")
        ]
    }

    /// Reply, interview and offer rates from submitted applications.
    static func rates(_ analytics: DashboardAnalyticsResult) -> [(value: String, label: String)] {
        let snapshot = analytics.currentSnapshot
        let submitted = Double(max(snapshot.submittedApplications, 1))
        let interview = snapshot.submittedApplications == 0 ? 0 : Double(snapshot.interviewingApplications) / submitted
        let offer = snapshot.submittedApplications == 0 ? 0 : Double(snapshot.offeredApplications) / submitted
        return [(percentText(snapshot.responseRate), "reply"), (percentText(interview), "interview"), (percentText(offer), "offer")]
    }

    /// "Up 8 points on last month." against the window before this one.
    static func delta(_ analytics: DashboardAnalyticsResult) -> String {
        let against: String
        switch analytics.scope {
        case .thisWeek: against = "last week"
        case .thisMonth: against = "last month"
        case .currentCycle:
            guard let previous = analytics.previousCycle else {
                if let cycle = analytics.activeCycle {
                    return "Since \(cycle.startDate.formatted(.dateTime.day().month(.wide)))."
                }
                return "No active cycle."
            }
            against = previous.name
        }
        let change = percent(analytics.currentSnapshot.responseRate) - percent(analytics.previousSnapshot.responseRate)
        if change == 0 { return "Same as \(against)." }
        let points = abs(change) == 1 ? "point" : "points"
        return "\(change > 0 ? "Up" : "Down") \(abs(change)) \(points) on \(against)."
    }

    static func checklistDelta(_ analytics: DashboardAnalyticsResult) -> String {
        let change = percent(analytics.currentChecklist.completionRate) - percent(analytics.previousChecklist.completionRate)
        let label = analytics.comparisonLabel
        if change == 0 { return "Completion is unchanged \(label)." }
        return "Completion is \(change > 0 ? "up" : "down") \(abs(change)) points \(label)."
    }
}
