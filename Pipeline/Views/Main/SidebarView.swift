import SwiftUI
import SwiftData
import PipelineKit

private typealias DS = DesignSystem

enum SidebarMetrics {
    static let railWidth: CGFloat = 64
    /// Below this the names and counts no longer fit.
    static let namesNeed: CGFloat = 180
}

#if os(macOS)
import AppKit

/// The Mac sidebar: the four sections, the Toolkit group, then Settings.
struct SidebarView: View {
    @Query private var contacts: [Contact]
    @Query private var prepPlans: [PrepPlan]
    @Binding var selectedDestination: MainDestination
    @Binding var showingAddApplication: Bool
    @Binding var showingSettings: Bool
    @Binding var settingsEntryPoint: SettingsEntryPoint
    let pipelineCount: Int
    let todayCount: Int
    let discoverCount: Int
    let offeredCount: Int

    /// Too narrow for names: icons only, with the names as tooltips.
    @State private var isRail = false

    var body: some View {
        VStack(alignment: isRail ? .center : .leading, spacing: 18) {
            newApplicationButton

            VStack(spacing: 2) {
                item(.today, count: todayCount, destination: .today)
                item(.pipeline, count: pipelineCount, destination: .applications(.all))
                item(.discover, count: discoverCount, destination: .discover)
                item(.insights, count: nil, destination: .insights(.search))
            }

            VStack(alignment: .leading, spacing: 2) {
                if isRail {
                    Hairline().padding(.horizontal, 8).padding(.bottom, 6)
                } else {
                    Text("Toolkit")
                        .typography(.caption)
                        .foregroundStyle(DS.Colors.ink3)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 4)
                }
                SidebarItem(icon: .resume, title: "Resume", isOn: selectedDestination == .resume) {
                    selectedDestination = .resume
                }
                SidebarItem(icon: .prep, title: "Prep", count: prepPlans.count, isOn: selectedDestination == .prep) {
                    selectedDestination = .prep
                }
                SidebarItem(icon: .contacts, title: "Contacts", count: contacts.count, isOn: selectedDestination == .contacts) {
                    selectedDestination = .contacts
                }
                SidebarItem(
                    icon: .compareOffers,
                    title: "Compare offers",
                    hint: offeredCount < 2 ? "\(offeredCount) of 2" : nil,
                    isOn: selectedDestination == .offerComparison
                ) {
                    selectedDestination = .offerComparison
                }
            }

            Spacer(minLength: 0)

            SidebarItem(icon: .settings, title: "Settings", hint: "⌘,", isOn: false) {
                settingsEntryPoint = .root
                showingSettings = true
            }
        }
        .environment(\.sidebarIsRail, isRail)
        .padding(.horizontal, isRail ? 8 : 14)
        .padding(.top, 20)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(DS.Colors.sidebar)
        .onGeometryChange(for: Bool.self) { $0.size.width < SidebarMetrics.namesNeed } action: { isRail = $0 }
    }

    private var newApplicationButton: some View {
        SidebarItem(icon: .newApplication, title: "New application", isOn: false, isOutlined: true) {
            showingAddApplication = true
        }
    }

    private func item(_ section: AppSection, count: Int?, destination: MainDestination) -> some View {
        SidebarItem(
            section: section,
            count: count,
            isOn: selectedDestination.section == section
        ) {
            if selectedDestination.section != section {
                selectedDestination = destination
            }
        }
    }
}

private struct SidebarIsRailKey: EnvironmentKey {
    static let defaultValue = false
}

private extension EnvironmentValues {
    var sidebarIsRail: Bool {
        get { self[SidebarIsRailKey.self] }
        set { self[SidebarIsRailKey.self] = newValue }
    }
}

/// One sidebar row: icon, name and an optional count or shortcut hint.
private struct SidebarItem: View {
    var icon: AppIcon?
    var section: AppSection?
    let title: String
    var count: Int?
    var hint: String?
    let isOn: Bool
    /// An outline and full ink, for the one row that is an action.
    var isOutlined = false
    let action: () -> Void
    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.sidebarIsRail) private var isRail

    init(icon: AppIcon, title: String, count: Int? = nil, hint: String? = nil, isOn: Bool, isOutlined: Bool = false, action: @escaping () -> Void) {
        self.icon = icon
        self.title = title
        self.count = count
        self.hint = hint
        self.isOn = isOn
        self.isOutlined = isOutlined
        self.action = action
    }

    init(section: AppSection, count: Int?, isOn: Bool, action: @escaping () -> Void) {
        self.section = section
        self.title = section.title
        self.count = count
        self.isOn = isOn
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Group {
                    if let section {
                        Icon(section.icon, size: 18, filled: isOn)
                    } else if let icon {
                        Icon(icon, size: 18, filled: isOn)
                    }
                }
                .foregroundStyle(isStrong ? DS.Colors.ink : DS.Colors.ink2)
                if !isRail {
                    Text(title)
                        .font(.system(size: 13.5, weight: isStrong ? .semibold : .medium))
                        .foregroundStyle(isStrong ? DS.Colors.ink : DS.Colors.ink2)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if let trailing {
                        Text(trailing)
                            .font(.system(size: 12, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(DS.Colors.ink3)
                    }
                }
            }
            .padding(.horizontal, isRail ? 0 : 10)
            .frame(width: isRail ? 40 : nil, height: 34)
            .background {
                if isOn || (isHovering && isEnabled) {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(DS.Colors.inset)
                }
                if isOutlined {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(DS.Colors.line2, lineWidth: 1)
                }
            }
            .opacity(isEnabled ? 1 : 0.5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .sidebarHandCursor()
        .help(isRail ? title : "")
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
        .accessibilityValue(count.map { "\($0)" } ?? "")
    }

    private var isStrong: Bool { isOn || isOutlined }

    private var trailing: String? {
        if let hint { return hint }
        guard let count, count > 0 else { return nil }
        return "\(count)"
    }
}

private extension View {
    func sidebarHandCursor() -> some View {
        onHover { isHovering in
            if isHovering {
                NSCursor.pointingHand.set()
            } else {
                NSCursor.arrow.set()
            }
        }
    }
}
#else
struct SidebarView: View {
    @Binding var selectedDestination: MainDestination
    @Binding var showingAddApplication: Bool
    @Binding var showingSettings: Bool
    @Binding var settingsEntryPoint: SettingsEntryPoint
    let pipelineCount: Int
    let todayCount: Int
    let discoverCount: Int
    let offeredCount: Int

    var body: some View {
        EmptyView()
    }
}
#endif
