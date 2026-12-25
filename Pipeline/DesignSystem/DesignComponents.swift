import SwiftUI

private typealias DS = DesignSystem

// MARK: - Rows and hairlines

/// One row of a card: 12pt gaps, 14 by 16 padding, at least 44pt tall.
struct CardRow<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: DS.Spacing.ms) { content }
            .padding(.vertical, 14)
            .padding(.horizontal, DS.Spacing.md)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }
}

struct Hairline: View {
    var body: some View {
        Rectangle().fill(DS.Colors.line).frame(height: 1)
    }
}

/// A Mac page's first line: its title, a quiet detail beside it, and its buttons, always at the same height.
struct MacPageHeader<Trailing: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: DS.Spacing.sm) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(title).typography(.title).foregroundStyle(DS.Colors.ink).accessibilityAddTraits(.isHeader)
                if let detail { Text(detail).typography(.footnote).foregroundStyle(DS.Colors.ink2).lineLimit(1) }
            }
            .layoutPriority(1)
            Spacer(minLength: DS.Spacing.sm)
            trailing
        }
        .frame(minHeight: 32)
    }
}

/// Where a Mac page's content starts.
enum MacPage {
    static let top: CGFloat = 26
    static let margin: CGFloat = 28
}

// MARK: - Buttons

/// Ink is filled, for the one thing to do next on a screen; quiet is an outline; ghost is plain text.
struct PipelineButtonStyle: ButtonStyle {
    enum Variant { case ink, quiet, ghost }
    let variant: Variant

    func makeBody(configuration: Configuration) -> some View {
        PipelineButtonBody(configuration: configuration, variant: variant)
    }
}

extension ButtonStyle where Self == PipelineButtonStyle {
    static var ink: PipelineButtonStyle { PipelineButtonStyle(variant: .ink) }
    static var quiet: PipelineButtonStyle { PipelineButtonStyle(variant: .quiet) }
    static var ghost: PipelineButtonStyle { PipelineButtonStyle(variant: .ghost) }
}

private struct PipelineButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let variant: PipelineButtonStyle.Variant
    @Environment(\.controlSize) private var controlSize
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .subheadline) private var scale: CGFloat = 1

    private var metrics: (height: CGFloat, font: CGFloat, padding: CGFloat) {
        switch controlSize {
        case .mini, .small: DS.dense((34, 13, 13), mac: (24, 12, 10))
        case .large, .extraLarge: DS.dense((52, 17, 24), mac: (40, 15, 20))
        default: DS.dense((44, 15, 18), mac: (32, 13, 14))
        }
    }

    private var colors: (background: Color, foreground: Color) {
        switch variant {
        case .ink: (DS.Colors.ink, DS.Colors.onInk)
        case .quiet: (.clear, DS.Colors.ink)
        case .ghost: (.clear, DS.Colors.ink2)
        }
    }

    var body: some View {
        let m = metrics
        configuration.label
            .font(.system(size: m.font * scale, weight: variant == .ghost ? .medium : .semibold))
            .multilineTextAlignment(.center)
            #if os(macOS)
            .lineLimit(1)
            #endif
            .padding(.horizontal, m.padding)
            .padding(.vertical, 4)
            .frame(minHeight: m.height * scale)
            .foregroundStyle(colors.foreground)
            .background(colors.background, in: Capsule())
            .overlay {
                if variant == .quiet {
                    Capsule().strokeBorder(DS.Colors.line2, lineWidth: 1.25)
                }
            }
            .contentShape(Capsule())
            .opacity(isEnabled ? (configuration.isPressed && reduceMotion ? 0.7 : 1) : 0.38)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(DS.Motion.ease(0.15), value: configuration.isPressed)
    }
}

/// Round glass button for toolbars; flat drops the glass.
struct IconButton: View {
    let icon: AppIcon
    let label: String
    var flat = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Icon(icon, size: DS.dense(22, mac: 17))
        }
        .buttonStyle(IconButtonStyle(flat: flat))
        .accessibilityLabel(label)
        .help(label)
    }
}

struct IconButtonStyle: ButtonStyle {
    var flat = false

    func makeBody(configuration: Configuration) -> some View {
        IconButtonBody(configuration: configuration, flat: flat)
    }
}

