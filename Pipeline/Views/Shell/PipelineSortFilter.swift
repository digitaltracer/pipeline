import SwiftUI
import PipelineKit

private typealias DS = DesignSystem

extension ApplicationListViewModel.SortOrder {
    var title: String {
        switch self {
        case .matchScore: return "Best match"
        case .updatedAt: return "Recently updated"
        case .createdAt: return "Recently added"
        case .companyName: return "Company name"
        case .appliedDate: return "Applied date"
        case .priority: return "Priority"
        case .role: return "Role"
        case .location: return "Place"
        case .stage: return "Stage"
        }
    }
}

extension ApplicationListViewModel.MatchScoreFilter {
    var title: String {
        switch self {
        case .all: return "Any score"
        case .high: return "80 and above"
        case .medium: return "60 to 79"
        case .low: return "Under 60"
        case .unscored: return "Not scored"
        case .stale: return "Out of date"
        }
    }

    /// The heading over this part of a list grouped by match.
    var bandTitle: String {
        switch self {
        case .high: return "Strong match"
        case .medium: return "Fair match"
        case .low: return "Weak match"
        case .all, .unscored, .stale: return "No current score"
        }
    }

    fileprivate var range: ClosedRange<Double> {
        switch self {
        case .all: return 0...1
        case .high: return 0.8...1
        case .medium: return 0.6...0.8
        case .low: return 0...0.6
        case .unscored, .stale: return 0...0
        }
    }
}

extension ApplicationListViewModel.Grouping {
    /// Reads on its own, as on the Mac's button and in the iPhone's menu.
    var title: String {
        switch self {
        case .none: return "No groups"
        case .match: return "By match"
        case .stage: return "By stage"
        case .company: return "By company"
        }
    }

    /// The row under the Mac's Group button.
    fileprivate var shortTitle: String {
        switch self {
        case .none: return "None"
        case .match: return "Match"
        case .stage: return "Stage"
        case .company: return "Company"
        }
    }
}

/// Which statuses appear under All; one always stays on.
struct ShownUnderAll {
    let settingsViewModel: SettingsViewModel

    var statuses: [ApplicationStatus] { settingsViewModel.allApplicationsStatusOptions() }

    var visibleCount: Int {
        statuses.filter { settingsViewModel.isStatusVisibleInAllApplications($0) }.count
    }

    func toggle(_ status: ApplicationStatus) {
        let isVisible = settingsViewModel.isStatusVisibleInAllApplications(status)
        if isVisible && visibleCount <= 1 { return }
        settingsViewModel.setStatus(status, visibleInAllApplications: !isVisible)
    }
}

/// The menus over the Pipeline list.
enum PipelineMenu: Hashable {
    /// The iPhone's one menu, which opens the others in place.
    case options
    case group
    case sort
    case score
    case stages
    /// Tabs that don't fit on the Mac, by how many are left out.
    case moreTabs(Int)
}

/// What each Pipeline menu lists.
struct PipelineMenus {
    let listViewModel: ApplicationListViewModel
    let settingsViewModel: SettingsViewModel
    let tabs: PipelineTabs.Model
    let scoreCounts: () -> [ApplicationListViewModel.MatchScoreFilter: Int]
    let staleCount: Int
    let onRefreshStale: () -> Void
    @Binding var open: PipelineMenu?

    private var shown: ShownUnderAll { ShownUnderAll(settingsViewModel: settingsViewModel) }

    func items(for menu: PipelineMenu) -> [PopMenuItem] {
        switch menu {
        case .options: options
        case .group: groupings(\.shortTitle)
        case .sort: back("Sort") + sorts
        case .score: DS.dense(back("Score"), mac: []) + scores
        case .stages: DS.dense(back("Stages in All"), mac: []) + stages
        case .moreTabs(let count): tabs.split(hiding: count).hidden.map(tab)
        }
    }

