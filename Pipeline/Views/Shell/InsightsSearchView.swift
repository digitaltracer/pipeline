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

    private var targetPay: ClosedRange<Double>? {
        let preferences = settingsViewModel.jobMatchPreferences
        guard preferences.preferredCurrency == settingsViewModel.analyticsBaseCurrency,
              let low = preferences.preferredSalaryMin, let high = preferences.preferredSalaryMax, low < high else { return nil }
        return Double(low)...Double(high)
    }

    private var page: SearchPage {
        SearchPage(
            currency: settingsViewModel.analyticsBaseCurrency,
            targetPay: targetPay,
            readInsight: digests.first?.sortedInsights.first,
            openCycles: context.openCycles,
            openThisWeek: { context.openTab(.thisWeek) }
        )
    }
}

/// Values every block may need besides the analytics.
struct SearchPage {
    let currency: Currency
    /// The pay in the search profile, when it is in the same currency.
    let targetPay: ClosedRange<Double>?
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
            DeferredSection { SearchPayBlock(analytics: analytics, page: page) }
            SearchMoreBlocks(analytics: analytics, page: page)
        }
    }
}

/// The Dashboard sections the board doesn't draw, in the same language.
private struct SearchMoreBlocks: View {
    let analytics: DashboardAnalyticsResult
    let page: SearchPage

    var body: some View {
        ForEach(SearchExtra.shown(in: analytics)) { extra in
            Hairline()
            DeferredSection { extra.block(analytics) }
        }
        Hairline()
        DeferredSection { SearchCycleBlock(cycle: analytics.activeCycle, openCycles: page.openCycles) }
        if !SearchExtra.waiting(in: analytics).isEmpty {
            Hairline()
            DeferredSection { SearchWaitingBlock(extras: SearchExtra.waiting(in: analytics)) }
        }
    }
}

/// The smaller sections. One with nothing in it waits in a single list rather than taking a card of its own.
private enum SearchExtra: CaseIterable, Identifiable {
    case referrals, rejections, checklist, matches

    var id: Self { self }

    var title: String {
        switch self {
        case .referrals: "Referrals"
        case .rejections: "Rejection learnings"
        case .checklist: "Checklist"
        case .matches: "Match scores"
        }
    }

    var arrives: String {
        switch self {
        case .referrals: "when someone refers you"
        case .rejections: "when an application is rejected"
        case .checklist: "when a task is due"
        case .matches: "when a job is scored"
        }
    }

    private func hasContent(_ analytics: DashboardAnalyticsResult) -> Bool {
        switch self {
        case .referrals: analytics.referralSummary.receivedReferralAttempts > 0 || analytics.referralSummary.applicationsWithReceivedReferral > 0
        case .rejections: analytics.rejectionSummary.rejectedApplications > 0
        case .checklist: analytics.currentChecklist.totalItems > 0
        case .matches: analytics.averageMatchScore != nil
        }
    }

    static func shown(in analytics: DashboardAnalyticsResult) -> [Self] { allCases.filter { $0.hasContent(analytics) } }
    static func waiting(in analytics: DashboardAnalyticsResult) -> [Self] { allCases.filter { !$0.hasContent(analytics) } }

    @ViewBuilder
    func block(_ analytics: DashboardAnalyticsResult) -> some View {
        switch self {
        case .referrals: SearchReferralBlock(analytics: analytics)
        case .rejections: SearchRejectionBlock(summary: analytics.rejectionSummary)
        case .checklist: SearchChecklistBlock(analytics: analytics)
        case .matches: SearchMatchBlock(analytics: analytics)
        }
    }
}

private struct SearchWaitingBlock: View {
    let extras: [SearchExtra]

