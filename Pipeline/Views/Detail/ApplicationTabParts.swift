import SwiftUI

private typealias DS = DesignSystem

/// Small grey heading inside a section ("Matched", "Findings").
struct ApplicationSubheading: View {
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .typography(.section)
            .foregroundStyle(DS.Colors.ink3)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A chip that only shows a value; a tick says it is something you have.
struct ValueChip: View {
    let text: String
    var isTicked = false

    var body: some View {
        HStack(spacing: 6) {
            if isTicked { Icon(.check, size: 12).foregroundStyle(DS.Colors.ink3) }
            Text(text)
        }
        .modifier(ChipLook())
    }
}

/// A chip for something missing, with a plus when pressing it adds it.
struct MissingChip: View {
    let text: String
    var onAdd: (() -> Void)?
    @ScaledMetric(relativeTo: .footnote) private var scale: CGFloat = 1

    var body: some View {
        if let onAdd {
            Button(action: onAdd) { chip }
                .buttonStyle(.plain)
                .accessibilityLabel("\(text). Add evidence to your resume")
                .interactiveHandCursor()
        } else {
            chip
        }
    }

    private var chip: some View {
        HStack(spacing: 6) {
            if onAdd != nil { Icon(.add, size: 12) }
            Text(text)
        }
        .font(.system(size: DS.dense(13, mac: 12.5) * scale, weight: .semibold))
        .lineLimit(1)
        .foregroundStyle(DS.Colors.ink)
        .padding(.horizontal, DS.dense(13, mac: 10))
        .frame(minHeight: DS.dense(34, mac: 28) * scale)
        .overlay { Capsule().strokeBorder(DS.Colors.line2, lineWidth: 1.25) }
        .contentShape(Capsule())
    }
}

/// The chip look without a button, for menu labels and value chips.
struct ChipLook: ViewModifier {
    @ScaledMetric(relativeTo: .footnote) private var scale: CGFloat = 1

    func body(content: Content) -> some View {
        content
            .font(.system(size: DS.dense(13, mac: 12.5) * scale, weight: .semibold))
            .lineLimit(1)
            .foregroundStyle(DS.Colors.ink2)
            .padding(.horizontal, DS.dense(13, mac: 10))
            .frame(minHeight: DS.dense(34, mac: 28) * scale)
            .background(DS.Colors.inset, in: Capsule())
    }
}

/// A titled group of wrapping chips; nothing when empty.
struct ApplicationChipGroup: View {
    enum Kind { case have, missing }

    let title: String
    let values: [String]
    let kind: Kind
    var onTap: ((String) -> Void)?
    var note: String?

    var body: some View {
        if !values.isEmpty {
            VStack(alignment: .leading, spacing: DS.Spacing.sm) {
                ApplicationSubheading(title)
                WrappingHStack(spacing: DS.Spacing.sm) {
                    ForEach(values, id: \.self) { value in
                        switch kind {
                        case .have: ValueChip(text: value, isTicked: true)
                        case .missing: MissingChip(text: value, onAdd: onTap.map { tap in { tap(value) } })
                        }
                    }
                }
                if let note {
                    Text(note).typography(.caption).foregroundStyle(DS.Colors.ink3)
                }
            }
        }
    }
}

/// Label on the left, value on the right, hairline below.
struct ApplicationDefinitionRow: View {
    let label: String
    let value: String
    var showsDivider = true

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Spacing.ms) {
            Text(label)
                .typography(.footnote)
                .foregroundStyle(DS.Colors.ink2)
                .frame(width: DS.dense(96, mac: 110), alignment: .leading)
            Text(value)
                .typography(.body)
                .foregroundStyle(DS.Colors.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 11)
        .overlay(alignment: .bottom) { if showsDivider { Hairline() } }
        .accessibilityElement(children: .combine)
    }
}

/// A list of label and value rows with a hairline on top.
struct ApplicationDefinitionList: View {
    let rows: [(label: String, value: String)]

    var body: some View {
        if !rows.isEmpty {
            VStack(spacing: 0) {
                ForEach(rows.indices, id: \.self) { index in
                    ApplicationDefinitionRow(label: rows[index].label, value: rows[index].value, showsDivider: index < rows.count - 1)
                }
            }
            .overlay(alignment: .top) { Hairline() }
        }
    }
}

/// One finding: an outline icon, a bold line and its severity line.
struct ApplicationFindingRow: View {
    enum Level { case critical, warning, pass }

    let level: Level
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: DS.Spacing.ms) {
            Icon(icon)
                .foregroundStyle(level == .pass ? DS.Colors.ink3 : DS.Colors.ink)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink)
                Text(detail).typography(.footnote).foregroundStyle(DS.Colors.ink2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, DS.Spacing.ms)
        .accessibilityElement(children: .combine)
    }

    private var icon: AppIcon {
        switch level {
        case .critical: .failure
        case .warning: .warning
        case .pass: .success
        }
    }
}

/// A one-line state message: amber for a warning, red for a failure, grey otherwise.
struct ApplicationStateLine: View {
    enum Tone { case neutral, warning, failure }

    let text: String
    var tone: Tone = .neutral

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Spacing.sm) {
            Icon(tone == .neutral ? .info : (tone == .warning ? .warning : .failure), size: 16)
            Text(text).frame(maxWidth: .infinity, alignment: .leading)
        }
        .typography(.footnote)
        .foregroundStyle(color)
    }

    private var color: Color {
        switch tone {
        case .neutral: DS.Colors.ink2
        case .warning: DS.Colors.warning
        case .failure: DS.Colors.destructive
        }
    }
}

/// A chip that opens a menu, with a caret.
struct ChipMenu<Content: View>: View {
    let title: String
    var accessibilityLabel: String?
    @ViewBuilder let content: Content

    var body: some View {
        #if os(macOS)
        Menu { content } label: { label }
            .menuStyle(.button)
            .buttonStyle(ChipButtonStyle(isOn: false))
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(accessibilityLabel ?? title)
        #else
        Menu { content } label: { label.modifier(ChipLook()).contentShape(Capsule()) }
            .accessibilityLabel(accessibilityLabel ?? title)
        #endif
    }

    private var label: some View {
        HStack(spacing: 6) {
            Text(title)
            Icon(.expand, size: 12)
        }
    }
}
