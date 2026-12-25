import SwiftUI
import PipelineKit

private typealias DS = DesignSystem

enum TodaySuggestionAction {
    case open, addToToday, draftFollowUp, notNow
}

/// Today when nothing is due: one line, up to three things worth doing, then the dates ahead.
struct TodayQuietLayout: View {
    let agenda: TodayAgenda
    let hasApplications: Bool
    let suggestions: [QuietDaySuggestion]
    @Binding var searchText: String
    @Binding var showingSearch: Bool
    @Binding var showingExpired: Bool
    let onSuggestion: (QuietDaySuggestion, TodaySuggestionAction) -> Void
    let onAction: (TodayEntry, TodayAction) -> Void
    let onOpenPrep: (JobApplication) -> Void
    let onOpenApplication: (JobApplication) -> Void
    let onOpenThisWeek: () -> Void
    let onAddApplication: () -> Void
    let onOpenDiscover: () -> Void
    @FocusState private var isSearching: Bool

    private var isFiltering: Bool { !agenda.query.isEmpty }
    private var canSearch: Bool { isFiltering || !agenda.comingUp.isEmpty || !agenda.expired.isEmpty }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.dense(DS.Spacing.lg, mac: 28)) {
                header
                headline
                if !hasApplications {
                    startButtons
                } else {
                    if !isFiltering && !suggestions.isEmpty { worthDoing }
                    if !agenda.comingUp.isEmpty {
                        TodayComingUp(items: agenda.comingUp, onAction: onAction, onOpenPrep: onOpenPrep, onOpenApplication: onOpenApplication)
                    }
                    if !agenda.expired.isEmpty {
                        TodayExpired(entries: agenda.expired, isShown: $showingExpired, onAction: onAction)
                    }
                    if !isFiltering && suggestions.isEmpty && agenda.comingUp.isEmpty {
                        Button("Look in Discover", action: onOpenDiscover).buttonStyle(.quiet)
                    }
                    #if os(macOS)
                    if !isFiltering { lastWeek }
                    #endif
                }
            }
            .padding(.horizontal, DS.dense(DS.Spacing.margin, mac: 28))
            .padding(.top, DS.dense(DS.Spacing.sm, mac: 26))
            .padding(.bottom, DS.dense(DS.Spacing.lg, mac: 28))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(DS.dense(DS.Colors.ground, mac: DS.Colors.surface).ignoresSafeArea())
        // A Mac window puts the cursor in its first field.
        .onAppear { DispatchQueue.main.async { isSearching = false } }
    }

    private var header: some View {
        #if os(macOS)
        TodayMacHeader(searchText: $searchText, canSearch: canSearch).focused($isSearching)
        #else
        TodayPhoneHeader(searchText: $searchText, showingSearch: $showingSearch, canSearch: canSearch)
        #endif
    }

    private var headline: some View {
        sentence
            .typography(.title)
            .foregroundStyle(DS.Colors.ink3)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: DS.dense(.infinity, mac: 620), alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }

    private var sentence: Text {
        if isFiltering {
            return TodaySummary.matches(agenda.comingUp.count + agenda.expired.count, query: agenda.query)
        }
        if !hasApplications {
            return Text("No applications yet.").foregroundColor(DS.Colors.ink)
                + Text(" Add a job, and this page will tell you what to do each day.")
        }
        guard let next = agenda.comingUp.first else {
            return Text("You're clear today,").foregroundColor(DS.Colors.ink) + Text(" with nothing booked this week.")
        }
        return Text("You're clear today.").foregroundColor(DS.Colors.ink)
            + Text(" Next is \(next.application.companyName) \(Self.when(next.date)).")
    }

    private var startButtons: some View {
        HStack(spacing: DS.Spacing.sm) {
            Button("Add a job", action: onAddApplication).buttonStyle(.ink)
            Button("Look in Discover", action: onOpenDiscover).buttonStyle(.quiet)
        }
    }

    private var worthDoing: some View {
        VStack(alignment: .leading, spacing: DS.dense(10, mac: 14)) {
            TodayQuietTitle(title: "Worth doing next", note: DS.dense(nil, mac: "Picked from your pipeline"))
            #if os(macOS)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 250, maximum: 440), spacing: 14, alignment: .top)], alignment: .leading, spacing: 14) {
                ForEach(suggestions) { suggestion in
                    TodaySuggestionCard(suggestion: suggestion) { onSuggestion(suggestion, $0) }
                }
            }
            #else
            TodayCard {
                ForEach(Array(suggestions.enumerated()), id: \.element.id) { index, suggestion in
                    if index > 0 { Hairline() }
                    TodaySuggestionRow(suggestion: suggestion) { onSuggestion(suggestion, $0) }
                }
            }
            #endif
        }
    }

    private var lastWeek: some View {
        Button(action: onOpenThisWeek) {
            HStack(spacing: 4) {
                Text("Last week in review")
                Icon(.forward, size: 12)
            }
            .typography(.footnote)
            .foregroundStyle(DS.Colors.ink2)
            .frame(minHeight: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// A weekday within the week, a date after that.
    static func when(_ date: Date) -> String {
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: Date()), to: calendar.startOfDay(for: date)).day ?? 0
        if days < 7 { return TodaySummary.dayPhrase(date) }
        return "on " + date.formatted(.dateTime.day().month(.wide))
    }
}