private struct IconButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let flat: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    var body: some View {
        let shape = DS.dense(AnyShape(Circle()), mac: AnyShape(RoundedRectangle(cornerRadius: 8, style: .continuous)))
        let side: CGFloat = DS.dense(44, mac: 30)
        configuration.label
            .foregroundStyle(DS.Colors.ink)
            .frame(width: side, height: side)
            .background {
                if !flat {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(DS.Colors.glass)
                }
                if isHovering { shape.fill(DS.Colors.inset) }
            }
            .overlay { if !flat { shape.stroke(DS.Colors.line, lineWidth: 1) } }
            .shadow(color: flat ? .clear : DS.Colors.shadow.opacity(0.5), radius: 10, y: 6)
            .contentShape(shape)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1)
            .opacity(configuration.isPressed && reduceMotion ? 0.7 : 1)
            .animation(DS.Motion.ease(0.15), value: configuration.isPressed)
            #if os(macOS)
            .onHover { isHovering = $0 }
            #endif
    }
}

// MARK: - Chips

/// Filter chip: ink when on. On iPhone the tap area grows to 44pt without changing the look.
struct Chip: View {
    let title: String
    var count: Int?
    var stage: DesignSystem.Stage?
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if let stage { StageDot(stage: stage) }
                Text(title)
                if let count { Text("\(count)").monospacedDigit() }
            }
        }
        .buttonStyle(ChipButtonStyle(isOn: isOn))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

struct ChipButtonStyle: ButtonStyle {
    let isOn: Bool

    func makeBody(configuration: Configuration) -> some View {
        ChipBody(configuration: configuration, isOn: isOn)
    }
}

private struct ChipBody: View {
    let configuration: ButtonStyleConfiguration
    let isOn: Bool
    @ScaledMetric(relativeTo: .footnote) private var scale: CGFloat = 1

    var body: some View {
        configuration.label
            .font(.system(size: DS.dense(13, mac: 12.5) * scale, weight: .semibold))
            .lineLimit(1)
            .foregroundStyle(isOn ? DS.Colors.onInk : DS.Colors.ink2)
            .padding(.horizontal, DS.dense(13, mac: 10))
            .frame(minHeight: DS.dense(34, mac: 28) * scale)
            .background(isOn ? DS.Colors.ink : DS.Colors.inset, in: Capsule())
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(DS.Motion.ease(0.25), value: isOn)
            #if os(iOS)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
            #endif
    }
}

// MARK: - Segmented control

/// Tabs on an inset track; the selected one is raised.
struct SegmentedControl<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(value: Value, title: String)]
    @Namespace private var namespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .footnote) private var scale: CGFloat = 1

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options.indices, id: \.self) { index in
                segment(options[index].value, title: options[index].title)
            }
        }
        .padding(DS.dense(3, mac: 2))
        .background(DS.Colors.inset, in: RoundedRectangle(cornerRadius: DS.dense(12, mac: 10), style: .continuous))
    }

    private func segment(_ value: Value, title: String) -> some View {
        let isOn = value == selection
        return Button {
            withAnimation(DS.Motion.standard(0.3, reduceMotion: reduceMotion)) { selection = value }
        } label: {
            Text(title)
                .font(.system(size: DS.dense(13, mac: 12.5) * scale, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(isOn ? DS.Colors.ink : DS.Colors.ink2)
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity, minHeight: DS.dense(38, mac: 28))
                .background { if isOn { selectedPill } }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("segment-\(title)")
    }

    @ViewBuilder
    private var selectedPill: some View {
        let pill = RoundedRectangle(cornerRadius: DS.dense(9, mac: 8), style: .continuous)
            .fill(DS.Colors.raised)
            .overlay(RoundedRectangle(cornerRadius: DS.dense(9, mac: 8), style: .continuous).stroke(DS.Colors.line, lineWidth: 1))
            .shadow(color: .black.opacity(0.1), radius: 1, y: 1)
        if reduceMotion {
            pill
        } else {
            pill.matchedGeometryEffect(id: "selected", in: namespace)
        }
    }
}

// MARK: - Field

/// Inset text field with an optional leading icon.
struct InsetField: View {
    var icon: AppIcon?
    let prompt: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: DS.Spacing.sm) {
            if let icon {
                Icon(icon, size: 16).foregroundStyle(DS.Colors.ink3)
            }
            TextField("", text: $text, prompt: Text(prompt).foregroundColor(DS.Colors.ink3))
                .textFieldStyle(.plain)
                .foregroundStyle(DS.Colors.ink)
        }
        .typography(.body)
        .padding(.horizontal, DS.Spacing.ms)
        .frame(minHeight: DS.dense(44, mac: 32))
        .background(DS.Colors.inset, in: RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous))
    }
}

