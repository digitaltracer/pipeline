import SwiftUI
import PipelineKit

private typealias DS = DesignSystem

/// The flow bar over the stage chips. Bar segments are the five stages; Archived and custom statuses are extra neutral chips.
struct PipelineFilters: View {
    let selection: PipelineFilter
    let counts: [PipelineFilter: Int]
    let extraStatuses: [ApplicationStatus]
    let onSelect: (PipelineFilter) -> Void

    private static let stageStatuses: [ApplicationStatus] = [.saved, .applied, .interviewing, .offered, .rejected]

    var body: some View {
        VStack(alignment: .leading, spacing: DS.dense(12, mac: 10)) {
            FlowBar(
                segments: Self.stageStatuses.compactMap { status in
                    DesignSystem.Stage(status).map { FlowBar.Segment(stage: $0, count: counts[.status(status)] ?? 0) }
                },
                selection: selection.status.flatMap(DesignSystem.Stage.init),
                onSelect: { stage in
                    let status = Self.stageStatuses.first { DesignSystem.Stage($0) == stage } ?? .saved
                    onSelect(selection == .status(status) ? .all : .status(status))
                }
            )
            .padding(.horizontal, DS.dense(DS.Spacing.margin, mac: 0))
            chips
        }
    }

    @ViewBuilder
    private var chips: some View {
        #if os(macOS)
        WrappingHStack(spacing: 6) { chipViews }
        #else
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: DS.Spacing.sm) { chipViews }
                .padding(.horizontal, DS.Spacing.margin)
        }
        #endif
    }

    @ViewBuilder
    private var chipViews: some View {
        chip(.all)
        ForEach(Self.stageStatuses, id: \.self) { chip(.status($0)) }
        ForEach(extraStatuses, id: \.self) { chip(.status($0)) }
    }

    private func chip(_ filter: PipelineFilter) -> some View {
        Chip(
            title: filter.title,
            count: counts[filter] ?? 0,
            stage: filter.status.flatMap(DesignSystem.Stage.init),
            isOn: filter == selection
        ) {
            onSelect(filter)
        }
        .accessibilityIdentifier("filter-\(filter.status?.rawValue ?? "All Applications")")
    }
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

/// The one-line state a row shows beside its rail: the next interview, a follow-up due, or when it moved.
struct PipelineRowSummary {
    let stage: DesignSystem.Stage?
    let reached: Int
    let label: String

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
                label = "\(name) on " + next.occurredAt.formatted(.dateTime.weekday(.abbreviated))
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
            }
        case .rejected:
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
