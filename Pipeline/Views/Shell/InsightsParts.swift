import SwiftUI

private typealias DS = DesignSystem

/// Builds its content in its own body call; long Insights pages built inline in one body overflow a real iPhone's stack.
struct DeferredSection<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
    }
}

/// Section heading with an optional caption on the right.
struct InsightsHeading: View {
    let title: String
    var trailing: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Spacing.sm) {
            Text(title)
                .typography(.headline)
                .foregroundStyle(DS.Colors.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: DS.Spacing.sm)
            if let trailing {
                Text(trailing)
                    .typography(.caption)
                    .foregroundStyle(DS.Colors.ink3)
                    .monospacedDigit()
            }
        }
    }
}

/// A titled section on the page.
struct InsightsSection<Content: View>: View {
    let title: String
    var trailing: String?
    var spacing: CGFloat = DS.Spacing.ms
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            InsightsHeading(title: title, trailing: trailing)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension View {
    /// A card on Mac; plain on iPhone, where sections sit on the page between hairlines.
    func insightsCard() -> some View {
        #if os(macOS)
        padding(22)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .appCard()
        #else
        self
        #endif
    }
}

/// The one large figure: digits roll when the value changes, or cross-fade under Reduce Motion.
struct RollingFigure: View {
    let value: Int
    var suffix = "%"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let size: CGFloat = DS.dense(96, mac: 104)
        Text("\(value)\(suffix)")
            .font(.system(size: size, weight: .bold))
            .monospacedDigit()
            .tracking(-0.045 * size)
            .foregroundStyle(DS.Colors.ink)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .frame(height: size * 0.96)
            .contentTransition(reduceMotion ? .opacity : .numericText(value: Double(value)))
            .animation(DS.Motion.standard(0.6, reduceMotion: reduceMotion), value: value)
    }
}

/// Figures side by side, with hairlines between them and above.
struct FigureStrip: View {
    let items: [(value: String, label: String)]
    var bottomRule = true

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(items.indices, id: \.self) { index in
                VStack(alignment: .leading, spacing: 1) {
                    Text(items[index].value)
                        .typography(.title)
                        .monospacedDigit()
                        .foregroundStyle(DS.Colors.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text(items[index].label)
                        .typography(.caption)
                        .foregroundStyle(DS.Colors.ink3)
                }
                .padding(.vertical, DS.Spacing.ms)
                .padding(.leading, index == 0 ? 0 : DS.Spacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .leading) {
                    if index > 0 { Rectangle().fill(DS.Colors.line).frame(width: 1) }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .overlay(alignment: .top) { Hairline() }
        .overlay(alignment: .bottom) { if bottomRule { Hairline() } }
    }
}

/// Label, a filled bar scaled to the largest value, and the value.
struct InsightsBarRow: View {
    let label: String
    let fraction: Double
    let value: String
    var color: Color = DS.Colors.ink
    var barHeight: CGFloat = DS.dense(14, mac: 20)
    var valueWidth: CGFloat? = nil

    var body: some View {
        HStack(spacing: DS.dense(10, mac: 12)) {
            Text(label)
                .typography(DS.dense(.footnote, mac: .body))
                .foregroundStyle(DS.dense(DS.Colors.ink2, mac: DS.Colors.ink))
                .lineLimit(1)
                .frame(width: DS.dense(86, mac: 96), alignment: .leading)
            GeometryReader { proxy in
                RoundedRectangle(cornerRadius: barHeight > 10 ? DS.dense(5, mac: 6) : barHeight / 2, style: .continuous)
                    .fill(color)
                    .frame(width: fraction > 0 ? max(barHeight > 10 ? 6 : 4, proxy.size.width * min(fraction, 1)) : 0, height: barHeight)
            }
            .frame(height: barHeight)
            Text(value)
                .typography(DS.dense(.footnote, mac: .body))
                .fontWeight(.semibold)
                .monospacedDigit()
                .foregroundStyle(DS.Colors.ink)
                .lineLimit(1)
                .frame(minWidth: valueWidth, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label), \(value)")
    }
}

/// A goal or share: label and value over a thin ink bar.
struct InsightsProgressRow: View {
    let label: String
    let value: String
    let fraction: Double
    var caption: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(label).typography(.body).foregroundStyle(DS.Colors.ink)
                Spacer(minLength: DS.Spacing.sm)
                Text(value).typography(.body).fontWeight(.semibold).monospacedDigit().foregroundStyle(DS.Colors.ink)
            }
            ProgressBar(value: fraction)
            if let caption {
                Text(caption).typography(.caption).foregroundStyle(DS.Colors.ink3)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Two lines on the left, up to two on the right, hairline below.
struct InsightsStackedRow: View {
    let title: Text
    var subtitle: String?
    var value: String?
    var valueIsMuted = false
    var detail: String?
    var showsDivider = true

    var body: some View {
        HStack(alignment: .center, spacing: DS.Spacing.ms) {
            VStack(alignment: .leading, spacing: 1) {
                title
                    .typography(.body)
                    .foregroundStyle(DS.Colors.ink)
                    .lineLimit(1)
                if let subtitle {
                    Text(subtitle)
                        .typography(.footnote)
                        .foregroundStyle(DS.Colors.ink2)
                        .monospacedDigit()
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if value != nil || detail != nil {
                VStack(alignment: .trailing, spacing: 1) {
                    if let value {
                        Text(value)
                            .typography(valueIsMuted ? .footnote : .body)
                            .fontWeight(valueIsMuted ? .regular : .semibold)
                            .foregroundStyle(valueIsMuted ? DS.Colors.ink2 : DS.Colors.ink)
                            .monospacedDigit()
                    }
                    if let detail {
                        Text(detail).typography(.footnote).foregroundStyle(DS.Colors.ink2).monospacedDigit()
                    }
                }
            }
        }
        .padding(.vertical, DS.Spacing.ms)
        .overlay(alignment: .bottom) { if showsDivider { Hairline() } }
        .accessibilityElement(children: .combine)
    }
}

/// A row that opens something: title, optional value, caret.
struct InsightsLinkRow: View {
    let title: String
    var value: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: DS.Spacing.sm) {
                Text(title).typography(.body).foregroundStyle(DS.Colors.ink)
                Spacer(minLength: DS.Spacing.sm)
                if let value {
                    Text(value).typography(.body).fontWeight(.semibold).monospacedDigit().foregroundStyle(DS.Colors.ink)
                }
                Icon(.forward, size: 14).foregroundStyle(DS.Colors.ink3)
            }
            .frame(minHeight: DS.dense(48, mac: 36))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .interactiveHandCursor()
    }
}

/// Plain empty or waiting state inside a section.
struct InsightsNote: View {
    let text: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.ms) {
            Text(text)
                .typography(.footnote)
                .foregroundStyle(DS.Colors.ink2)
                .fixedSize(horizontal: false, vertical: true)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.quiet)
                    .controlSize(.small)
            }
        }
    }
}
