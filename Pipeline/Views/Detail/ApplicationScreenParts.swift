import SwiftUI
import PipelineKit

private typealias DS = DesignSystem

/// The application screen's five tabs.
enum ApplicationTab: String, CaseIterable, Identifiable {
    case overview, activity, match, people, docs

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "Overview"
        case .activity: return "Activity"
        case .match: return "Match"
        case .people: return "People"
        case .docs: return "Docs"
        }
    }
}

extension ApplicationActivityKind {
    var appIcon: AppIcon {
        switch self {
        case .interview: return .conversation
        case .email: return .email
        case .call: return .call
        case .text: return .message
        case .note: return .note
        case .statusChange: return .forward
        case .followUp: return .time
        }
    }
}

/// Every status the track's menu offers: the built-in ones, Archived, then custom statuses.
func applicationStatusOptions() -> [ApplicationStatus] {
    let defaults = ApplicationStatus.allCases.sorted { $0.sortOrder < $1.sortOrder }
    let customs = CustomValuesStore.customStatuses()
        .map { ApplicationStatus(rawValue: $0) }
        .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    var seen = Set<String>()
    return (defaults + customs).filter { seen.insert($0.rawValue.lowercased()).inserted }
}

// MARK: - Header

/// Role, company, place and pay under the large initial.
struct ApplicationTitleBlock: View {
    let application: JobApplication

