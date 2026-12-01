import SwiftUI
import SwiftData
import PipelineKit

private typealias DS = DesignSystem

#if os(macOS)
import AppKit

/// The Mac sidebar: the four sections, the Toolkit group, then Settings.
struct SidebarView: View {
    @Query private var contacts: [Contact]
    @Query private var prepPlans: [PrepPlan]
    @Binding var selectedDestination: MainDestination
    @Binding var showingAddApplication: Bool
    @Binding var addApplicationInitialTab: AddApplicationView.AddTab
    @Binding var showingSettings: Bool
    @Binding var settingsEntryPoint: SettingsEntryPoint
    let pipelineCount: Int
    let todayCount: Int
    let discoverCount: Int
    let offeredCount: Int
    let isOfferComparisonEnabled: Bool

    private var canCompareOffers: Bool {
        offeredCount >= 2 && isOfferComparisonEnabled
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 9) {
                Icon(.pipeline, size: 16)
                    .foregroundStyle(DS.Colors.onInk)
                    .frame(width: 26, height: 26)
                    .background(DS.Colors.ink, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                Text("Pipeline").typography(.headline).foregroundStyle(DS.Colors.ink)
            }
            .padding(.horizontal, 6)
            .accessibilityElement(children: .combine)

            Button {
                addApplicationInitialTab = .manual
                showingAddApplication = true
            } label: {
                HStack {
                    Text("New application")
                    Spacer()
                    Text("⌘N").fontWeight(.medium).opacity(0.6)
                }
            }
            .buttonStyle(.ink)
            .sidebarHandCursor()

            VStack(spacing: 2) {
                item(.today, count: todayCount, destination: .today)
                item(.pipeline, count: pipelineCount, destination: .applications(.all))
                item(.discover, count: discoverCount, destination: .discover)
                item(.insights, count: nil, destination: .insights(.search))
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Toolkit")
                    .typography(.caption)
                    .foregroundStyle(DS.Colors.ink3)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 4)
                SidebarItem(icon: .resume, title: "Resume", isOn: selectedDestination == .resume) {
                    selectedDestination = .resume
                }
                SidebarItem(icon: .prep, title: "Prep", count: prepPlans.count, isOn: selectedDestination == .prep) {
                    selectedDestination = .prep
                }
                SidebarItem(icon: .contacts, title: "Contacts", count: contacts.count, isOn: selectedDestination == .contacts) {
                    selectedDestination = .contacts
                }
                SidebarItem(icon: .compareOffers, title: "Compare offers", isOn: selectedDestination == .offerComparison) {
                    selectedDestination = .offerComparison
                }
                .disabled(!canCompareOffers)
                .help(compareOffersHelp)
            }

            Spacer(minLength: 0)

            SidebarItem(icon: .settings, title: "Settings", hint: "⌘,", isOn: false) {
                settingsEntryPoint = .root
                showingSettings = true
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 20)
        .padding(.bottom, 14)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(DS.Colors.sidebar)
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

    private var compareOffersHelp: String {
        if offeredCount < 2 {
            return offeredCount == 1 ? "Needs two offers. You have one." : "Needs two offers."
        }
        return isOfferComparisonEnabled ? "Compare offers side by side" : "Configure AI in Settings to compare offers."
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
    let action: () -> Void
    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled

    init(icon: AppIcon, title: String, count: Int? = nil, hint: String? = nil, isOn: Bool, action: @escaping () -> Void) {
        self.icon = icon
        self.title = title
        self.count = count
        self.hint = hint
        self.isOn = isOn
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
                        SectionIcon(section: section, size: 18, filled: isOn)
                    } else if let icon {
                        Icon(icon, size: 18, filled: isOn)
                    }
                }
                .foregroundStyle(isOn ? DS.Colors.ink : DS.Colors.ink2)
                Text(title)
                    .font(.system(size: 13.5, weight: isOn ? .semibold : .medium))
                    .foregroundStyle(isOn ? DS.Colors.ink : DS.Colors.ink2)
                Spacer(minLength: 0)
                if let trailing {
                    Text(trailing)
                        .font(.system(size: 12, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(DS.Colors.ink3)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background {
                if isOn || (isHovering && isEnabled) {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(DS.Colors.inset)
                }
            }
            .opacity(isEnabled ? 1 : 0.5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .sidebarHandCursor()
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
        .accessibilityValue(count.map { "\($0)" } ?? "")
    }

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
    @Binding var addApplicationInitialTab: AddApplicationView.AddTab
    @Binding var showingSettings: Bool
    @Binding var settingsEntryPoint: SettingsEntryPoint
    let pipelineCount: Int
    let todayCount: Int
    let discoverCount: Int
    let offeredCount: Int
    let isOfferComparisonEnabled: Bool

    var body: some View {
        EmptyView()
    }
}
#endif
