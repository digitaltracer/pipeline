import SwiftUI
import PipelineKit

private typealias DS = DesignSystem

extension ApplicationListViewModel.SortOrder {
    var title: String {
        switch self {
        case .updatedAt: return "Recently updated"
        case .createdAt: return "Recently added"
        case .companyName: return "Company name"
        case .appliedDate: return "Applied date"
        case .priority: return "Priority"
        case .matchScore: return "Match score"
        }
    }
}

extension ApplicationListViewModel.MatchScoreFilter {
    var title: String {
        switch self {
        case .all: return "All scores"
        case .high: return "80 and above"
        case .medium: return "60 to 79"
        case .low: return "Under 60"
        case .unscored: return "Not scored"
        case .stale: return "Out of date"
        }
    }

    /// The Mac menu's resting label.
    var menuTitle: String { self == .all ? "Any score" : title }
}

/// Which statuses appear under All; one always stays on. Moved here from Settings.
struct ShownUnderAll {
    let settingsViewModel: SettingsViewModel

    var statuses: [ApplicationStatus] { settingsViewModel.allApplicationsStatusOptions() }

    private var visibleCount: Int {
        statuses.filter { settingsViewModel.isStatusVisibleInAllApplications($0) }.count
    }

    func binding(for status: ApplicationStatus) -> Binding<Bool> {
        Binding(
            get: { settingsViewModel.isStatusVisibleInAllApplications(status) },
            set: { isVisible in
                if !isVisible && settingsViewModel.isStatusVisibleInAllApplications(status) && visibleCount <= 1 { return }
                settingsViewModel.setStatus(status, visibleInAllApplications: isVisible)
            }
        )
    }

    func showAll() {
        settingsViewModel.resetAllApplicationsVisibilityToDefault()
    }
}

#if os(iOS)
/// The iPhone sort-and-filter sheet: sort, match score, out-of-date scores and what All shows.
struct PipelineSortFilterSheet: View {
    @Bindable var listViewModel: ApplicationListViewModel
    @Bindable var settingsViewModel: SettingsViewModel
    let resultCount: Int
    let staleCount: Int
    let onRefreshStale: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    section("Sort by") { sortCard }
                    section("Match score") {
                        VStack(alignment: .leading, spacing: 14) {
                            scoreChips
                            if staleCount > 0 { refreshCard }
                        }
                    }
                    section("Shown under All") { ShownUnderAllCard(shown: ShownUnderAll(settingsViewModel: settingsViewModel)) }
                }
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.vertical, DS.Spacing.sm)
            }
            .background(DS.Colors.ground.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) {
                Button { dismiss() } label: {
                    Text("Show \(resultCount) application\(resultCount == 1 ? "" : "s")").frame(maxWidth: .infinity)
                }
                .buttonStyle(.ink)
                .controlSize(.large)
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.bottom, DS.Spacing.sm)
                .background(DS.Colors.ground)
            }
            .navigationTitle("Sort and filter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Reset") {
                        listViewModel.sortOrder = .updatedAt
                        listViewModel.matchScoreFilter = .all
                    }
                    .foregroundStyle(DS.Colors.ink2)
                    .accessibilityLabel("Reset sorting and filters")
                }
            }
        }
        .presentationDragIndicator(.visible)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            Text(title)
                .typography(.section)
                .foregroundStyle(DS.Colors.ink3)
                .padding(.horizontal, 4)
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private var sortCard: some View {
        VStack(spacing: 0) {
            ForEach(Array(ApplicationListViewModel.SortOrder.allCases.enumerated()), id: \.element) { index, order in
                if index > 0 { Hairline() }
                Button {
                    listViewModel.sortOrder = order
                } label: {
                    HStack {
                        Text(order.title)
                            .typography(.body)
                            .fontWeight(order == listViewModel.sortOrder ? .semibold : .regular)
                            .foregroundStyle(DS.Colors.ink)
                        Spacer()
                        if order == listViewModel.sortOrder {
                            Icon(.check, size: 16).foregroundStyle(DS.Colors.ink)
                        }
                    }
                    .padding(.vertical, 12)
                    .padding(.horizontal, DS.Spacing.md)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(order == listViewModel.sortOrder ? [.isSelected] : [])
            }
        }
        .appCard(cornerRadius: DS.Radius.card, shadow: true)
    }

    private var scoreChips: some View {
        FlexibleChips(spacing: 8) {
            ForEach(ApplicationListViewModel.MatchScoreFilter.allCases, id: \.self) { filter in
                Chip(title: filter.title, isOn: filter == listViewModel.matchScoreFilter) {
                    listViewModel.matchScoreFilter = filter
                }
            }
        }
    }

    private var refreshCard: some View {
        Button(action: onRefreshStale) {
            HStack(spacing: DS.Spacing.ms) {
                Icon(.ai).foregroundStyle(DS.Colors.ink)
                Text("Refresh \(staleCount) out-of-date score\(staleCount == 1 ? "" : "s")")
                    .typography(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(DS.Colors.ink)
                Spacer()
            }
            .padding(.vertical, 12)
            .padding(.horizontal, DS.Spacing.md)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .appCard(cornerRadius: DS.Radius.card, shadow: true)
    }
}

/// Chips that wrap onto more lines.
private struct FlexibleChips: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { y += rowHeight; x = 0; rowHeight = 0 }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxX, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX { y += rowHeight; x = bounds.minX; rowHeight = 0 }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

private struct ShownUnderAllCard: View {
    let shown: ShownUnderAll

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            VStack(spacing: 0) {
                ForEach(Array(shown.statuses.enumerated()), id: \.element) { index, status in
                    if index > 0 { Hairline() }
                    Toggle(isOn: shown.binding(for: status)) {
                        HStack(spacing: DS.Spacing.ms) {
                            if let stage = DS.Stage(status) {
                                StageDot(stage: stage)
                            } else {
                                Circle().fill(DS.Colors.line2).frame(width: 8, height: 8)
                            }
                            Text(status.displayName).typography(.body).foregroundStyle(DS.Colors.ink)
                        }
                    }
                    .toggleStyle(.inkSwitch)
                    .padding(.vertical, 9)
                    .padding(.horizontal, DS.Spacing.md)
                    .frame(minHeight: 50)
                    .accessibilityLabel("Show \(status.displayName) under All")
                }
            }
            .appCard(cornerRadius: DS.Radius.card, shadow: true)
            HStack {
                Text("At least one stays on.").typography(.caption).foregroundStyle(DS.Colors.ink3)
                Spacer()
                Button("Show all", action: shown.showAll)
                    .buttonStyle(.ghost)
                    .controlSize(.small)
                    .foregroundStyle(DS.Colors.ink2)
                    .accessibilityLabel("Show all statuses under All")
            }
            .padding(.horizontal, 4)
        }
    }
}
#endif

