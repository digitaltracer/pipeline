import SwiftUI
import SwiftData
import PipelineKit

private typealias DS = DesignSystem

/// What a tab needs from the Insights screen around it.
struct InsightsPageContext {
    let scope: AnalyticsComparisonScope
    let openCycles: () -> Void
    let openTab: (InsightsTab) -> Void
}

/// Overview (the old Dashboard) and Weekly review (Weekly Digest) on one scrolling page.
struct InsightsView<Content: View>: View {
    @Binding var tab: InsightsTab
    @ViewBuilder let content: (InsightsTab, InsightsPageContext) -> Content

    @Query(filter: #Predicate<JobSearchCycle> { $0.isActive == true }) private var activeCycles: [JobSearchCycle]
    @State private var scope: AnalyticsComparisonScope = .thisWeek
    @State private var showingCycles = false
    @State private var openMenu: PeriodMenu?

    private enum PeriodMenu: Hashable { case period }

    private var context: InsightsPageContext {
        InsightsPageContext(
            scope: scope,
            openCycles: { showingCycles = true },
            openTab: { tab = $0 }
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Spacing.md) {
                DeferredSection { header }
                content(tab, context)
                    .frame(maxWidth: tab == .search ? .infinity : DS.dense(.infinity, mac: 760), alignment: .leading)
            }
            .padding(.horizontal, DS.dense(DS.Spacing.margin, mac: 28))
            .padding(.top, DS.dense(DS.Spacing.sm, mac: 26))
            .padding(.bottom, DS.dense(DS.Spacing.lg, mac: 28))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(DS.dense(DS.Colors.ground, mac: DS.Colors.surface).ignoresSafeArea())
        .popMenu($openMenu) { _ in
            AnalyticsComparisonScope.allCases.map { option in
                PopMenuItem(title: Self.periodTitle(option), isOn: scope == option) { scope = option }
            }
        }
        .sheet(isPresented: $showingCycles) {
            SearchCycleSheet()
        }
    }

    private var activeCycle: JobSearchCycle? { activeCycles.first }

    @ViewBuilder
    private var header: some View {
        #if os(macOS)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: DS.Spacing.ms) {
                macTitle
                Spacer(minLength: DS.Spacing.ms)
                macControls
            }
            VStack(alignment: .leading, spacing: DS.Spacing.ms) {
                macTitle
                macControls
            }
        }
        #else
        VStack(alignment: .leading, spacing: DS.Spacing.md) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(activeCycle?.name ?? "No active cycle")
                        .typography(.caption)
                        .foregroundStyle(DS.Colors.ink3)
                        .lineLimit(1)
                    Text("Insights")
                        .typography(.largeTitle)
                        .foregroundStyle(DS.Colors.ink)
                        .lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                }
                Spacer()
                if tab == .search { periodButton }
                IconButton(icon: .goal, label: "Cycles and goals") { showingCycles = true }
                    .accessibilityIdentifier("cycles-goals")
            }
            SegmentedControl(selection: $tab, options: InsightsTab.allCases.map { ($0, $0.title) })
        }
        #endif
    }

    private var periodButton: some View {
        PopMenuButton(title: Self.periodTitle(scope), label: "Period", isSet: true, isOpen: openMenu != nil) {
            openMenu = openMenu == nil ? .period : nil
        }
        .popMenuAnchor(PeriodMenu.period)
        .accessibilityIdentifier("insights-period")
    }

    static func periodTitle(_ scope: AnalyticsComparisonScope) -> String {
        switch scope {
        case .thisWeek: "This week"
        case .thisMonth: "This month"
        case .currentCycle: "This cycle"
        }
    }

    #if os(macOS)
    private var macTitle: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("Insights")
                .typography(.title)
                .foregroundStyle(DS.Colors.ink)
                .accessibilityAddTraits(.isHeader)
            Text(macCaption)
                .typography(.footnote)
                .foregroundStyle(DS.Colors.ink2)
                .lineLimit(1)
        }
        .fixedSize()
    }

    private var macCaption: String {
        guard let activeCycle else { return "No active cycle" }
        return "\(activeCycle.name), since \(activeCycle.startDate.formatted(.dateTime.day().month(.wide)))"
    }

    private var macControls: some View {
        HStack(spacing: DS.Spacing.ms) {
            if tab == .search { periodButton }
            SegmentedControl(selection: $tab, options: InsightsTab.allCases.map { ($0, $0.title) })
                .frame(width: 230)
            Button("Cycles and goals") { showingCycles = true }
                .buttonStyle(.quiet)
                .accessibilityIdentifier("cycles-goals")
        }
        .fixedSize()
    }
    #endif
}
