import SwiftUI
import PipelineKit

private typealias DS = DesignSystem

// MARK: - Model

struct DatePreset: Identifiable {
    let title: String
    /// Start of the day it lands on.
    let day: Date
    /// "Now" also sets the time.
    var setsTime = false

    var id: String { title }
}

/// What the open picker shows and has picked so far.
@Observable
final class DatePanelModel {
    let kind: DateFieldKind
    let isOptional: Bool
    let minimumDay: Date?
    let calendar: Calendar
    let now: Date

    var day: Date?
    var hour: Int
    var minute: Int
    /// First day of the month on show.
    var month: Date
    var text = ""
    var highlight = 0

    /// The time of day a date-only pick keeps, so changing the day doesn't move a reminder's hour.
    private let keptTime: DateComponents

    init(date: Date?, kind: DateFieldKind, isOptional: Bool, minimumDate: Date?) {
        let calendar = Calendar.current
        let now = Date()
        let time = calendar.dateComponents([.hour, .minute, .second], from: date ?? now)
        self.kind = kind
        self.isOptional = isOptional
        self.calendar = calendar
        self.now = now
        minimumDay = minimumDate.map { calendar.startOfDay(for: $0) }
        keptTime = time
        day = date.map { calendar.startOfDay(for: $0) }
        hour = time.hour ?? 9
        minute = time.minute ?? 0
        month = Self.startOfMonth(date ?? now, calendar)
    }

    private static func startOfMonth(_ date: Date, _ calendar: Calendar) -> Date {
        calendar.date(from: calendar.dateComponents([.year, .month], from: date)) ?? date
    }

    var today: Date { calendar.startOfDay(for: now) }

