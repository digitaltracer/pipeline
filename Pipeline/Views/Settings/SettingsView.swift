import SwiftUI
import PipelineKit
#if os(macOS)
import AppKit
#endif

private typealias DS = DesignSystem

/// Where a request to open Settings lands.
enum SettingsEntryPoint: Hashable {
    case root
    case aiProvider
    case searchProfile
    case notifications
    case integrations
    case about

    var pane: SettingsPane? {
        switch self {
        case .root: nil
        case .aiProvider: .aiProvider
        case .searchProfile: .searchProfile
        case .notifications: .notifications
        case .integrations: .integrations
        case .about: DS.dense(.privacy, mac: .about)
        }
    }
}

/// One settings pane by name, on either platform.
struct SettingsPaneView: View {
    let pane: SettingsPane
    @Bindable var viewModel: SettingsViewModel
    var onReplayOnboarding: (() -> Void)?
    var onboardingGuidanceMuted: Binding<Bool>?

    var body: some View {
        switch pane {
        case .aiProvider: AIProviderSettingsView(viewModel: viewModel)
        case .searchProfile: SearchProfileSettingsView(viewModel: viewModel)
        case .notifications: NotificationSettingsView(viewModel: viewModel)
        case .integrations: IntegrationsSettingsView()
        case .claude: ClaudeSettingsView()
        case .appearance: AppearanceSettingsView(viewModel: viewModel)
        case .privacy: PrivacySettingsView(viewModel: viewModel, onReplayOnboarding: onReplayOnboarding, onboardingGuidanceMuted: onboardingGuidanceMuted)
        case .about:
            #if os(macOS)
            AboutSettingsView(onReplayOnboarding: onReplayOnboarding, onboardingGuidanceMuted: onboardingGuidanceMuted)
            #else
            PrivacySettingsView(viewModel: viewModel, onReplayOnboarding: onReplayOnboarding, onboardingGuidanceMuted: onboardingGuidanceMuted)
            #endif
        }
    }
}

/// Integrations pane around the hub.
struct IntegrationsSettingsView: View {
    var body: some View {
        SettingsPage(title: "Integrations", subtitle: "Where calendar events and LinkedIn connections come in.") {
            IntegrationsSettingsContentView()
        }
    }
}

#if os(iOS)
/// A pane opened from elsewhere in the app, in a sheet with its own stack.
struct SettingsPaneSheet: View {
    let pane: SettingsPane
    @Bindable var viewModel: SettingsViewModel
    var onReplayOnboarding: (() -> Void)?
    var onboardingGuidanceMuted: Binding<Bool>?

    var body: some View {
        NavigationStack {
            SettingsPaneView(pane: pane, viewModel: viewModel, onReplayOnboarding: onReplayOnboarding, onboardingGuidanceMuted: onboardingGuidanceMuted)
                .environment(\.settingsSheetRoot, true)
        }
    }
}
#endif

#if os(macOS)
/// The Mac Settings window: the rail of panes and the selected pane.
struct SettingsWindowView: View {
    @Bindable var viewModel: SettingsViewModel
    var onReplayOnboarding: (() -> Void)?
    var onboardingGuidanceMuted: Binding<Bool>?
    @Bindable private var router = SettingsRouter.shared

    var body: some View {
        HStack(spacing: 0) {
            rail
            Rectangle().fill(DS.Colors.line).frame(width: 1)
            VStack(spacing: 0) {
                SettingsPaneView(pane: router.pane, viewModel: viewModel, onReplayOnboarding: onReplayOnboarding, onboardingGuidanceMuted: onboardingGuidanceMuted)
                    .id(router.pane)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                HStack {
                    Spacer()
                    Button("Done") { NSApp.keyWindow?.performClose(nil) }
                        .buttonStyle(.ink)
                        .keyboardShortcut(.cancelAction)
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 16)
            }
            .background(DS.Colors.surface)
        }
        .frame(minWidth: 860, idealWidth: 960, minHeight: 600, idealHeight: 700)
    }

    private var rail: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Settings")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(DS.Colors.ink)
                .padding(.horizontal, 10)
                .padding(.top, 34)
                .padding(.bottom, 14)
            ForEach(SettingsPane.macPanes) { pane in
                Button { router.pane = pane } label: {
                    HStack(spacing: 10) {
                        Icon(pane.icon, size: 16, filled: router.pane == pane)
                        Text(pane.title).font(.system(size: 13.5, weight: router.pane == pane ? .semibold : .regular))
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(router.pane == pane ? DS.Colors.ink : DS.Colors.ink2)
                    .padding(.horizontal, 10)
                    .frame(height: 34)
                    .background(router.pane == pane ? DS.Colors.inset : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("settings-\(pane.rawValue)")
                .accessibilityAddTraits(router.pane == pane ? .isSelected : [])
            }
            Spacer()
            Text("Pipeline \(Constants.App.version) (\(Constants.App.build))")
                .typography(.caption)
                .foregroundStyle(DS.Colors.ink3)
                .padding(.horizontal, 10)
                .padding(.bottom, 18)
        }
        .padding(.horizontal, 14)
        .frame(width: 240)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(DS.Colors.sidebar)
    }
}
#endif