    var body: some View {
        InsightsSection(title: "Still to come", spacing: DS.Spacing.ms) {
            Text("These show here once there is something in them for this period.")
                .typography(.footnote)
                .foregroundStyle(DS.Colors.ink2)
                .fixedSize(horizontal: false, vertical: true)
            #if os(macOS)
            HStack(alignment: .top, spacing: DS.Spacing.ml) {
                ForEach(extras) { extra in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(extra.title).typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink)
                        Text(extra.arrives).typography(.footnote).foregroundStyle(DS.Colors.ink2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            #else
            ForEach(extras) { extra in
                HStack(alignment: .firstTextBaseline) {
                    Text(extra.title).typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink)
                    Spacer(minLength: DS.Spacing.sm)
                    Text(extra.arrives).typography(.footnote).foregroundStyle(DS.Colors.ink2)
                }
            }
            #endif
        }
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
                DeferredSection { SearchPayBlock(analytics: analytics, page: page).insightsCard() }.macColumn(380)
            }
            let shown = SearchExtra.shown(in: analytics)
            ForEach(Array(stride(from: 0, to: shown.count, by: 2)), id: \.self) { start in
                MacCardRow {
                    ForEach(shown[start..<min(start + 2, shown.count)]) { extra in
                        DeferredSection { extra.block(analytics).insightsCard() }.macColumn()
                    }
                }
            }
            DeferredSection { SearchCycleBlock(cycle: analytics.activeCycle, openCycles: page.openCycles).insightsCard() }
            if !SearchExtra.waiting(in: analytics).isEmpty {
                DeferredSection { SearchWaitingBlock(extras: SearchExtra.waiting(in: analytics)).insightsCard() }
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
        if SearchFormat.showsRates(analytics) { rate } else { countLine }
    }

    private var countLine: some View {
        let sent = analytics.currentSnapshot.submittedApplications
        let replies = Int((analytics.currentSnapshot.responseRate * Double(sent)).rounded())
        return VStack(alignment: .leading, spacing: DS.Spacing.xs) {
            Text(sent == 0 ? "Nothing sent yet." : "\(sent) sent, " + (replies == 0 ? "no replies yet." : "\(replies) \(replies == 1 ? "reply" : "replies")."))
                .typography(.title)
                .foregroundStyle(DS.Colors.ink)
            Text("A reply rate shows once \(SearchFormat.enoughForRates) have gone out.")
                .typography(.body)
                .foregroundStyle(DS.Colors.ink2)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, DS.dense(DS.Spacing.sm, mac: 0))
        .accessibilityElement(children: .combine)
    }

    private var rate: some View {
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
            #endif
            if SearchFormat.showsRates(analytics) { rates }
        }
    }