    var body: some View {
        HStack(spacing: 14) {
            Avatar(name: application.companyName, size: .large)
            VStack(alignment: .leading, spacing: 2) {
                Text(application.role)
                    .font(.system(size: DS.dense(24, mac: 20), weight: .semibold))
                    .tracking(-0.4)
                    .foregroundStyle(DS.Colors.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(subtitle)
                    .typography(.footnote)
                    .foregroundStyle(DS.Colors.ink2)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var subtitle: String {
        [application.companyName, application.location, application.salaryRange ?? ""]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }
}

/// The full stage track, which opens the status menu, and the interview sub-stages under it.
struct ApplicationStageCard: View {
    let application: JobApplication
    let onStatusChange: (ApplicationStatus) -> Void
    let onInterviewStageChange: (InterviewStage?) -> Void

    private var stage: DS.Stage? { DS.Stage(application.status) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Menu {
                ForEach(applicationStatusOptions()) { status in
                    Button {
                        onStatusChange(status)
                    } label: {
                        if status == application.status {
                            Label(status.displayName, systemImage: "checkmark")
                        } else {
                            Text(status.displayName)
                        }
                    }
                }
            } label: {
                track
                    .padding(.vertical, DS.Spacing.md)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .accessibilityLabel("Stage: \(application.status.displayName)")
            .accessibilityHint("Changes the status")
            .accessibilityIdentifier("stage-track")

            if showsSubStages {
                Hairline()
                ApplicationSubStages(current: application.interviewStage, onChange: onInterviewStageChange)
                    .padding(.vertical, 14)
            }
        }
    }

    @ViewBuilder
    private var track: some View {
        if let stage {
            StageTrack(stage: stage, progress: subStageProgress, reached: rejectedReach)
        } else {
            HStack(spacing: DS.Spacing.sm) {
                Circle().fill(DS.Colors.line2).frame(width: 8, height: 8)
                Text(application.status.displayName)
                    .typography(.footnote)
                    .fontWeight(.semibold)
                    .foregroundStyle(DS.Colors.ink2)
                Spacer()
                Icon(.expand, size: 12).foregroundStyle(DS.Colors.ink3)
            }
        }
    }

    private var showsSubStages: Bool {
        application.status == .interviewing || (application.interviewStage != nil && application.status != .saved && application.status != .applied)
    }

    /// How far through interviewing, from the current sub-stage.
    private var subStageProgress: Double {
        guard application.status == .interviewing else { return 1 }
        let ordered = InterviewStage.orderedCases
        guard let current = application.interviewStage, let index = ordered.firstIndex(of: current) else { return 0.15 }
        return min(1, Double(index + 1) / Double(ordered.count))
    }

    private var rejectedReach: Int {
        guard application.status == .rejected else { return 0 }
        return PipelineRowSummary(application).reached
    }
}

/// Interview rounds: done ones ticked, the current one in colour, later ones quiet. Custom stages sit in the menu.
private struct ApplicationSubStages: View {
    let current: InterviewStage?
    let onChange: (InterviewStage?) -> Void

    private var stages: [InterviewStage] {
        var list = InterviewStage.orderedCases.filter { $0 != .offerExtended }
        if let current, !list.contains(current) { list.append(current) }
        return list
    }

    private var customStages: [InterviewStage] {
        CustomValuesStore.customInterviewStages().map { InterviewStage(rawValue: $0) }
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                ForEach(stages) { stage in
                    Button { onChange(stage) } label: { label(for: stage) }
                        .buttonStyle(.plain)
                        .frame(minHeight: 32)
                        .accessibilityAddTraits(stage == current ? [.isSelected] : [])
                }
                Menu {
                    ForEach(InterviewStage.orderedCases + customStages) { stage in
                        Button(stage.displayName) { onChange(stage) }
                    }
                    Divider()
                    Button("Clear stage") { onChange(nil) }
                } label: {
                    Icon(.more, size: 16).foregroundStyle(DS.Colors.ink3).frame(width: 32, height: 32)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .accessibilityLabel("All interview stages")
            }
        }
    }

    @ViewBuilder
    private func label(for stage: InterviewStage) -> some View {
        let order = stage.sortOrder
        let currentOrder = current?.sortOrder ?? -1
        HStack(spacing: 4) {
            if stage == current {
                StageDot(stage: .interview)
                Text(stage.shortName).foregroundStyle(DS.Stage.interview.text).fontWeight(.semibold)
            } else if order < currentOrder {
                Icon(.check, size: 12).foregroundStyle(DS.Colors.ink)
                Text(stage.shortName).foregroundStyle(DS.Colors.ink)
            } else {
                Text(stage.shortName).foregroundStyle(DS.Colors.ink3)
            }
        }
        .typography(.caption)
        .lineLimit(1)
    }
}

/// What comes next: the next interview, or the next follow-up.
struct ApplicationNext {
    let title: String
    let detail: String
    let isInterview: Bool

    init?(_ application: JobApplication, now: Date = Date()) {
        if application.status == .rejected || application.status == .archived { return nil }
        if let interview = application.sortedInterviewActivities
            .filter({ $0.occurredAt >= now })
            .min(by: { $0.occurredAt < $1.occurredAt }) {
            let name = interview.interviewStage?.displayName ?? "Interview"
            title = "\(name) on " + interview.occurredAt.formatted(.dateTime.weekday(.wide).hour().minute())
            var parts: [String] = []
            if let minutes = interview.scheduledDurationMinutes, minutes > 0 { parts.append("\(minutes) minutes") }
            if let contact = interview.contact?.fullName, !contact.isEmpty { parts.append("with \(contact)") }
            detail = parts.joined(separator: " ")
            isInterview = true
        } else if let step = application.activeFollowUpSteps.first {
            title = step.kind.displayName + " " + Self.day(step.dueDate)
            detail = step.kind.rationaleText
            isInterview = false
        } else if let date = application.nextFollowUpDate {
            title = "Follow up " + Self.day(date)
            detail = ""
            isInterview = false
        } else {
            return nil
        }
    }

    private static func day(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "today" }
        if calendar.isDateInTomorrow(date) { return "tomorrow" }
        return date < Date() ? "since " + date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
            : "on " + date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))
    }
}

