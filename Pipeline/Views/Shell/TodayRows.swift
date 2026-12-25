import SwiftUI
import PipelineKit

private typealias DS = DesignSystem

/// One Today row: tick to finish, a primary button, the rest in a menu.
struct TodayRow: View {
    let entry: TodayEntry
    var trailing: String?
    var trailingIsWarning = false
    let onAction: (TodayAction) -> Void
    @State private var isFinishing = false

    var body: some View {
        HStack(spacing: DS.Spacing.ms) {
            Button(action: finish) {
                CheckCircle(isOn: isFinishing).frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .padding(.leading, -10)
            .disabled(isFinishing)
            .accessibilityLabel(entry.checkLabel)
            .sensoryFeedback(.success, trigger: isFinishing) { _, new in new }

            Button { onAction(.open) } label: { TodayRowText(entry: entry, isFinishing: isFinishing) }
                .buttonStyle(.plain)
                .zoomSource(id: entry.application.id)

            #if os(macOS)
            if let trailing {
                Text(trailing)
                    .typography(.footnote)
                    .monospacedDigit()
                    .fontWeight(trailingIsWarning ? .semibold : .regular)
                    .foregroundStyle(trailingIsWarning ? DS.Colors.warning : DS.Colors.ink2)
                    .lineLimit(1)
            }
            if let score = entry.matchScore {
                MatchBar(score: score)
            }
            #endif

            // Tapping the row already opens the application.
            if entry.primaryAction != .open {
                Button { onAction(entry.primaryAction) } label: {
                    Text(entry.primaryAction.buttonTitle).frame(minWidth: DS.dense(0, mac: 52))
                }
                .buttonStyle(.quiet)
                .controlSize(.small)
            }

            TodayRowMenu(entry: entry, onAction: onAction)
        }
        .padding(.vertical, DS.dense(10, mac: 8))
        .padding(.horizontal, DS.Spacing.md)
        .frame(minHeight: 44)
    }

    /// The tick draws and the title strikes, then the row is acted on and closes up.
    private func finish() {
        isFinishing = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(650))
            onAction(entry.checkAction)
            isFinishing = false
        }
    }
}

private struct TodayRowText: View {
    let entry: TodayEntry
    var isFinishing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(entry.title)
                .typography(.body)
                .fontWeight(.semibold)
                .foregroundStyle(isFinishing ? DS.Colors.ink3 : DS.Colors.ink)
                .lineLimit(1)
                .drawnStrike(isFinishing)
            HStack(spacing: 6) {
                if let stage = entry.stage { StageDot(stage: stage) }
                Text(entry.subtitle)
                    .typography(.footnote)
                    .foregroundStyle(DS.Colors.ink2)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

struct TodayRowMenu: View {
    let entry: TodayEntry
    let onAction: (TodayAction) -> Void

    var body: some View {
        Menu {
            ForEach(entry.menuActions, id: \.self) { action in
                Button(role: action.isDestructive ? .destructive : nil) {
                    onAction(action)
                } label: {
                    Text(action.menuTitle)
                }
            }
        } label: {
            Icon(.more, size: 20)
                .foregroundStyle(DS.Colors.ink2)
                .frame(width: DS.dense(32, mac: 28), height: 44)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("More actions: \(entry.title)")
    }
}

/// Rows in a card, separated by hairlines.
struct TodayCard<Content: View>: View {
    var highlighted = false
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            content
        }
        .appCard(cornerRadius: DS.Radius.card, shadow: true)
        .overlay {
            if highlighted {
                RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
                    .stroke(DS.Colors.ink, lineWidth: 2)
            }
        }
    }
}

/// A list of rows with hairlines between them.
struct TodayRowList: View {
    let entries: [TodayEntry]
    var trailing: (TodayEntry) -> String? = { _ in nil }
    var trailingIsWarning = false
    let onAction: (TodayEntry, TodayAction) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
            if index > 0 { Hairline() }
            TodayRow(entry: entry, trailing: trailing(entry), trailingIsWarning: trailingIsWarning) { action in
                onAction(entry, action)
            }
            .transition(.opacity)
        }
        .animation(DS.Motion.standard(0.4, reduceMotion: reduceMotion), value: entries.map(\.id))
    }
}

/// The one-line summary: counts in ink, the rest in ink 3.
struct TodaySummary: View {
    let agenda: TodayAgenda