// MARK: - Check

/// Round check whose tick draws itself in.
struct CheckCircle: View {
    let isOn: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle().strokeBorder(DS.Colors.line2, lineWidth: 1.8).opacity(isOn ? 0 : 1)
            Circle().fill(DS.Colors.ink).opacity(isOn ? 1 : 0)
            TickShape()
                .trim(from: 0, to: isOn || reduceMotion ? 1 : 0)
                .stroke(DS.Colors.onInk, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                .frame(width: 14, height: 14)
                .opacity(isOn ? 1 : 0)
                .animation(reduceMotion ? .easeInOut(duration: 0.2) : DS.Motion.ease(0.3).delay(0.08), value: isOn)
        }
        .frame(width: 24, height: 24)
        .animation(DS.Motion.standard(0.25, reduceMotion: reduceMotion), value: isOn)
    }
}

private struct TickShape: Shape {
    func path(in rect: CGRect) -> Path {
        let s = rect.width / 24
        var path = Path()
        path.move(to: CGPoint(x: 5 * s, y: 12.5 * s))
        path.addLine(to: CGPoint(x: 9.5 * s, y: 17 * s))
        path.addLine(to: CGPoint(x: 19 * s, y: 7.5 * s))
        return path
    }
}

/// Toggle drawn as the round check, with a 44pt tap area.
struct CheckToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: DS.Spacing.ms) {
                CheckCircle(isOn: configuration.isOn).frame(width: 44, height: 44)
                configuration.label
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(configuration.isOn ? .isSelected : [])
    }
}

extension ToggleStyle where Self == CheckToggleStyle {
    static var check: CheckToggleStyle { CheckToggleStyle() }
}

// MARK: - Switch

/// Ink switch: the knob is on-ink, so it stays visible in dark mode.
struct InkSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        InkSwitch(configuration: configuration)
    }
}

extension ToggleStyle where Self == InkSwitchStyle {
    static var inkSwitch: InkSwitchStyle { InkSwitchStyle() }
}

extension View {
    /// Ink switch on iPhone; the Mac keeps its default toggle. Sheets do not inherit a root toggle style, so set it per toggle.
    func inkSwitchOnPhone() -> some View {
        #if os(iOS)
        toggleStyle(.inkSwitch)
        #else
        self
        #endif
    }
}

private struct InkSwitch: View {
    let configuration: ToggleStyleConfiguration
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isOn = configuration.isOn
        let size = DS.dense(CGSize(width: 51, height: 31), mac: CGSize(width: 32, height: 19))
        let knob = size.height - 4
        HStack {
            configuration.label
            Spacer(minLength: DS.Spacing.sm)
            Capsule()
                .fill(isOn ? DS.Colors.ink : DS.Colors.line2)
                .frame(width: size.width, height: size.height)
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Circle()
                        .fill(!isOn && colorScheme == .dark ? DS.Colors.ink2 : DS.Colors.onInk)
                        .shadow(color: .black.opacity(0.22), radius: 1.5, y: 1)
                        .frame(width: knob, height: knob)
                        .padding(2)
                }
                .animation(DS.Motion.standard(0.25, reduceMotion: reduceMotion), value: isOn)
                .opacity(isEnabled ? 1 : 0.4)
        }
        .contentShape(Rectangle())
        .onTapGesture { if isEnabled { configuration.isOn.toggle() } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAction { configuration.isOn.toggle() }
    }
}

// MARK: - Avatar

/// Initial on an inset tile.
struct Avatar: View {
    enum Size { case small, regular, large }

    let text: String
    var size: Size = .regular
    var round = false
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

    init(name: String, size: Size = .regular, round: Bool = false) {
        self.text = name.trimmingCharacters(in: .whitespaces).first.map { String($0).uppercased() } ?? "?"
        self.size = size
        self.round = round
    }