/// The next interview or follow-up, with the screen's one filled button.
struct ApplicationNextPanel: View {
    let next: ApplicationNext
    let onInterviewPrep: () -> Void
    let onDraftFollowUp: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.md) {
            HStack(alignment: .top, spacing: DS.Spacing.ms) {
                Icon(next.isInterview ? .scheduled : .followUp, size: 22).foregroundStyle(DS.Colors.ink)
                VStack(alignment: .leading, spacing: 3) {
                    Text(next.title).typography(.headline).foregroundStyle(DS.Colors.ink)
                    if !next.detail.isEmpty {
                        Text(next.detail).typography(.footnote).foregroundStyle(DS.Colors.ink2)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { buttons }
                VStack(alignment: .leading, spacing: 6) { buttons }
            }
        }
        .padding(DS.dense(18, mac: 16))
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard(cornerRadius: DS.Radius.card, shadow: true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Next")
    }

    @ViewBuilder
    private var buttons: some View {
        if next.isInterview {
            Button("Interview prep", action: onInterviewPrep).buttonStyle(.ink)
            Button("Draft follow-up", action: onDraftFollowUp).buttonStyle(.ghost)
        } else {
            Button("Draft follow-up", action: onDraftFollowUp).buttonStyle(.ink)
        }
    }
}

// MARK: - Overview pieces

/// The facts that are known, two columns on iPhone and three on Mac, and one line that adds the rest.
struct ApplicationFactsGrid: View {
    let application: JobApplication
    let onAdd: () -> Void

    private var facts: [(String, String)] {
        func date(_ value: Date?) -> String? { value?.formatted(.dateTime.day().month(.abbreviated)) }
        let all: [(String, String?)] = [
            ("Location", application.location),
            ("Posted pay", application.salaryRange),
            ("Your target", application.expectedSalaryRange),
            ("Applied", date(application.appliedDate)),
            ("Next follow-up", date(application.nextFollowUpDate)),
            ("Priority", application.priority.displayName),
            ("Source", application.source.displayName),
            ("Platform", application.platform == .other ? nil : application.platform.displayName)
        ]
        return all.compactMap { label, value in
            let value = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return value.isEmpty ? nil : (label, value)
        }
    }

    /// "Add pay or the date you applied"
    private var addTitle: String? {
        let known = Set(facts.map(\.0))
        var missing: [String] = []
        if !known.contains("Location") { missing.append("a location") }
        if !known.contains("Posted pay") { missing.append("pay") }
        if !known.contains("Applied") { missing.append("the date you applied") }
        return missing.isEmpty ? nil : "Add " + missing.formatted(.list(type: .or))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            grid
            if let addTitle {
                Button(action: onAdd) {
                    HStack(spacing: DS.Spacing.sm) {
                        Icon(.add, size: 14)
                        Text(addTitle).lineLimit(1)
                    }
                    .typography(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(DS.Colors.ink2)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("add-facts")
                .interactiveHandCursor()
            }
        }
    }

    private var grid: some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: DS.Spacing.md, alignment: .top), count: DS.dense(2, mac: 3)),
            alignment: .leading,
            spacing: 0
        ) {
            ForEach(facts, id: \.0) { label, value in
                VStack(alignment: .leading, spacing: 2) {
                    Text(label).typography(.caption).foregroundStyle(DS.Colors.ink3)
                    Text(value).typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink).lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 12)
                .overlay(alignment: .bottom) { Hairline() }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// Section heading with an optional trailing note or action.
struct ApplicationSectionHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .typography(.headline)
                .foregroundStyle(DS.Colors.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            trailing
        }
        .padding(.top, DS.Spacing.sm)
    }
}

extension ApplicationSectionHeader where Trailing == EmptyView {
    init(title: String) {
        self.title = title
        self.trailing = EmptyView()
    }
}