#if os(macOS)
/// The Mac's sort, score and Shown-under-All menus, styled as chips.
struct PipelineMacFilterMenus: View {
    @Bindable var listViewModel: ApplicationListViewModel
    @Bindable var settingsViewModel: SettingsViewModel

    var body: some View {
        HStack(spacing: DS.Spacing.sm) {
            Menu {
                Picker("Sort by", selection: $listViewModel.sortOrder) {
                    ForEach(ApplicationListViewModel.SortOrder.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                menuLabel(listViewModel.sortOrder.title)
            }
            .menuStyle(.button)
            .buttonStyle(ChipButtonStyle(isOn: false))
            .fixedSize()
            .accessibilityLabel("Sort by")

            Menu {
                Picker("Match score", selection: $listViewModel.matchScoreFilter) {
                    ForEach(ApplicationListViewModel.MatchScoreFilter.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                menuLabel(listViewModel.matchScoreFilter.menuTitle)
            }
            .menuStyle(.button)
            .buttonStyle(ChipButtonStyle(isOn: listViewModel.matchScoreFilter != .all))
            .fixedSize()
            .accessibilityLabel("Match score filter")

            Menu {
                let shown = ShownUnderAll(settingsViewModel: settingsViewModel)
                ForEach(shown.statuses, id: \.self) { status in
                    Toggle(status.displayName, isOn: shown.binding(for: status))
                }
                Divider()
                Button("Show all", action: shown.showAll)
            } label: {
                menuLabel("Shown under All")
            }
            .menuStyle(.button)
            .buttonStyle(ChipButtonStyle(isOn: false))
            .fixedSize()
            .help("Which statuses appear under All. At least one stays on.")
        }
    }

    private func menuLabel(_ title: String) -> some View {
        HStack(spacing: 4) {
            Text(title)
            Icon(.expand, size: 12)
        }
    }
}
#endif