    private var metrics: (side: CGFloat, radius: CGFloat, font: CGFloat) {
        switch size {
        case .small: DS.dense((32, 10, 13), mac: (26, 8, 11.5))
        case .regular: DS.dense((44, 13, 16), mac: (36, 10, 14))
        case .large: DS.dense((56, 16, 21), mac: (52, 14, 20))
        }
    }

    var body: some View {
        let m = metrics
        Text(text)
            .font(.system(size: m.font * scale, weight: .semibold))
            .foregroundStyle(DS.Colors.ink)
            .frame(width: m.side * scale, height: m.side * scale)
            .background(DS.Colors.inset, in: RoundedRectangle(cornerRadius: round ? m.side : m.radius, style: .continuous))
            .accessibilityHidden(true)
    }
}

// MARK: - Match ring and progress

/// Match score as an ink ring that draws in.
struct MatchRing: View {
    enum Size { case regular, large }

    let score: Int
    var size: Size = .regular
    @State private var drawn = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var metrics: (side: CGFloat, font: CGFloat) {
        switch size {
        case .regular: DS.dense((44, 15), mac: (42, 14.5))
        case .large: DS.dense((84, 26), mac: (76, 23))
        }
    }

    var body: some View {
        let m = metrics
        let stroke = m.side * (size == .large ? 3 : 2.3) / 36
        let fraction = Double(min(max(score, 0), 100)) / 100
        ZStack {
            Circle().inset(by: stroke / 2 + m.side * 1.5 / 36).stroke(DS.Colors.line2, lineWidth: stroke)
            Circle().inset(by: stroke / 2 + m.side * 1.5 / 36)
                .trim(from: 0, to: drawn || reduceMotion ? fraction : 0)
                .stroke(DS.Colors.ink, style: StrokeStyle(lineWidth: stroke, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(score)")
                .font(.system(size: m.font, weight: .semibold))
                .monospacedDigit()
                .tracking(size == .large ? -0.02 * m.font : 0)
                .foregroundStyle(DS.Colors.ink)
        }
        .frame(width: m.side, height: m.side)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(DS.Motion.ease(0.9)) { drawn = true }
        }
        .accessibilityElement()
        .accessibilityLabel("Match \(score) percent")
    }
}

/// Match score as a number with a short bar, for rows where scores are compared down a column.
struct MatchBar: View {
    let score: Int

    var body: some View {
        content
        .accessibilityElement()
        .accessibilityLabel("Match \(score) percent")
    }

    #if os(macOS)
    private var content: some View {
        HStack(spacing: 9) { bar(width: 44); number }
    }
    #else
    private var content: some View {
        VStack(alignment: .trailing, spacing: 5) { number; bar(width: 30) }
    }
    #endif

    private func bar(width: CGFloat) -> some View {
        ProgressBar(value: Double(score) / 100, height: 4).frame(width: width)
    }