    private var options: [PopMenuItem] {
        groupings(\.title) + [
            PopMenuItem(title: "Sort", kind: .submenu, detail: listViewModel.sortOrder.title, startsGroup: true) { open = .sort },
            PopMenuItem(title: "Score", kind: .submenu, detail: listViewModel.matchScoreFilter.title) { open = .score },
            PopMenuItem(title: "Stages in All", kind: .submenu, detail: "\(shown.visibleCount)") { open = .stages }
        ]
    }

    private func back(_ title: String) -> [PopMenuItem] {
        [PopMenuItem(title: title, kind: .back) { open = .options }]
    }

    private func groupings(_ title: (ApplicationListViewModel.Grouping) -> String) -> [PopMenuItem] {
        ApplicationListViewModel.Grouping.allCases.map { grouping in
            PopMenuItem(title: title(grouping), isOn: listViewModel.grouping == grouping) { listViewModel.grouping = grouping }
        }
    }

    private var sorts: [PopMenuItem] {
        ApplicationListViewModel.SortOrder.menuOptions.map { order in
            PopMenuItem(title: order.title, isOn: listViewModel.sortOrder == order) { listViewModel.sortOrder = order }
        }
    }

    /// Not scored and Out of date appear only when there are any, or while chosen.
    private var scores: [PopMenuItem] {
        let counts = scoreCounts()
        let choices = ApplicationListViewModel.MatchScoreFilter.allCases.filter {
            ![.unscored, .stale].contains($0) || (counts[$0] ?? 0) > 0 || listViewModel.matchScoreFilter == $0
        }
        var items = choices.map { filter in
            PopMenuItem(
                title: filter.title, mark: .range(filter.range), detail: "\(counts[filter] ?? 0)",
                isOn: listViewModel.matchScoreFilter == filter
            ) { listViewModel.matchScoreFilter = filter }
        }
        if staleCount > 0 {
            items.append(PopMenuItem(
                title: "Refresh \(staleCount) out-of-date score\(staleCount == 1 ? "" : "s")", startsGroup: true, action: onRefreshStale
            ))
        }
        return items
    }

    private var stages: [PopMenuItem] {
        shown.statuses.map { status in
            PopMenuItem(
                title: status.displayName, kind: .toggle, mark: .dot(DS.Stage(status)?.fill ?? DS.Colors.line2),
                isOn: settingsViewModel.isStatusVisibleInAllApplications(status)
            ) { shown.toggle(status) }
        }
    }

    private func tab(_ filter: PipelineFilter) -> PopMenuItem {
        PopMenuItem(
            title: filter.title, mark: .dot(filter.status.flatMap(DS.Stage.init)?.fill ?? DS.Colors.line2),
            detail: "\(tabs.counts[filter] ?? 0)"
        ) { tabs.onSelect(filter) }
    }
}

/// Group and Score, at the end of the tab row. The board has columns of its own, so it shows only Score.
struct PipelineMenuButtons: View {
    @Bindable var listViewModel: ApplicationListViewModel
    @Binding var open: PipelineMenu?
    var showsGroup = true

    var body: some View {
        HStack(spacing: 2) {
            if showsGroup {
                PopMenuButton(
                    title: listViewModel.grouping == .none ? "Group" : listViewModel.grouping.title,
                    label: "Group",
                    isSet: listViewModel.grouping != .none,
                    isOpen: open == .group
                ) { open = .group }
                .popMenuAnchor(PipelineMenu.group)
            }
            PopMenuButton(
                title: listViewModel.matchScoreFilter == .all ? "Score" : listViewModel.matchScoreFilter.title,
                label: "Score",
                isSet: listViewModel.matchScoreFilter != .all,
                isOpen: open == .score,
                onClear: listViewModel.matchScoreFilter == .all ? nil : { listViewModel.matchScoreFilter = .all }
            ) { open = .score }
            .popMenuAnchor(PipelineMenu.score)
        }
    }
}