    private var rates: some View {
        #if os(macOS)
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
        let counts = weeks.map { week in week.cells.reduce(0) { $0 + $1.count } }
        InsightsSection(title: "Sent each week", trailing: counts.last.map { "\($0) this week" }, spacing: DS.dense(DS.Spacing.ms, mac: 14)) {
            if weeks.isEmpty {
                InsightsNote(text: "Submitted applications are counted here week by week.")
            } else {
                let largest = max(counts.max() ?? 0, 1)
                HStack(alignment: .bottom, spacing: DS.dense(8, mac: 6)) {
                    ForEach(counts.indices, id: \.self) { index in
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(index == counts.count - 1 && counts[index] > 0 ? DS.Colors.ink : DS.Colors.line2)
                            .frame(maxWidth: .infinity)
                            .frame(height: counts[index] == 0 ? 3 : 12 + 88 * CGFloat(counts[index]) / CGFloat(largest))
                            .help("Week of \(weeks[index].start.formatted(.dateTime.day().month(.abbreviated))): \(counts[index])")
                    }
                }
                .frame(height: 100, alignment: .bottom)
                .accessibilityElement()
                .accessibilityLabel("Applications sent each week for the last \(counts.count) weeks: " + counts.map(String.init).joined(separator: ", "))
                HStack {
                    Text(weeks.first?.start.formatted(.dateTime.day().month(.abbreviated)) ?? "")
                    Spacer()
                    Text("This week")
                }
                .typography(.caption)
                .foregroundStyle(DS.Colors.ink3)
            }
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
            Button("Open weekly review", action: onOpen)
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
    let page: SearchPage

    private var pay: [DashboardPay] { analytics.postedPay }

    var body: some View {
        InsightsSection(title: "Pay", trailing: pay.isEmpty ? nil : (pay.count == 1 ? "1 job lists its pay" : "\(pay.count) jobs list theirs"), spacing: DS.Spacing.ms) {
            if pay.isEmpty && analytics.averageExpectedComp == nil && analytics.averageOfferedComp == nil {
                InsightsNote(text: "Add posted, expected or offered pay to applications to see pay here.")
            } else {
                if pay.count >= 5 {
                    PayLine(pay: pay, target: page.targetPay, currency: page.currency)
                } else if !pay.isEmpty {
                    PayRows(pay: pay, currency: page.currency)
                }
                average("You asked for, on average", analytics.averageExpectedComp)
                average("Offered, on average", analytics.averageOfferedComp)
                if let note = fxNote {
                    ApplicationStateLine(text: note, tone: .warning)
                }
            }
        }
    }

    private var fxNote: String? {
        if analytics.fxUsedFallback { return "Using cached exchange rates to convert to \(page.currency.rawValue)." }
        let missing = analytics.missingSalaryConversionCount
        if missing > 0 { return "\(missing) amount\(missing == 1 ? "" : "s") couldn't be converted to \(page.currency.rawValue)." }
        return nil
    }

    @ViewBuilder
    private func average(_ label: String, _ value: Double?) -> some View {
        if let value {
            HStack {
                Text(label).foregroundStyle(DS.Colors.ink2)
                Spacer(minLength: DS.Spacing.sm)
                Text(PayFormat.text(value, page.currency)).fontWeight(.semibold).monospacedDigit().foregroundStyle(DS.Colors.ink)
            }
            .typography(.body)
            .padding(.top, DS.Spacing.ms)
            .overlay(alignment: .top) { Hairline() }
            .accessibilityElement(children: .combine)
        }
    }
}

private enum PayFormat {
    static func text(_ value: Double, _ currency: Currency) -> String { currency.format(Int(value.rounded())) }

    /// To the nearest thousand, for a sentence.
    static func rounded(_ value: Double, _ currency: Currency) -> String {
        currency.format(value < 10_000 ? Int(value.rounded()) : Int((value / 1_000).rounded()) * 1_000)
    }

    static func color(_ status: ApplicationStatus) -> Color { DS.Stage(status)?.fill ?? DS.Colors.ink3 }
}

/// Five or more jobs: a dot each on one line, in the colour of its stage, with the pay you are after shaded.
private struct PayLine: View {
    let pay: [DashboardPay]
    let target: ClosedRange<Double>?
    let currency: Currency

    private var amounts: [Double] { pay.map(\.amount).sorted() }

    private var middleHalf: (low: Double, high: Double) {
        let values = amounts, half = values.count / 2
        func median(_ part: ArraySlice<Double>) -> Double {
            let list = Array(part), middle = list.count / 2
            return list.count.isMultiple(of: 2) ? (list[middle - 1] + list[middle]) / 2 : list[middle]
        }
        return (median(values.prefix(half)), median(values.suffix(half)))
    }

    private var stages: [(stage: DS.Stage, count: Int)] {
        DS.Stage.allCases.compactMap { stage in
            let count = pay.filter { DS.Stage($0.status) == stage }.count
            return count == 0 ? nil : (stage, count)
        }
    }

    var body: some View {
        let half = middleHalf
        let low = min(amounts.first ?? 0, target?.lowerBound ?? .infinity)
        let high = max(amounts.last ?? 1, target?.upperBound ?? 0)
        let span = max(high - low, 1)
        VStack(alignment: .leading, spacing: DS.Spacing.ms) {
            Text("Half of them pay between \(PayFormat.rounded(half.low, currency)) and \(PayFormat.rounded(half.high, currency)).")
                .typography(.title)
                .foregroundStyle(DS.Colors.ink)
                .fixedSize(horizontal: false, vertical: true)
            GeometryReader { proxy in
                let width = proxy.size.width - 12
                let x = { (value: Double) in 6 + width * (value - low) / span }
                ZStack(alignment: .topLeading) {
                    if let target {
                        let from = x(target.lowerBound), to = x(target.upperBound)
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(DS.Colors.inset)
                            .frame(width: max(to - from, 4), height: 62)
                            .overlay(alignment: .top) {
                                Text("Your target").typography(.caption).foregroundStyle(DS.Colors.ink3).fixedSize().padding(.top, 6)
                            }
                            .offset(x: from)
                    }
                    Capsule().fill(DS.Colors.line2).frame(height: 2).offset(y: 43)
                    ForEach(pay.reversed()) { job in
                        Circle()
                            .fill(PayFormat.color(job.status))
                            .stroke(DS.dense(DS.Colors.ground, mac: DS.Colors.surface), lineWidth: 2)
                            .frame(width: 12, height: 12)
                            .offset(x: x(job.amount) - 6, y: 38)
                            .help("\(job.company), \(PayFormat.text(job.amount, currency))")
                    }
                }
            }
            .frame(height: 62)
            HStack {
                Text(PayFormat.text(low, currency))
                Spacer()
                Text(PayFormat.text(high, currency))
            }
            .typography(.caption)
            .monospacedDigit()
            .foregroundStyle(DS.Colors.ink3)
            WrappingHStack(spacing: DS.Spacing.ms) {
                ForEach(stages, id: \.stage) { item in
                    HStack(spacing: 6) {
                        StageDot(stage: item.stage)
                        Text("\(item.stage.title) \(item.count)").typography(.footnote).foregroundStyle(DS.Colors.ink2)
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Pay for \(pay.count) jobs, from \(PayFormat.text(low, currency)) to \(PayFormat.text(high, currency)). Half of them pay between \(PayFormat.rounded(half.low, currency)) and \(PayFormat.rounded(half.high, currency)).")
    }
}

/// Up to four jobs: a row each, with a dot on a shared scale when there is more than one.
private struct PayRows: View {
    let pay: [DashboardPay]
    let currency: Currency

    var body: some View {
        let low = pay.map(\.amount).min() ?? 0, high = pay.map(\.amount).max() ?? 1
        let span = max(high - low, 1)
        VStack(spacing: 0) {
            ForEach(pay) { job in
                HStack(spacing: DS.Spacing.ms) {
                    Text(job.company).lineLimit(1).frame(width: DS.dense(96, mac: 110), alignment: .leading)
                    if pay.count > 1 {
                        GeometryReader { proxy in
                            Capsule().fill(DS.Colors.line2).frame(height: 2).offset(y: 5)
                            Circle().fill(PayFormat.color(job.status)).frame(width: 12, height: 12)
                                .offset(x: (proxy.size.width - 12) * (high == low ? 0.5 : (job.amount - low) / span))
                        }
                        .frame(height: 12)
                    } else {
                        Spacer(minLength: 0)
                    }
                    Text(PayFormat.text(job.amount, currency)).fontWeight(.semibold).monospacedDigit().fixedSize()
                }
                .typography(.body)
                .foregroundStyle(DS.Colors.ink)
                .frame(minHeight: DS.dense(44, mac: 36))
                .overlay(alignment: .top) { Hairline() }
                .accessibilityElement(children: .combine)
            }
        }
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
        InsightsSection(title: "Checklist", trailing: SearchFormat.percentText(checklist.completionRate)) {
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
                    Text(analytics.averageMatchScore.map { "Average match \(Int($0.rounded()))" } ?? "")
                        .typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink)
                    Text(staleText)
                        .typography(.footnote).foregroundStyle(DS.Colors.ink2)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var staleText: String {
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

    /// With fewer sent than this, a percentage misleads.
    static let enoughForRates = 10

    static func showsRates(_ analytics: DashboardAnalyticsResult) -> Bool {
        analytics.currentSnapshot.submittedApplications >= enoughForRates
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