    /// The picked day with its time, as the field stores it.
    var value: Date? {
        guard let day else { return nil }
        if kind.showsTime {
            return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)
        }
        return calendar.date(bySettingHour: keptTime.hour ?? 0, minute: keptTime.minute ?? 0, second: keptTime.second ?? 0, of: day)
    }

    // MARK: Shortcuts

    var presets: [DatePreset] {
        func after(_ component: Calendar.Component, _ count: Int) -> Date {
            calendar.date(byAdding: component, value: count, to: today) ?? today
        }
        let all: [DatePreset]
        switch kind {
        case .upcoming:
            all = [
                DatePreset(title: "Today", day: today),
                DatePreset(title: "Tomorrow", day: after(.day, 1)),
                DatePreset(title: "In 3 days", day: after(.day, 3)),
                DatePreset(title: "In a week", day: after(.day, 7)),
                DatePreset(title: "In 2 weeks", day: after(.day, 14)),
                DatePreset(title: "In a month", day: after(.month, 1)),
            ]
        case .past:
            all = [
                DatePreset(title: "Today", day: today),
                DatePreset(title: "Yesterday", day: after(.day, -1)),
                DatePreset(title: "2 days ago", day: after(.day, -2)),
                DatePreset(title: "A week ago", day: after(.day, -7)),
                DatePreset(title: "2 weeks ago", day: after(.day, -14)),
                DatePreset(title: "A month ago", day: after(.month, -1)),
            ]
        case .dateTime:
            let untilMonday = (2 - calendar.component(.weekday, from: today) + 7) % 7
            all = [
                DatePreset(title: "Now", day: today, setsTime: true),
                DatePreset(title: "Yesterday", day: after(.day, -1)),
                DatePreset(title: "Today", day: today),
                DatePreset(title: "Tomorrow", day: after(.day, 1)),
                DatePreset(title: "Next Monday", day: after(.day, untilMonday == 0 ? 7 : untilMonday)),
            ]
        }
        return all.filter { isAllowed($0.day) }
    }

    func isAllowed(_ day: Date) -> Bool {
        minimumDay.map { day >= $0 } ?? true
    }

    func isOn(_ preset: DatePreset) -> Bool {
        !preset.setsTime && preset.day == day
    }

    // MARK: Typing

    /// What the typed text could mean, most likely first.
    var matches: [DatePhraseParser.Match] {
        DatePhraseParser.matches(for: text, now: now, calendar: calendar, direction: kind.direction).filter { match in
            guard let day = match.day else { return kind.showsTime && match.hour != nil }
            return isAllowed(day)
        }
    }

    var highlightedMatch: DatePhraseParser.Match? {
        let all = matches
        return all.indices.contains(highlight) ? all[highlight] : all.first
    }

    /// The day the grid marks: the typed one while typing, else the picked one.
    var shownDay: Date? {
        text.isEmpty ? day : (highlightedMatch?.day ?? day)
    }

    func title(for match: DatePhraseParser.Match) -> String {
        let base = match.day ?? day ?? today
        guard kind.showsTime, let matchHour = match.hour,
              let withTime = calendar.date(bySettingHour: matchHour, minute: match.minute ?? 0, second: 0, of: base)
        else { return DateFieldFormat.title(base, now: now, calendar: calendar) }
        return DateFieldFormat.title(withTime, showsTime: true, now: now, calendar: calendar)
    }

    func caption(for match: DatePhraseParser.Match) -> String? {
        DatePhraseParser.relativeLabel(for: match.day ?? day ?? today, now: now, calendar: calendar)
    }

    // MARK: Picking

    func pick(_ newDay: Date) {
        day = newDay
        month = Self.startOfMonth(newDay, calendar)
    }

    func pick(_ preset: DatePreset) {
        pick(preset.day)
        if preset.setsTime {
            let parts = calendar.dateComponents([.hour, .minute], from: now)
            hour = parts.hour ?? hour
            minute = parts.minute ?? minute
        }
    }

    func pick(_ match: DatePhraseParser.Match) {
        pick(match.day ?? day ?? today)
        if kind.showsTime, let matchHour = match.hour {
            hour = matchHour
            minute = match.minute ?? 0
        }
        text = ""
    }

    func showMonth(of day: Date) {
        month = Self.startOfMonth(day, calendar)
    }

    func stepMonth(_ count: Int) {
        month = calendar.date(byAdding: .month, value: count, to: month) ?? month
    }

    /// Reads "1030", "3pm" or a bare hour typed into the time field.
    func setTime(from typed: String) -> Bool {
        let trimmed = typed.trimmingCharacters(in: .whitespaces)
        if let bare = Int(trimmed), (0...23).contains(bare), trimmed.count <= 2 {
            hour = bare
            minute = 0
            return true
        }
        guard let match = DatePhraseParser.matches(for: trimmed, now: now, calendar: calendar).first,
              let matchHour = match.hour
        else { return false }
        hour = matchHour
        minute = match.minute ?? 0
        return true
    }

    // MARK: Grid

    var weekdaySymbols: [String] {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let shift = calendar.firstWeekday - 1
        return Array(symbols[shift...] + symbols[..<shift])
    }

    /// Six weeks starting on the first weekday.
    var gridDays: [Date] {
        let lead = (calendar.component(.weekday, from: month) - calendar.firstWeekday + 7) % 7
        return (0..<42).compactMap { calendar.date(byAdding: .day, value: $0 - lead, to: month) }
    }

    /// How many of the six weeks hold a day of this month; the rest belong to the next one.
    var weeksInMonth: Int {
        let days = gridDays
        guard days.count == 42 else { return 6 }
        return calendar.isDate(days[35], equalTo: month, toGranularity: .month) ? 6 : 5
    }

    /// Every half hour of the day.
    var slots: [Int] { Array(stride(from: 0, to: 24 * 60, by: 30)) }

    var nearestSlot: Int { min((hour * 60 + minute + 15) / 30 * 30, 23 * 60 + 30) }
}

// MARK: - Month grid

struct DateMonthGrid: View {
    let model: DatePanelModel
    let onPick: (Date) -> Void

    private let cellHeight: CGFloat = DS.dense(44, mac: 30)
    private let dot: CGFloat = DS.dense(38, mac: 26)

    var body: some View {
        VStack(spacing: DS.dense(8, mac: 6)) {
            HStack(spacing: 2) {
                Text(model.month.formatted(.dateTime.month(.wide).year()))
                    .font(.system(size: DS.dense(17, mac: 13.5), weight: .semibold))
                    .foregroundStyle(DS.Colors.ink)
                Spacer(minLength: 0)
                stepButton(.back, "Previous month", -1)
                stepButton(.forward, "Next month", 1)
            }
            .padding(.leading, 6)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 2) {
                ForEach(Array(model.weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                    Text(symbol)
                        .font(.system(size: DS.dense(12, mac: 11), weight: .medium))
                        .foregroundStyle(DS.Colors.ink3)
                        .frame(maxWidth: .infinity, minHeight: 18)
                        .accessibilityHidden(true)
                }
                // The Mac panel keeps one height, so a spare sixth week holds its space; the sheet drops it.
                let shown = model.weeksInMonth * 7
                #if os(macOS)
                ForEach(Array(model.gridDays.enumerated()), id: \.element) { index, day in
                    if index < shown { dayCell(day) } else { dayCell(day).hidden() }
                }
                #else
                ForEach(model.gridDays.prefix(shown), id: \.self) { day in
                    dayCell(day)
                }
                #endif
            }
        }
    }

