import SwiftUI
import PipelineKit

private typealias DS = DesignSystem

/// What a date is for, which sets the shortcuts and how typed text is read.
enum DateFieldKind {
    /// Follow-ups, deadlines and due dates.
    case upcoming
    /// Things that already happened, such as the day you applied.
    case past
    /// A day and a time, such as an interview.
    case dateTime

    var showsTime: Bool { self == .dateTime }
    var direction: DatePhraseParser.Direction { self == .past ? .past : .upcoming }
}

enum DateFieldFormat {
    /// "Wed 9 Dec", with the year when it isn't this one and the time when asked.
    static func title(_ date: Date, showsTime: Bool = false, now: Date = Date(), calendar: Calendar = .current) -> String {
        var style = Date.FormatStyle.dateTime.weekday(.abbreviated).day().month(.abbreviated)
        if !calendar.isDate(date, equalTo: now, toGranularity: .year) { style = style.year() }
        if showsTime { style = style.hour().minute() }
        return date.formatted(style)
    }

    static func time(hour: Int, minute: Int, calendar: Calendar = .current) -> String {
        let date = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }
}

/// A date shown in words that opens the picker: a panel on Mac, a sheet on iPhone.
struct DateField: View {
    private let label: String
    @Binding private var date: Date?
    private let kind: DateFieldKind
    private let isOptional: Bool
    private let minimumDate: Date?
    private let prompt: String
    @State private var isOpen = false

    /// A date that may be empty; the picker offers "No date".
    init(_ label: String, date: Binding<Date?>, kind: DateFieldKind = .upcoming, minimumDate: Date? = nil, prompt: String = "Add date") {
        self.label = label
        _date = date
        self.kind = kind
        self.isOptional = true
        self.minimumDate = minimumDate
        self.prompt = prompt
    }

    /// A date that is always set.
    init(_ label: String, date: Binding<Date>, kind: DateFieldKind = .upcoming, minimumDate: Date? = nil) {
        self.label = label
        _date = Binding<Date?>(
            get: { date.wrappedValue },
            set: { if let value = $0 { date.wrappedValue = value } }
        )
        self.kind = kind
        self.isOptional = false
        self.minimumDate = minimumDate
        self.prompt = ""
    }

    private var canClear: Bool { isOptional && date != nil }

    var body: some View {
        HStack(spacing: 0) {
            Button { isOpen = true } label: {
                HStack(spacing: 7) {
                    Icon(.scheduled, size: 15).foregroundStyle(DS.Colors.ink3)
                    if let date {
                        Text(DateFieldFormat.title(date, showsTime: kind.showsTime)).foregroundStyle(DS.Colors.ink)
                        if !kind.showsTime, let hint = DatePhraseParser.relativeLabel(for: date) {
                            Text(hint).foregroundStyle(DS.Colors.ink3)
                        }
                    } else {
                        Text(prompt).foregroundStyle(DS.Colors.ink3)
                    }
                }
                .font(.system(size: DS.dense(15, mac: 13), weight: .medium))
                .lineLimit(1)
                .padding(.leading, DS.dense(12, mac: 9))
                .padding(.trailing, canClear ? 6 : DS.dense(14, mac: 11))
                .frame(minHeight: DS.dense(36, mac: 32))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .accessibilityValue(date.map { DateFieldFormat.title($0, showsTime: kind.showsTime) } ?? "No date")
            .accessibilityIdentifier("date-field-\(label)")

            if canClear {
                Button { date = nil } label: {
                    Icon(.close, size: 9)
                        .foregroundStyle(DS.Colors.ink2)
                        .frame(width: 16, height: 16)
                        .background(DS.Colors.line2, in: Circle())
                        .frame(width: DS.dense(34, mac: 24), height: DS.dense(36, mac: 32))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear \(label)")
            }
        }
        .dateFieldChrome(isOpen: isOpen)
        .interactiveHandCursor()
        #if os(macOS)
        .popover(isPresented: $isOpen, arrowEdge: .bottom) { panel }
        #else
        .sheet(isPresented: $isOpen) { panel }
        #endif
    }

    private var panel: some View {
        DatePanel(
            title: label,
            model: DatePanelModel(date: date, kind: kind, isOptional: isOptional, minimumDate: minimumDate),
            onChange: { date = $0 },
            close: { isOpen = false }
        )
    }
}

/// A time of day that opens the same slots and typed field the date picker uses.
struct TimeField: View {
    let label: String
    @Binding var hour: Int
    @Binding var minute: Int
    @State private var isOpen = false

    init(_ label: String, hour: Binding<Int>, minute: Binding<Int>) {
        self.label = label
        _hour = hour
        _minute = minute
    }

    var body: some View {
        Button { isOpen = true } label: {
            HStack(spacing: 7) {
                Icon(.time, size: 15).foregroundStyle(DS.Colors.ink3)
                Text(DateFieldFormat.time(hour: hour, minute: minute)).monospacedDigit().foregroundStyle(DS.Colors.ink)
            }
            .font(.system(size: DS.dense(15, mac: 13), weight: .medium))
            .padding(.leading, DS.dense(12, mac: 9))
            .padding(.trailing, DS.dense(14, mac: 11))
            .frame(minHeight: DS.dense(36, mac: 32))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(DateFieldFormat.time(hour: hour, minute: minute))
        .accessibilityIdentifier("time-field-\(label)")
        .dateFieldChrome(isOpen: isOpen)
        .interactiveHandCursor()
        #if os(macOS)
        .popover(isPresented: $isOpen, arrowEdge: .bottom) { panel }
        #else
        .sheet(isPresented: $isOpen) { panel }
        #endif
    }

    private var panel: some View {
        let start = Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date()
        return TimePanel(
            title: label,
            model: DatePanelModel(date: start, kind: .dateTime, isOptional: false, minimumDate: nil),
            onChange: { newHour, newMinute in
                hour = newHour
                minute = newMinute
            },
            close: { isOpen = false }
        )
    }
}

private extension View {
    /// The inset pill both fields sit on, ringed while its picker is open.
    func dateFieldChrome(isOpen: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: DS.dense(18, mac: DS.Radius.field), style: .continuous)
        return self
            .background(DS.Colors.inset, in: shape)
            .overlay { if isOpen { shape.strokeBorder(DS.Colors.line2, lineWidth: 1.5) } }
            .fixedSize()
    }
}
