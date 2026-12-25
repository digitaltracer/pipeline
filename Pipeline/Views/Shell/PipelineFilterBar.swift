import SwiftUI
import PipelineKit

private typealias DS = DesignSystem

/// The stage tabs over the list. Stages with nothing in them are quiet; on the Mac, tabs that don't fit move under More.
struct PipelineTabs: View {
    struct Model {
        let selection: PipelineFilter
        let counts: [PipelineFilter: Int]
        let extraStatuses: [ApplicationStatus]
        let onSelect: (PipelineFilter) -> Void

        private static let stageStatuses: [ApplicationStatus] = [.saved, .applied, .interviewing, .offered, .rejected]

        var all: [PipelineFilter] { [.all] + (Self.stageStatuses + extraStatuses).map { .status($0) } }

        /// Leaves the last `count` tabs out, but never the selected one.
        func split(hiding count: Int) -> (shown: [PipelineFilter], hidden: [PipelineFilter]) {
            var shown = Array(all.dropLast(count))
            if !shown.contains(selection), !shown.isEmpty { shown[shown.count - 1] = selection }
            return (shown, all.filter { !shown.contains($0) })
        }
    }

    let model: Model
    @Binding var open: PipelineMenu?

    var body: some View {
        #if os(macOS)
        ViewThatFits(in: .horizontal) {
            ForEach(0..<(model.all.count - 1), id: \.self) { row(hiding: $0) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        #else
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 22) { ForEach(model.all, id: \.self) { tab($0) } }
                .padding(.horizontal, DS.Spacing.margin)
        }
        .overlay(alignment: .bottom) { Hairline() }
        #endif
    }

    #if os(macOS)
    private func row(hiding count: Int) -> some View {
        let tabs = model.split(hiding: count)
        return HStack(spacing: 22) {
            ForEach(tabs.shown, id: \.self) { tab($0) }
            if !tabs.hidden.isEmpty {
                PopMenuButton(title: "More", label: "More stages", isOpen: open == .moreTabs(count)) { open = .moreTabs(count) }
                    .popMenuAnchor(PipelineMenu.moreTabs(count))
                    .padding(.leading, -10)
            }
        }
    }
    #endif

    private func tab(_ filter: PipelineFilter) -> some View {
        let count = model.counts[filter] ?? 0
        let isOn = filter == model.selection
        let isEmpty = count == 0 && filter != .all
        return HStack(spacing: 2) {
            Button { model.onSelect(filter) } label: {
                HStack(spacing: 7) {
                    if !isEmpty, let stage = filter.status.flatMap(DesignSystem.Stage.init) { StageDot(stage: stage) }
                    Text(filter.title)
                        .fontWeight(isOn ? .semibold : isEmpty ? .regular : .medium)
                        .foregroundStyle(isOn ? DS.Colors.ink : isEmpty ? DS.Colors.ink3 : DS.Colors.ink2)
                    if !isEmpty { Text("\(count)").monospacedDigit().foregroundStyle(DS.Colors.ink3) }
                }
                .typography(.body)
                .frame(height: DS.dense(44, mac: 40))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isOn ? .isSelected : [])
            .accessibilityIdentifier("filter-\(filter.status?.rawValue ?? "All Applications")")
            #if os(macOS)
            if filter == .all, isOn { stagesButton }
            #endif
        }
        .fixedSize()
        .overlay(alignment: .bottom) {
            if isOn { Capsule().fill(DS.Colors.ink).frame(height: 2) }
        }
    }

    #if os(macOS)
    private var stagesButton: some View {
        Button { open = .stages } label: {
            Icon(.expand, size: 11)
                .foregroundStyle(open == .stages ? DS.Colors.ink : DS.Colors.ink2)
                .frame(width: 18, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Stages in All")
        .help("Choose which stages All shows")
        .popMenuAnchor(PipelineMenu.stages)
    }
    #endif
}

/// Lays chips out in rows that wrap.
struct WrappingHStack: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                y += rowHeight + spacing
                x = 0
                rowHeight = 0
            }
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
            if x > bounds.minX, x + size.width > bounds.maxX {
                y += rowHeight + spacing
                x = bounds.minX
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// The one-line state a row shows for its stage: the next interview, a follow-up due, or when it moved.
struct PipelineRowSummary {
    let stage: DesignSystem.Stage?
    let reached: Int
    let label: String
    /// For the Mac table: no date saved, which has its own column, and short enough to keep an interview's day in view.
    var shortLabel: String { short ?? label }
    private var short: String?

    @MainActor
    init(_ application: JobApplication, now: Date = Date()) {
        let stage = DesignSystem.Stage(application.status)
        self.stage = stage
        let calendar = Calendar.current
        let relative = RelativeDateTimeFormatter()
        relative.dateTimeStyle = .named
        relative.unitsStyle = .full
        func ago(_ date: Date) -> String { relative.localizedString(for: date, relativeTo: now) }
        let interviews = application.sortedInterviewActivities

        switch application.status {
        case .interviewing:
            reached = 3
            if let next = interviews.filter({ $0.occurredAt >= now }).min(by: { $0.occurredAt < $1.occurredAt }) {
                let name = next.interviewStage?.displayName ?? "Interview"
                let day = next.occurredAt.formatted(.dateTime.weekday(.abbreviated))
                label = "\(name) on \(day)"
                if label.count > 20 { short = "Interview on \(day)" }
            } else {
                label = application.interviewStage?.displayName ?? "Interviewing"
            }
        case .offered:
            reached = 4
            label = "Offer"
        case .applied:
            reached = 2
            if let followUp = application.nextFollowUpDate, calendar.startOfDay(for: followUp) <= calendar.startOfDay(for: now) {
                label = calendar.isDateInToday(followUp) ? "Follow up today" : "Follow-up overdue"
            } else if let applied = application.appliedDate {
                label = "Applied " + ago(applied)
            } else {
                label = "Applied"
            }
        case .saved:
            reached = 1
            if application.needsDetails {
                label = WaitingJobs.shared.reading[application.id] == nil ? "Needs details" : "Not read yet"
            } else if let deadline = application.applicationDeadline, deadline >= now {
                label = "Apply by " + deadline.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
            } else {
                label = "Saved " + ago(application.createdAt)
                short = "Saved"
            }
        case .rejected:
            short = "Rejected"
            if !interviews.isEmpty {
                reached = 3
                label = "Rejected after interviews"
            } else if application.appliedDate != nil {
                reached = 2
                label = "Rejected after applying"
            } else {
                reached = 1
                label = "Rejected"
            }
        case .archived, .custom:
            reached = 0
            label = application.status.displayName
        }
    }
}