    private var number: some View {
        Text("\(score)")
            .font(.system(size: DS.dense(16, mac: 13), weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(DS.Colors.ink)
    }
}

/// Thin ink progress bar.
struct ProgressBar: View {
    let value: Double
    var height: CGFloat = 6

    var body: some View {
        Capsule()
            .fill(DS.Colors.line2)
            .overlay(alignment: .leading) {
                Capsule()
                    .fill(DS.Colors.ink)
                    .scaleEffect(x: min(max(value, 0), 1), anchor: .leading)
            }
            .clipShape(Capsule())
            .frame(height: height)
            .accessibilityElement()
            .accessibilityValue("\(Int((min(max(value, 0), 1) * 100).rounded())) percent")
    }
}

// MARK: - Motion pieces

/// A placeholder bar that shimmers while something loads; under Reduce Motion it fades instead.
struct ShimmerBar: View {
    var width: CGFloat?
    var height: CGFloat = 12
    @State private var phase = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Capsule()
            .fill(DS.Colors.inset)
            .overlay {
                if reduceMotion {
                    Capsule().fill(DS.Colors.line2).opacity(phase ? 0.9 : 0)
                } else {
                    GeometryReader { proxy in
                        LinearGradient(
                            stops: [.init(color: .clear, location: 0.25), .init(color: DS.Colors.line2, location: 0.37), .init(color: .clear, location: 0.63)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: proxy.size.width * 4)
                        .offset(x: phase ? 0 : -proxy.size.width * 3)
                    }
                }
            }
            .clipShape(Capsule())
            .frame(width: width, height: height)
            .onAppear {
                withAnimation(reduceMotion ? .easeInOut(duration: 0.9).repeatForever() : .linear(duration: 1.4).repeatForever(autoreverses: false)) {
                    phase = true
                }
            }
            .accessibilityHidden(true)
    }
}

extension View {
    /// A line that runs through the text when `isOn` turns true; under Reduce Motion it fades in.
    func drawnStrike(_ isOn: Bool) -> some View {
        modifier(DrawnStrike(isOn: isOn))
    }

    /// Lands a view with a short rise after `delay`; under Reduce Motion it only fades.
    func landing(_ isShown: Bool, delay: Double = 0) -> some View {
        modifier(Landing(isShown: isShown, delay: delay))
    }
}

private struct DrawnStrike: ViewModifier {
    let isOn: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            content
                .textRenderer(StrikeRenderer(progress: isOn ? 1 : 0, fades: reduceMotion))
                .animation(reduceMotion ? .easeInOut(duration: 0.2) : DS.Motion.ease(0.35).delay(0.1), value: isOn)
        } else {
            content.strikethrough(isOn, color: DS.Colors.ink3)
        }
    }
}

/// Strikes every line of a text, one after the other.
@available(iOS 18.0, macOS 15.0, *)
private struct StrikeRenderer: TextRenderer {
    var progress: Double
    let fades: Bool

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        let widths = layout.map(\.typographicBounds.rect.width)
        var left = widths.reduce(0, +) * (fades ? 1 : progress)
        for line in layout {
            context.draw(line)
            let bounds = line.typographicBounds.rect
            let width = min(bounds.width, left)
            guard progress > 0, width > 0 else { continue }
            left -= width
            let strike = CGRect(x: bounds.minX, y: bounds.midY, width: width, height: 1.5)
            context.fill(Path(strike), with: .color(DS.Colors.ink3.opacity(fades ? progress : 1)))
        }
    }
}

private struct Landing: ViewModifier {
    let isShown: Bool
    let delay: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(isShown ? 1 : 0)
            .offset(y: isShown || reduceMotion ? 0 : 6)
            .animation((reduceMotion ? .easeInOut(duration: 0.2) : DS.Motion.ease(0.35)).delay(isShown ? delay : 0), value: isShown)
    }
}

// MARK: - Zoom into an application (iPhone, iOS 18 and later)

private struct ZoomNamespaceKey: EnvironmentKey {
    static let defaultValue: Namespace.ID? = nil
}

extension EnvironmentValues {
    /// The namespace a navigation stack's rows and pushed application share for the zoom transition.
    var zoomNamespace: Namespace.ID? {
        get { self[ZoomNamespaceKey.self] }
        set { self[ZoomNamespaceKey.self] = newValue }
    }
}

/// Gives one navigation stack its own zoom namespace.
struct ZoomScope: ViewModifier {
    @Namespace private var namespace

    func body(content: Content) -> some View {
        content.environment(\.zoomNamespace, namespace)
    }
}

extension View {
    /// Marks a row as the view a pushed screen grows out of.
    func zoomSource(id: UUID) -> some View {
        modifier(ZoomSource(id: id))
    }

    /// Pushes with a zoom from the matching row where the OS has it; a plain push otherwise.
    func zoomDestination(id: UUID) -> some View {
        modifier(ZoomDestination(id: id))
    }
}

private struct ZoomSource: ViewModifier {
    let id: UUID
    @Environment(\.zoomNamespace) private var namespace

    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 18.0, *), let namespace {
            content.matchedTransitionSource(id: id, in: namespace)
        } else {
            content
        }
        #else
        content
        #endif
    }
}

private struct ZoomDestination: ViewModifier {
    let id: UUID
    @Environment(\.zoomNamespace) private var namespace

    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 18.0, *), let namespace {
            content.navigationTransition(.zoom(sourceID: id, in: namespace))
        } else {
            content
        }
        #else
        content
        #endif
    }
}

/// A label with one of the app's icons.
struct AppLabel: View {
    let title: String
    let icon: AppIcon

    init(_ title: String, icon: AppIcon) {
        self.title = title
        self.icon = icon
    }

    var body: some View {
        Label { Text(title) } icon: { Icon(icon, size: 16) }
    }
}
