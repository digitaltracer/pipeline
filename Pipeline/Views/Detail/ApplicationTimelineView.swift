import SwiftUI
import PipelineKit

struct ApplicationTimelineView: View {
    let activities: [ApplicationActivity]
    var onAddActivity: ((ApplicationActivityKind) -> Void)? = nil
    var onEditActivity: ((ApplicationActivity) -> Void)? = nil
    var onDeleteActivity: ((ApplicationActivity) -> Void)? = nil
    var onDebrief: ((ApplicationActivity) -> Void)? = nil
    var emptyTitle: String = "No activity yet"
    var emptyDescription: String = "Log interviews, calls, emails, texts, and notes to build a full timeline for this application. Status and follow-up changes will appear automatically."
    var title = "Timeline"

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .typography(.headline)
                    .foregroundStyle(DesignSystem.Colors.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if let onAddActivity {
                    Menu {
                        ForEach(ApplicationActivityKind.manualCases) { kind in
                            Button {
                                onAddActivity(kind)
                            } label: {
                                Label(kind.displayName, systemImage: kind.icon)
                            }
                        }
                    } label: {
                        Text("Add")
                    }
                    .menuStyle(.button)
                    .buttonStyle(.ghost)
                    .controlSize(.small)
                    .fixedSize()
                    .accessibilityLabel("Add activity")
                }
                Text("\(activities.count) entr\(activities.count == 1 ? "y" : "ies")")
                    .typography(.footnote)
                    .foregroundStyle(DesignSystem.Colors.ink3)
            }

            if activities.isEmpty {
                emptyState
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(activities.enumerated()), id: \.element.id) { index, activity in
                        ActivityRowView(
                            activity: activity,
                            isLast: index == activities.count - 1,
                            onEdit: onEditActivity.map { callback in { callback(activity) } },
                            onDelete: onDeleteActivity.map { callback in { callback(activity) } },
                            onDebrief: onDebrief.map { callback in { callback(activity) } }
                        )
                    }
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(emptyTitle)
                .typography(.body)
                .fontWeight(.semibold)
                .foregroundStyle(DesignSystem.Colors.ink)
            Text(emptyDescription)
                .typography(.footnote)
                .foregroundStyle(DesignSystem.Colors.ink2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One entry: an icon in a circle joined to the next by a line, then title, details and notes.
private struct ActivityRowView: View {
    let activity: ApplicationActivity
    let isLast: Bool
    var onEdit: (() -> Void)? = nil
    var onDelete: (() -> Void)? = nil
    var onDebrief: (() -> Void)? = nil

    @State private var showingDeleteConfirmation = false

    private var movedToStage: DesignSystem.Stage? {
        guard activity.kind == .statusChange, let status = activity.toStatus else { return nil }
        return DesignSystem.Stage(status)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 0) {
                marker
                if !isLast {
                    Rectangle().fill(DesignSystem.Colors.line2).frame(width: 1.5).frame(maxHeight: .infinity)
                }
            }
            .frame(width: 32)

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    title
                    Spacer(minLength: 8)
                    if hasActions { actionsMenu }
                }
                Text(meta)
                    .typography(.footnote)
                    .foregroundStyle(DesignSystem.Colors.ink2)
                if let summary = activity.summary, !summary.isEmpty, activity.kind != .statusChange {
                    Text(summary)
                        .typography(.footnote)
                        .foregroundStyle(DesignSystem.Colors.ink)
                        .lineLimit(activity.isSystemGenerated ? nil : 4)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if activity.kind == .interview { interviewLine }
            }
            .padding(.bottom, isLast ? 0 : 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contextMenu { menuItems }
        .confirmationDialog(
            "Delete activity",
            isPresented: $showingDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) { onDelete?() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Are you sure you want to delete this activity entry?")
        }
    }

    @ViewBuilder
    private var marker: some View {
        if let stage = movedToStage {
            Circle().fill(DesignSystem.Colors.inset).frame(width: 32, height: 32)
                .overlay(StageDot(stage: stage).scaleEffect(1.25))
        } else {
            Icon(activity.kind.appIcon, size: 18)
                .foregroundStyle(DesignSystem.Colors.ink)
                .frame(width: 32, height: 32)
                .background(DesignSystem.Colors.inset, in: Circle())
        }
    }

    @ViewBuilder
    private var title: some View {
        if let stage = movedToStage, let status = activity.toStatus {
            (Text("Moved to ").foregroundColor(DesignSystem.Colors.ink)
                + Text(status.displayName).foregroundColor(stage.text))
                .typography(.body)
                .fontWeight(.semibold)
        } else {
            Text(activity.title)
                .typography(.body)
                .fontWeight(.semibold)
                .foregroundStyle(DesignSystem.Colors.ink)
        }
    }

    private var meta: String {
        var parts = [activity.occurredAt.formatted(.dateTime.day().month(.abbreviated))]
        if let contact = activity.contact?.fullName, !contact.isEmpty { parts.append(contact) }
        if activity.kind == .interview, let stage = activity.interviewStage { parts.append(stage.shortName) }
        if let minutes = activity.scheduledDurationMinutes, minutes > 0 { parts.append("\(minutes) min") }
        if activity.kind == .statusChange, let from = activity.fromStatus { parts.append("from \(from.displayName)") }
        if activity.importOrigin != nil { parts.append("Via assistant") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var interviewLine: some View {
        HStack(spacing: 6) {
            if let rating = activity.rating, rating > 0 {
                Text("Rated \(rating) of 5").foregroundStyle(DesignSystem.Colors.ink2)
                Text("·").foregroundStyle(DesignSystem.Colors.ink3)
            }
            if activity.isScheduledInterview {
                Text("Scheduled").foregroundStyle(DesignSystem.Colors.ink2)
            } else if let onDebrief {
                Button(action: onDebrief) {
                    HStack(spacing: 2) {
                        Text(activity.hasDebrief ? "Debrief" : "Debrief pending")
                            .fontWeight(.semibold)
                            .foregroundStyle(activity.hasDebrief ? DesignSystem.Colors.ink : DesignSystem.Colors.warning)
                        Icon(.forward, size: 12).foregroundStyle(DesignSystem.Colors.ink3)
                    }
                    .frame(minHeight: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .typography(.footnote)
    }

    private var hasActions: Bool {
        !activity.isSystemGenerated && (onEdit != nil || onDelete != nil || (activity.kind == .interview && onDebrief != nil))
    }

    private var actionsMenu: some View {
        Menu { menuItems } label: {
            Icon(.more, size: 16).foregroundStyle(DesignSystem.Colors.ink3).frame(width: 32, height: 24).contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Actions for \(activity.title)")
    }

    @ViewBuilder
    private var menuItems: some View {
        if !activity.isSystemGenerated {
            if let onEdit {
                Button { onEdit() } label: { Label("Edit", systemImage: "pencil") }
            }
            if activity.kind == .interview, let onDebrief {
                Button { onDebrief() } label: {
                    Label(activity.hasDebrief ? "Edit Debrief" : "Debrief", systemImage: "square.and.pencil")
                }
            }
            if onDelete != nil {
                Button(role: .destructive) { showingDeleteConfirmation = true } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
        }
    }
}