private struct TodayQuietTitle: View {
    let title: String
    var note: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title)
                .typography(DS.dense(.section, mac: .headline))
                .foregroundStyle(DS.dense(DS.Colors.ink3, mac: DS.Colors.ink))
                .accessibilityAddTraits(.isHeader)
            if let note { Text(note).typography(.footnote).foregroundStyle(DS.Colors.ink2) }
        }
        .padding(.horizontal, DS.dense(4, mac: 0))
    }
}

// MARK: - Suggestions

private extension QuietDaySuggestion {
    var reason: String {
        switch kind {
        case .bestMatch: "Best match you've saved"
        case .longestSaved: "Saved the longest"
        case .goneQuiet: "Gone quiet"
        case .closingSoon: "Closing soon"
        }
    }

    var detail: String {
        switch kind {
        case .bestMatch, .longestSaved:
            return "Saved " + Self.ago(application.createdAt)
        case .goneQuiet(let since):
            return since == application.submittedAt ? "Applied \(Self.ago(since)), no reply" : "Last contact \(Self.ago(since))"
        case .closingSoon(let date):
            if Calendar.current.isDateInToday(date) { return "Closes today" }
            if Calendar.current.isDateInTomorrow(date) { return "Closes tomorrow" }
            return "Closes on " + date.formatted(.dateTime.day().month(.wide))
        }
    }

    var action: TodaySuggestionAction {
        if case .goneQuiet = kind { return .draftFollowUp }
        return .addToToday
    }

    var actionTitle: String { action == .draftFollowUp ? "Draft follow-up" : "Add to today" }

    private static func ago(_ date: Date) -> String {
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: Date())).day ?? 0
        return days <= 0 ? "today" : days == 1 ? "yesterday" : "\(days) days ago"
    }
}

/// Company, role and score; opens the application.
private struct TodaySuggestionHeading: View {
    let suggestion: QuietDaySuggestion
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: DS.Spacing.ms) {
                Avatar(name: suggestion.application.companyName)
                VStack(alignment: .leading, spacing: 1) {
                    Text(suggestion.application.companyName).typography(.headline).foregroundStyle(DS.Colors.ink).lineLimit(1)
                    Text(suggestion.application.role).typography(.footnote).foregroundStyle(DS.Colors.ink2).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let score = suggestion.matchScore { MatchRing(score: score) }
            }
            // As tall as a score circle, so cards without one line up.
            .frame(minHeight: DS.dense(44, mac: 42))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the application")
    }
}

private struct TodaySuggestionDetail: View {
    let suggestion: QuietDaySuggestion

    var body: some View {
        HStack(spacing: 7) {
            if let stage = DS.Stage(suggestion.application.status) { StageDot(stage: stage) }
            Text(suggestion.detail).typography(.footnote).foregroundStyle(DS.Colors.ink2).lineLimit(1)
        }
    }
}

private struct TodayNotNowButton: View {
    let company: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Icon(.close, size: DS.dense(16, mac: 11))
                .foregroundStyle(DS.Colors.ink3)
                .frame(width: DS.dense(44, mac: 28), height: DS.dense(44, mac: 28))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Not now: hide for a week")
        .accessibilityLabel("Not now: \(company)")
        .accessibilityHint("Hides this suggestion for a week")
    }
}