    var body: some View {
        sentence
            .typography(.title)
            .foregroundStyle(DS.Colors.ink3)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private var sentence: Text {
        if !agenda.query.isEmpty { return searchSentence }
        let count = agenda.doNow.count
        let overdue = agenda.overdue.count
        if count == 0 && overdue == 0, let first = agenda.interviews.first {
            let one = agenda.interviews.count == 1
            let noun = Text(one ? "One interview" : "\(Self.spelled(agenda.interviews.count).capitalizedFirst) interviews").foregroundColor(DS.Colors.ink)
            let when = Self.dayPhrase(first.activity.occurredAt)
            return noun + Text(one ? " is \(when)." : " are coming this week, the first \(when).")
        }
        if count == 0 && overdue > 0 {
            let late = Text(overdue == 1 ? "One thing" : "\(Self.spelled(overdue).capitalizedFirst) things").foregroundColor(DS.Colors.ink)
            return late + Text(overdue == 1 ? " is overdue" : " are overdue") + interviewsClause
        }
        let things = Text(count == 1 ? "One thing" : "\(Self.spelled(count).capitalizedFirst) things")
            .foregroundColor(DS.Colors.ink)
        let late = overdue == 0 ? "" : ", \(Self.spelled(overdue)) more \(overdue == 1 ? "is" : "are") overdue"
        return things + Text((count > 1 ? " need you today" : " needs you today") + late) + interviewsClause
    }

    private var searchSentence: Text {
        let count = agenda.doNow.count + agenda.overdue.count + agenda.soon.count + agenda.later.count
            + agenda.expired.count + agenda.interviews.count
        return Self.matches(count, query: agenda.query)
    }

    static func matches(_ count: Int, query: String) -> Text {
        let found = Text(count == 0 ? "Nothing" : count == 1 ? "One thing" : "\(spelled(count).capitalizedFirst) things")
            .foregroundColor(DS.Colors.ink)
        return found + Text((count > 1 ? " match" : " matches") + " “\(query)”.")
    }

    private var interviewsClause: Text {
        guard let first = agenda.interviews.first else { return Text(".") }
        let interviews = agenda.interviews.count
        let noun = Text(interviews == 1 ? "one interview" : "\(Self.spelled(interviews)) interviews")
            .foregroundColor(DS.Colors.ink)
        let when = Self.dayPhrase(first.activity.occurredAt)
        if interviews == 1 {
            return Text(", and ") + noun + Text(" is coming \(when).")
        }
        return Text(", and ") + noun + Text(" are coming this week, the first \(when).")
    }

    static func spelled(_ number: Int) -> String {
        guard number <= 10 else { return "\(number)" }
        let formatter = NumberFormatter()
        formatter.numberStyle = .spellOut
        return formatter.string(from: NSNumber(value: number)) ?? "\(number)"
    }

    static func dayPhrase(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "today at \(date.formatted(date: .omitted, time: .shortened))" }
        if calendar.isDateInTomorrow(date) { return "tomorrow" }
        return "on " + date.formatted(.dateTime.weekday(.wide))
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// This week: the next interview in full, the rest as rows.
struct TodayWeekCard: View {
    let interviews: [TodayInterview]
    let onOpenPrep: (JobApplication) -> Void
    let onOpenApplication: (JobApplication) -> Void

    var body: some View {
        TodayCard {
            if let first = interviews.first {
                TodayNextInterview(interview: first, onOpenPrep: onOpenPrep, onOpenApplication: onOpenApplication)
                ForEach(interviews.dropFirst()) { interview in
                    Hairline()
                    TodayInterviewRow(interview: interview) { onOpenApplication(interview.application) }
                }
            } else {
                Text("No interviews in the next seven days.")
                    .typography(.footnote)
                    .foregroundStyle(DS.Colors.ink2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(DS.Spacing.md)
            }
        }
    }
}

private struct TodayNextInterview: View {
    let interview: TodayInterview
    let onOpenPrep: (JobApplication) -> Void
    let onOpenApplication: (JobApplication) -> Void

    private var daysAhead: String {
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: Date()), to: calendar.startOfDay(for: interview.activity.occurredAt)).day ?? 0
        return switch days {
        case ...0: "today"
        case 1: "tomorrow"
        default: "in \(days) days"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                TodayDateTile(date: interview.activity.occurredAt, boxed: true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(interview.title).typography(.headline).foregroundStyle(DS.Colors.ink).lineLimit(1)
                    Text(interview.detail).typography(.footnote).foregroundStyle(DS.Colors.ink2).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(daysAhead)
                    .typography(.footnote)
                    .foregroundStyle(DS.Colors.ink2)
                    .fixedSize()
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: DS.Spacing.sm) {
                Button { onOpenPrep(interview.application) } label: {
                    Text("Open prep").frame(maxWidth: .infinity)
                }
                .buttonStyle(.ink)
                Button { onOpenApplication(interview.application) } label: {
                    Text("Application").frame(maxWidth: .infinity)
                }
                .buttonStyle(.quiet)
            }
        }
        .padding(DS.Spacing.md)
    }
}

private struct TodayInterviewRow: View {
    let interview: TodayInterview
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: DS.Spacing.ms) {
                TodayDateTile(date: interview.activity.occurredAt, boxed: false)
                VStack(alignment: .leading, spacing: 2) {
                    Text(interview.title).typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink).lineLimit(1)
                    Text(interview.detail).typography(.footnote).foregroundStyle(DS.Colors.ink2).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Icon(.forward, size: 16).foregroundStyle(DS.Colors.ink3)
            }
            .padding(.vertical, 14)
            .padding(.horizontal, DS.Spacing.md)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the application")
    }
}

struct TodayDateTile: View {
    let date: Date
    let boxed: Bool

    var body: some View {
        VStack(spacing: 0) {
            Text(date.formatted(.dateTime.weekday(.abbreviated)))
                .typography(.caption)
                .foregroundStyle(DS.Colors.ink3)
            Text(date.formatted(.dateTime.day()))
                .font(.system(size: boxed ? DS.dense(22, mac: 20) : DS.dense(17, mac: 15), weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(DS.Colors.ink)
        }
        .frame(width: DS.dense(52, mac: 48), height: boxed ? DS.dense(56, mac: 52) : nil)
        .background {
            if boxed {
                RoundedRectangle(cornerRadius: DS.dense(14, mac: 12), style: .continuous).fill(DS.Colors.inset)
            }
        }
    }
}