    private func stepButton(_ icon: AppIcon, _ label: String, _ count: Int) -> some View {
        let side: CGFloat = DS.dense(40, mac: 26)
        return Button { model.stepMonth(count) } label: {
            Icon(icon, size: DS.dense(15, mac: 13))
                .foregroundStyle(DS.Colors.ink2)
                .frame(width: side, height: side)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func dayCell(_ day: Date) -> some View {
        let isPicked = model.shownDay == day
        let isToday = day == model.today
        let inMonth = model.calendar.isDate(day, equalTo: model.month, toGranularity: .month)
        let isAllowed = model.isAllowed(day)
        let shape = RoundedRectangle(cornerRadius: DS.dense(19, mac: 8), style: .continuous)
        return Button { onPick(day) } label: {
            Text("\(model.calendar.component(.day, from: day))")
                .font(.system(size: DS.dense(16, mac: 12.5), weight: isPicked || isToday ? .semibold : .regular))
                .monospacedDigit()
                .foregroundStyle(isPicked ? DS.Colors.onInk : (inMonth ? DS.Colors.ink : DS.Colors.ink3))
                .frame(width: dot, height: dot)
                .background {
                    if isPicked {
                        shape.fill(DS.Colors.ink)
                    } else if isToday {
                        shape.strokeBorder(DS.Colors.line2, lineWidth: 1.5)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: cellHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isAllowed ? (inMonth || isPicked ? 1 : 0.55) : 0.3)
        .disabled(!isAllowed)
        .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }
}

// MARK: - Mac panel

#if os(macOS)
/// The picker in a popover: a typed field, shortcuts, the month, and a time column when the field has a time.
struct DatePanel: View {
    let title: String
    @State private var model: DatePanelModel
    let onChange: (Date?) -> Void
    let close: () -> Void
    @FocusState private var isTyping: Bool

    init(title: String, model: DatePanelModel, onChange: @escaping (Date?) -> Void, close: @escaping () -> Void) {
        self.title = title
        _model = State(initialValue: model)
        self.onChange = onChange
        self.close = close
    }

    var body: some View {
        VStack(spacing: 10) {
            typeField
            HStack(alignment: .top, spacing: 10) {
                list.frame(width: 198)
                Rectangle().fill(DS.Colors.line).frame(width: 1)
                DateMonthGrid(model: model) { day in
                    model.text = ""
                    model.pick(day)
                    commit()
                }
                .frame(width: 252)
                if model.kind.showsTime {
                    Rectangle().fill(DS.Colors.line).frame(width: 1)
                    DateTimeColumn(model: model) { onChange(model.value) }
                        .frame(width: 88)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            if model.kind.showsTime { footer }
        }
        .padding(10)
        .background(DS.Colors.surface.scaleEffect(1.5))
        .onAppear { isTyping = true }
        .onChange(of: model.text) { _, _ in
            model.highlight = 0
            if let day = model.highlightedMatch?.day { model.showMonth(of: day) }
        }
    }

    /// Date-only fields set the date and close; a field with a time stays open until Done.
    private func commit() {
        onChange(model.value)
        if !model.kind.showsTime { close() }
    }

    private var typeField: some View {
        HStack(spacing: 8) {
            TextField("", text: $model.text, prompt: Text(verbatim: model.kind.showsTime
                ? "Type a date or time: tomorrow 3pm, 30 dec 10:30"
                : "Type a date: fri, 30 dec, in 2 weeks").foregroundColor(DS.Colors.ink3))
                .textFieldStyle(.plain)
                .foregroundStyle(DS.Colors.ink)
                .focused($isTyping)
                .onSubmit(submit)
                .onKeyPress(.downArrow) { moveHighlight(1) }
                .onKeyPress(.upArrow) { moveHighlight(-1) }
                .accessibilityLabel("Type a date")
            if let match = model.highlightedMatch, !model.text.isEmpty {
                Text("sets \(model.title(for: match))").typography(.caption).foregroundStyle(DS.Colors.ink3)
                Text("return")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(DS.Colors.ink3)
                    .padding(.horizontal, 5)
                    .frame(height: 16)
                    .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(DS.Colors.line2, lineWidth: 1))
                    .accessibilityHidden(true)
            }
        }
        .typography(.body)
        .padding(.horizontal, 10)
        .frame(minHeight: 32)
        .background(DS.Colors.inset, in: RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous))
    }

    private func submit() {
        guard !model.text.isEmpty else { return close() }
        guard let match = model.highlightedMatch else { return }
        model.pick(match)
        commit()
    }

    private func moveHighlight(_ step: Int) -> KeyPress.Result {
        let count = model.matches.count
        guard count > 1 else { return .ignored }
        model.highlight = (model.highlight + step + count) % count
        if let day = model.highlightedMatch?.day { model.showMonth(of: day) }
        return .handled
    }

    @ViewBuilder
    private var list: some View {
        VStack(alignment: .leading, spacing: 1) {
            if model.text.isEmpty {
                ForEach(model.presets) { preset in
                    DatePanelRow(
                        title: preset.title,
                        trailing: preset.setsTime ? nil : DateFieldFormat.title(preset.day, now: model.now, calendar: model.calendar),
                        isOn: model.isOn(preset)
                    ) {
                        model.pick(preset)
                        commit()
                    }
                }
                if model.isOptional {
                    Rectangle().fill(DS.Colors.line).frame(height: 1).padding(.horizontal, 9).padding(.vertical, 5)
                    DatePanelRow(title: "No date", isOn: false) {
                        onChange(nil)
                        close()
                    }
                }
            } else if model.matches.isEmpty {
                Text("No date matches that. Try fri, 30 dec or in 2 weeks.")
                    .typography(.caption)
                    .foregroundStyle(DS.Colors.ink3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7)
            } else {
                ForEach(Array(model.matches.enumerated()), id: \.offset) { index, match in
                    DatePanelRow(title: model.title(for: match), caption: model.caption(for: match), isOn: index == model.highlight) {
                        model.pick(match)
                        commit()
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Text(model.value.map { $0.formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute()) } ?? "")
                .typography(.footnote)
                .foregroundStyle(DS.Colors.ink2)
            Spacer(minLength: 0)
            Button("Done", action: close)
                .buttonStyle(.ink)
                .controlSize(.small)
                .keyboardShortcut(.defaultAction)
        }
        .padding(.leading, 9)
        .padding(.top, 9)
        .overlay(alignment: .top) { Rectangle().fill(DS.Colors.line).frame(height: 1).padding(.horizontal, -10) }
    }
}

/// The time on its own, for a setting such as a reminder hour.
struct TimePanel: View {
    let title: String
    @State private var model: DatePanelModel
    let onChange: (Int, Int) -> Void
    let close: () -> Void

    init(title: String, model: DatePanelModel, onChange: @escaping (Int, Int) -> Void, close: @escaping () -> Void) {
        self.title = title
        _model = State(initialValue: model)
        self.onChange = onChange
        self.close = close
    }

    var body: some View {
        DateTimeColumn(model: model, showsLabel: false) { onChange(model.hour, model.minute) }
            .frame(width: 104, height: 248)
            .padding(10)
            .background(DS.Colors.surface.scaleEffect(1.5))
    }
}

/// A shortcut or a typed reading: one line, or two with a caption.
private struct DatePanelRow: View {
    let title: String
    var caption: String?
    var trailing: String?
    let isOn: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).typography(.body).fontWeight(isOn ? .semibold : .regular).foregroundStyle(DS.Colors.ink)
                    if let caption {
                        Text(caption).typography(.caption).foregroundStyle(DS.Colors.ink3)
                    }
                }
                Spacer(minLength: 0)
                if let trailing {
                    Text(trailing).typography(.caption).monospacedDigit().foregroundStyle(DS.Colors.ink3)
                }
            }
            .lineLimit(1)
            .padding(.horizontal, 9)
            .frame(minHeight: caption == nil ? 30 : 44)
            .background(isOn || isHovering ? DS.Colors.inset : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityIdentifier("date-preset-\(title)")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A typed time above every half hour of the day.
private struct DateTimeColumn: View {
    let model: DatePanelModel
    var showsLabel = true
    let onChange: () -> Void
    @State private var typed = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if showsLabel {
                Text("Time").typography(.caption).foregroundStyle(DS.Colors.ink3).frame(height: 26).padding(.leading, 2)
            }
            TextField("", text: $typed)
                .textFieldStyle(.plain)
                .multilineTextAlignment(.center)
                .font(.system(size: 13, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(DS.Colors.ink)
                .frame(height: 28)
                .background(DS.Colors.inset, in: RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous))
                .onSubmit {
                    if model.setTime(from: typed) { onChange() }
                    sync()
                }
                .accessibilityLabel("Time")

            // An overlay, so the list takes the height the month gives the panel instead of asking for all 48 rows.
            Color.clear.overlay {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 1) {
                            ForEach(model.slots, id: \.self) { slot in
                                slotButton(slot)
                            }
                        }
                    }
                    .onAppear { proxy.scrollTo(model.nearestSlot, anchor: .center) }
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .onAppear(perform: sync)
        .onChange(of: model.hour) { _, _ in sync() }
        .onChange(of: model.minute) { _, _ in sync() }
    }

    private func sync() {
        typed = DateFieldFormat.time(hour: model.hour, minute: model.minute, calendar: model.calendar)
    }

    private func slotButton(_ slot: Int) -> some View {
        let isOn = slot == model.hour * 60 + model.minute
        return Button {
            model.hour = slot / 60
            model.minute = slot % 60
            onChange()
        } label: {
            Text(DateFieldFormat.time(hour: slot / 60, minute: slot % 60, calendar: model.calendar))
                .font(.system(size: 12.5, weight: isOn ? .semibold : .regular))
                .monospacedDigit()
                .foregroundStyle(isOn ? DS.Colors.onInk : DS.Colors.ink)
                .frame(maxWidth: .infinity, minHeight: 26)
                .background(isOn ? DS.Colors.ink : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .id(slot)
    }
}
#endif

// MARK: - iPhone sheet

#if os(iOS)
private struct PanelHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private extension View {
    /// Sizes the sheet to its content and gives it the app's ground.
    func datePanelSheet(height: Binding<CGFloat>) -> some View {
        ScrollView {
            self
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.top, 22)
                .padding(.bottom, DS.Spacing.md)
                .background(GeometryReader { proxy in
                    Color.clear.preference(key: PanelHeightKey.self, value: proxy.size.height)
                })
        }
        .scrollBounceBehavior(.basedOnSize)
        .onPreferenceChange(PanelHeightKey.self) { height.wrappedValue = $0 }
        .presentationDetents([.height(max(height.wrappedValue, 240))])
        .presentationDragIndicator(.visible)
        .presentationBackground(DS.Colors.ground)
    }
}

/// The picker in a sheet: shortcut tiles, the month, and a time card when the field has a time.
struct DatePanel: View {
    let title: String
    @State private var model: DatePanelModel
    let onChange: (Date?) -> Void
    let close: () -> Void
    @State private var height: CGFloat = 0

    init(title: String, model: DatePanelModel, onChange: @escaping (Date?) -> Void, close: @escaping () -> Void) {
        self.title = title
        _model = State(initialValue: model)
        self.onChange = onChange
        self.close = close
    }

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                Text(title).typography(.headline).foregroundStyle(DS.Colors.ink).accessibilityAddTraits(.isHeader)
                if model.isOptional {
                    HStack {
                        Spacer()
                        Button("No date") {
                            onChange(nil)
                            close()
                        }
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(DS.Colors.ink2)
                    }
                }
            }
            .frame(minHeight: 44)

            let columns = model.kind.showsTime ? 4 : 3
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8) {
                ForEach(model.presets.prefix(model.kind.showsTime ? 4 : 6)) { preset in
                    tile(preset, compact: model.kind.showsTime)
                }
            }

            DateMonthGrid(model: model) { day in
                model.pick(day)
                commit()
            }
            .padding(.horizontal, 12)
            .padding(.top, 14)
            .padding(.bottom, 10)
            .appCard(cornerRadius: DS.Radius.card, shadow: true)

            if model.kind.showsTime {
                DateTimeCard(model: model)
                    .appCard(cornerRadius: DS.Radius.card, shadow: true)
                Button {
                    onChange(model.value)
                    close()
                } label: {
                    Text("Set to \(model.value.map { DateFieldFormat.title($0, showsTime: true) } ?? "")").frame(maxWidth: .infinity)
                }
                .buttonStyle(.ink)
                .controlSize(.large)
            } else {
                Text("Tap a day to set it.")
                    .typography(.caption)
                    .foregroundStyle(DS.Colors.ink3)
            }
        }
        .datePanelSheet(height: $height)
    }

    /// Date-only fields set the date and close; a field with a time waits for its button.
    private func commit() {
        guard !model.kind.showsTime else { return }
        onChange(model.value)
        close()
    }

    private func tile(_ preset: DatePreset, compact: Bool) -> some View {
        let isOn = model.isOn(preset)
        return Button {
            model.pick(preset)
            commit()
        } label: {
            VStack(spacing: 1) {
                Text(preset.title).font(.system(size: compact ? 13 : 14, weight: .semibold))
                Text(preset.setsTime
                    ? DateFieldFormat.time(hour: model.calendar.component(.hour, from: model.now), minute: model.calendar.component(.minute, from: model.now))
                    : DateFieldFormat.title(preset.day, now: model.now, calendar: model.calendar))
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .opacity(0.72)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .foregroundStyle(isOn ? DS.Colors.onInk : DS.Colors.ink)
            .frame(maxWidth: .infinity, minHeight: 58)
            .background(isOn ? DS.Colors.ink : DS.Colors.inset, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("date-preset-\(preset.title)")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// The time on its own, for a setting such as a reminder hour.
struct TimePanel: View {
    let title: String
    @State private var model: DatePanelModel
    let onChange: (Int, Int) -> Void
    let close: () -> Void
    @State private var height: CGFloat = 0

    init(title: String, model: DatePanelModel, onChange: @escaping (Int, Int) -> Void, close: @escaping () -> Void) {
        self.title = title
        _model = State(initialValue: model)
        self.onChange = onChange
        self.close = close
    }

    var body: some View {
        VStack(spacing: 14) {
            Text(title).typography(.headline).foregroundStyle(DS.Colors.ink).accessibilityAddTraits(.isHeader)
                .frame(minHeight: 44)
            DateTimeCard(model: model)
                .appCard(cornerRadius: DS.Radius.card, shadow: true)
            Button {
                onChange(model.hour, model.minute)
                close()
            } label: {
                Text("Set to \(DateFieldFormat.time(hour: model.hour, minute: model.minute))").frame(maxWidth: .infinity)
            }
            .buttonStyle(.ink)
            .controlSize(.large)
        }
        .datePanelSheet(height: $height)
    }
}

/// A typed time above a strip of half hours.
private struct DateTimeCard: View {
    let model: DatePanelModel
    @State private var typed = ""
    @FocusState private var isTyping: Bool

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: DS.Spacing.ms) {
                Text("Time").typography(.body).foregroundStyle(DS.Colors.ink)
                Spacer(minLength: 0)
                TextField("", text: $typed)
                    .textFieldStyle(.plain)
                    .multilineTextAlignment(.center)
                    .font(.system(size: 15, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(DS.Colors.ink)
                    .keyboardType(.numbersAndPunctuation)
                    .submitLabel(.done)
                    .focused($isTyping)
                    .frame(width: 104, height: 38)
                    .background(DS.Colors.inset, in: RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous))
                    .onSubmit(read)
                    .onChange(of: isTyping) { _, typing in
                        if !typing { read() }
                    }
                    .accessibilityLabel("Time")
            }
            .padding(.horizontal, DS.Spacing.md)

            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 8) {
                        ForEach(model.slots, id: \.self) { slot in
                            Button(DateFieldFormat.time(hour: slot / 60, minute: slot % 60, calendar: model.calendar)) {
                                model.hour = slot / 60
                                model.minute = slot % 60
                            }
                            .buttonStyle(ChipButtonStyle(isOn: slot == model.hour * 60 + model.minute))
                            .monospacedDigit()
                            .id(slot)
                        }
                    }
                    .padding(.horizontal, DS.Spacing.md)
                }
                .onAppear { proxy.scrollTo(model.nearestSlot, anchor: .center) }
            }
        }
        .padding(.top, 10)
        .padding(.bottom, 12)
        .onAppear(perform: sync)
        .onChange(of: model.hour) { _, _ in sync() }
        .onChange(of: model.minute) { _, _ in sync() }
    }

    private func read() {
        _ = model.setTime(from: typed)
        sync()
    }

    private func sync() {
        typed = DateFieldFormat.time(hour: model.hour, minute: model.minute, calendar: model.calendar)
    }
}
#endif