#if os(macOS)
private struct TodaySuggestionCard: View {
    let suggestion: QuietDaySuggestion
    let onAction: (TodaySuggestionAction) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(suggestion.reason).typography(.footnote).fontWeight(.semibold).foregroundStyle(DS.Colors.ink2)
                Spacer(minLength: 0)
                TodayNotNowButton(company: suggestion.application.companyName) { onAction(.notNow) }
                    .padding(.trailing, -7)
            }
            .frame(height: 20)
            TodaySuggestionHeading(suggestion: suggestion) { onAction(.open) }
            TodaySuggestionDetail(suggestion: suggestion)
            Button { onAction(suggestion.action) } label: {
                Text(suggestion.actionTitle).frame(maxWidth: .infinity)
            }
            .buttonStyle(.quiet)
        }
        .padding(DS.Spacing.md)
        .appCard(cornerRadius: DS.Radius.card, shadow: false)
    }
}
#else
private struct TodaySuggestionRow: View {
    let suggestion: QuietDaySuggestion
    let onAction: (TodaySuggestionAction) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.ms) {
            HStack(spacing: 0) {
                TodaySuggestionHeading(suggestion: suggestion) { onAction(.open) }
                TodayNotNowButton(company: suggestion.application.companyName) { onAction(.notNow) }
                    .padding(.trailing, -14)
            }
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(suggestion.reason).typography(.footnote).fontWeight(.semibold).foregroundStyle(DS.Colors.ink)
                    TodaySuggestionDetail(suggestion: suggestion)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button(suggestion.actionTitle) { onAction(suggestion.action) }
                    .buttonStyle(.quiet)
                    .controlSize(.small)
                    .fixedSize()
            }
        }
        .padding(.vertical, 14)
        .padding(.horizontal, DS.Spacing.md)
    }
}
#endif

// MARK: - Coming up

private struct TodayComingUp: View {
    let items: [TodayUpcoming]
    let onAction: (TodayEntry, TodayAction) -> Void
    let onOpenPrep: (JobApplication) -> Void
    let onOpenApplication: (JobApplication) -> Void
    @State private var showsAll = false

    private static let limit = 5

    var body: some View {
        VStack(alignment: .leading, spacing: DS.dense(10, mac: 14)) {
            TodayQuietTitle(title: "Coming up")
            TodayCard {
                ForEach(Array((showsAll ? items : Array(items.prefix(Self.limit))).enumerated()), id: \.element.id) { index, item in
                    if index > 0 { Hairline() }
                    row(item)
                }
                if !showsAll && items.count > Self.limit {
                    Hairline()
                    Button { showsAll = true } label: {
                        Text("Show \(items.count - Self.limit) more")
                            .typography(.footnote)
                            .foregroundStyle(DS.Colors.ink2)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func row(_ item: TodayUpcoming) -> some View {
        HStack(spacing: DS.Spacing.ms) {
            Button { onOpenApplication(item.application) } label: {
                HStack(spacing: DS.Spacing.ms) {
                    TodayDateTile(date: item.date, boxed: false)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title(item)).typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink).lineLimit(1)
                        HStack(spacing: 7) {
                            if let stage = DS.Stage(item.application.status) { StageDot(stage: stage) }
                            Text(subtitle(item)).typography(.footnote).foregroundStyle(DS.Colors.ink2).lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Opens the application")
            switch item {
            case .interview(let interview):
                Button("Open prep") { onOpenPrep(interview.application) }
                    .buttonStyle(.quiet)
                    .controlSize(.small)
                    .fixedSize()
            case .entry(let entry, _):
                TodayRowMenu(entry: entry) { onAction(entry, $0) }
            }
        }
        .padding(.vertical, DS.dense(12, mac: 10))
        .padding(.horizontal, DS.Spacing.md)
    }

    private func title(_ item: TodayUpcoming) -> String {
        switch item {
        case .entry(let entry, _): entry.title
        case .interview(let interview): DS.dense(interview.title, mac: "\(interview.title) with \(interview.application.companyName)")
        }
    }

    private func subtitle(_ item: TodayUpcoming) -> String {
        switch item {
        case .entry(let entry, _):
            return entry.subtitle
        case .interview(let interview):
            #if os(iOS)
            return interview.detail
            #else
            var parts = [interview.application.role, interview.activity.occurredAt.formatted(date: .omitted, time: .shortened)]
            if let minutes = interview.activity.scheduledDurationMinutes, minutes > 0 { parts.append("\(minutes) min") }
            return parts.joined(separator: " · ")
            #endif
        }
    }
}
