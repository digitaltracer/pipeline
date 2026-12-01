import SwiftUI

private typealias DS = DesignSystem

/// A section's icon; Today's calendar carries the real day of the month.
struct SectionIcon: View {
    let section: AppSection
    var size: CGFloat = 24
    var filled = false

    var body: some View {
        if section == .today {
            TimelineView(.everyMinute) { context in
                Icon(.today, size: size, filled: filled)
                    .overlay {
                        Text("\(Calendar.current.component(.day, from: context.date))")
                            .font(.system(size: size * 0.39, weight: .bold))
                            .monospacedDigit()
                            .tracking(-size * 0.008)
                            .foregroundStyle(filled ? AnyShapeStyle(DS.Colors.surface) : AnyShapeStyle(.foreground))
                            .offset(y: size * 0.09)
                            .accessibilityHidden(true)
                    }
            }
        } else {
            Icon(section.icon, size: size, filled: filled)
        }
    }
}

/// The iPhone dock: five sections on the 20pt margins, only the current one named, and the add button inside its trailing end.
struct PhoneDock: View {
    @Binding var selection: AppSection
    /// New items behind a section, shown as a dot (Discover's new postings).
    var badges: [AppSection: Int] = [:]
    /// Tapping the current section again returns it to its first screen.
    var onReselect: (AppSection) -> Void = { _ in }
    let onAdd: () -> Void
    @Namespace private var namespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            ForEach(AppSection.allCases) { section in
                tab(section)
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, 62)
        .frame(height: 62)
        .background {
            Capsule().fill(.ultraThinMaterial)
            Capsule().fill(DS.Colors.glass)
        }
        .overlay(Capsule().stroke(DS.Colors.line, lineWidth: 1))
        .shadow(color: Color(hex: 0x0E1116, alpha: 0.24), radius: 16, y: 12)
        .overlay(alignment: .trailing) { addButton.padding(.trailing, 6) }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func tab(_ section: AppSection) -> some View {
        let isOn = section == selection
        return Button {
            guard section != selection else { return onReselect(section) }
            withAnimation(DS.Motion.standard(0.4, reduceMotion: reduceMotion)) { selection = section }
        } label: {
            HStack(spacing: 6) {
                SectionIcon(section: section, filled: isOn)
                    .overlay(alignment: .topTrailing) {
                        if (badges[section] ?? 0) > 0 {
                            Circle().fill(DS.Colors.ink).frame(width: 7, height: 7).offset(x: 3, y: -1)
                        }
                    }
                if isOn {
                    Text(section.title)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .transition(.opacity)
                }
            }
            .foregroundStyle(isOn ? DS.Colors.ink : DS.Colors.ink3)
            .frame(maxWidth: isOn ? 112 : .infinity)
            .frame(width: isOn ? 112 : nil, height: 50)
            .background {
                if isOn && reduceMotion {
                    Capsule().fill(DS.Colors.pill).transition(.opacity)
                } else if isOn {
                    Capsule()
                        .fill(DS.Colors.pill)
                        .matchedGeometryEffect(id: "current", in: namespace)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(section.title)
        .accessibilityValue((badges[section] ?? 0) > 0 ? "\(badges[section] ?? 0) new" : "")
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
        .accessibilityIdentifier("tab-\(section.rawValue)")
    }

    private var addButton: some View {
        Button(action: onAdd) {
            Icon(.add, size: 24)
                .foregroundStyle(DS.Colors.onInk)
                .frame(width: 50, height: 50)
                .background(DS.Colors.ink, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(DockPressStyle())
        .accessibilityLabel("New application")
        .accessibilityIdentifier("add-item")
    }
}

private struct DockPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(DS.Motion.ease(0.2), value: configuration.isPressed)
    }
}

private struct DockClearanceKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    /// How far the dock reaches above the bottom safe area, plus a gap.
    var dockClearance: CGFloat {
        get { self[DockClearanceKey.self] }
        set { self[DockClearanceKey.self] = newValue }
    }
}

private struct DockClearanceModifier: ViewModifier {
    @Environment(\.dockClearance) private var clearance

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear.frame(height: clearance)
        }
    }
}

extension View {
    /// Room below scrolling content so the last row clears the floating dock.
    func phoneDockClearance() -> some View {
        modifier(DockClearanceModifier())
    }
}