/// The match ring with its four bars and the gaps, as on the Overview.
struct ApplicationMatchSummary: View {
    let assessment: JobMatchAssessment
    let onOpenMatch: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.ms) {
            ApplicationSectionHeader(title: "Match") {
                if let scoredAt = assessment.scoredAt {
                    Text("Scored " + scoredAt.formatted(.dateTime.day().month(.abbreviated)))
                        .typography(.footnote)
                        .foregroundStyle(DS.Colors.ink3)
                }
            }
            Button(action: onOpenMatch) {
                HStack(spacing: DS.Spacing.lg) {
                    MatchRing(score: assessment.overallScore ?? 0, size: .large)
                    VStack(spacing: 8) {
                        bar("Skills", assessment.skillsScore)
                        bar("Experience", assessment.experienceScore)
                        bar("Salary", assessment.salaryScore)
                        bar("Location", assessment.locationScore)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the Match tab")
            if !assessment.missingSkills.isEmpty {
                WrappingHStack(spacing: DS.Spacing.sm) {
                    Text("Missing").typography(.caption).foregroundStyle(DS.Colors.ink3).frame(minHeight: 34)
                    ForEach(assessment.missingSkills, id: \.self) { MissingChip(text: $0) }
                }
            }
        }
    }

    private func bar(_ title: String, _ value: Int?) -> some View {
        HStack(spacing: DS.Spacing.ms) {
            Text(title).typography(.footnote).foregroundStyle(DS.Colors.ink2).frame(width: 82, alignment: .leading)
            ProgressBar(value: Double(value ?? 0) / 100)
            Text(value.map(String.init) ?? "—")
                .typography(.footnote)
                .monospacedDigit()
                .foregroundStyle(DS.Colors.ink)
                .frame(width: 30, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The two most recent timeline entries.
struct ApplicationLatestActivity: View {
    let activities: [ApplicationActivity]
    let onOpenActivity: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.ms) {
            ApplicationSectionHeader(title: "Latest activity") {
                Button("\(activities.count) entr\(activities.count == 1 ? "y" : "ies")", action: onOpenActivity)
                    .buttonStyle(.plain)
                    .typography(.footnote)
                    .foregroundStyle(DS.Colors.ink3)
            }
            if activities.isEmpty {
                Text("Nothing logged yet. Log an interview, email, call or note from the bar below.")
                    .typography(.footnote)
                    .foregroundStyle(DS.Colors.ink2)
            } else {
                ForEach(activities.prefix(2)) { activity in
                    ApplicationActivityLine(activity: activity)
                }
            }
        }
    }
}

/// One timeline entry: icon in a circle, title, date line and notes.
struct ApplicationActivityLine: View {
    let activity: ApplicationActivity

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Icon(activity.kind.appIcon, size: 18)
                .foregroundStyle(DS.Colors.ink)
                .frame(width: 32, height: 32)
                .background(DS.Colors.inset, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(activity.title).typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink)
                Text(meta).typography(.footnote).foregroundStyle(DS.Colors.ink2)
                if let notes = activity.notes?.trimmingCharacters(in: .whitespacesAndNewlines), !notes.isEmpty {
                    Text(notes).typography(.footnote).foregroundStyle(DS.Colors.ink).lineLimit(3)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    private var meta: String {
        var parts = [activity.occurredAt.formatted(.dateTime.day().month(.abbreviated))]
        if let minutes = activity.scheduledDurationMinutes, minutes > 0 { parts.append("\(minutes) min") }
        if let rating = activity.rating, rating > 0 { parts.append("rated \(rating) of 5") }
        if let summary = activity.summary, !summary.isEmpty { parts.append(summary) }
        return parts.joined(separator: " · ")
    }
}

/// A card row that leads to another tab or sheet.
struct ApplicationLinkRow: View {
    let icon: AppIcon?
    let title: String
    let subtitle: String
    var trailingIcon: AppIcon = .forward
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            CardRow {
                if let icon { Icon(icon).foregroundStyle(DS.Colors.ink) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink)
                    Text(subtitle).typography(.footnote).foregroundStyle(DS.Colors.ink2).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Icon(trailingIcon, size: 16).foregroundStyle(DS.Colors.ink3)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .appCard(cornerRadius: DS.Radius.card, shadow: true)
    }
}
