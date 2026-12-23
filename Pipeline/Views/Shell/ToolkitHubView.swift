import SwiftUI
import SwiftData
import PipelineKit

private typealias DS = DesignSystem

#if os(iOS)
/// The iPhone Toolkit: the tools that support the search, then the settings panes.
struct ToolkitHubView: View {
    @Query private var applications: [JobApplication]
    @Query private var contacts: [Contact]
    @Query private var prepPlans: [PrepPlan]
    @Query(sort: \ResumeMasterRevision.createdAt, order: .reverse) private var resumeRevisions: [ResumeMasterRevision]
    @Bindable var settingsViewModel: SettingsViewModel
    let onReplayOnboarding: () -> Void
    let onboardingGuidanceMuted: Binding<Bool>
    /// Tells the shell when the hub (which has no navigation bar) is the screen on show.
    var onVisibilityChange: (Bool) -> Void = { _ in }

    private var offeredCount: Int {
        applications.filter { $0.status == .offered }.count
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Spacing.lg) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("What supports the search")
                        .typography(.caption)
                        .foregroundStyle(DS.Colors.ink3)
                    Text("Toolkit")
                        .typography(.largeTitle)
                        .foregroundStyle(DS.Colors.ink)
                        .accessibilityAddTraits(.isHeader)
                }
                toolsCard
                VStack(alignment: .leading, spacing: 10) {
                    Text("Settings")
                        .typography(.section)
                        .foregroundStyle(DS.Colors.ink3)
                        .padding(.horizontal, 4)
                        .accessibilityAddTraits(.isHeader)
                    ToolkitSettingsCard(
                        settingsViewModel: settingsViewModel,
                        onReplayOnboarding: onReplayOnboarding,
                        onboardingGuidanceMuted: onboardingGuidanceMuted
                    )
                }
            }
            .padding(.horizontal, DS.Spacing.margin)
            .padding(.top, DS.Spacing.sm)
            .padding(.bottom, DS.Spacing.lg)
        }
        .background(DS.Colors.ground.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { onVisibilityChange(true) }
        .onDisappear { onVisibilityChange(false) }
    }

    private var toolsCard: some View {
        VStack(spacing: 0) {
            NavigationLink(value: MainDestination.resume) {
                ToolkitRow(icon: .resume, title: "Resume", subtitle: resumeSubtitle)
            }
            Hairline()
            NavigationLink(value: MainDestination.prep) {
                ToolkitRow(icon: .prep, title: "Prep", subtitle: prepPlans.isEmpty ? "Build a study plan from a posting" : "\(prepPlans.count) plan\(prepPlans.count == 1 ? "" : "s")")
            }
            Hairline()
            NavigationLink(value: MainDestination.contacts) {
                ToolkitRow(icon: .contacts, title: "Contacts", subtitle: contacts.isEmpty ? "Recruiters, interviewers and referrals" : "\(contacts.count) \(contacts.count == 1 ? "person" : "people")")
            }
            Hairline()
            NavigationLink(value: MainDestination.offerComparison) {
                ToolkitRow(icon: .compareOffers, title: "Compare offers", subtitle: offersSubtitle)
            }
            .disabled(offeredCount < 2)
        }
        .buttonStyle(.plain)
        .appCard(cornerRadius: DS.Radius.card, shadow: true)
    }

    private var resumeSubtitle: String {
        guard let revision = resumeRevisions.first(where: \.isCurrent) ?? resumeRevisions.first else {
            return "Add your master resume"
        }
        return "Master revision saved " + revision.createdAt.formatted(.dateTime.day().month(.abbreviated))
    }

    private var offersSubtitle: String {
        switch offeredCount {
        case 0: return "Needs two offers. You have none yet."
        case 1: return "Needs two offers. You have one."
        default: return "\(offeredCount) offers to weigh side by side"
        }
    }
}

/// The settings panes, each pushed in the Toolkit stack.
private struct ToolkitSettingsCard: View {
    @Query(sort: \GoogleCalendarAccount.createdAt) private var calendarAccounts: [GoogleCalendarAccount]
    @Query private var networkImports: [NetworkImportBatch]
    @Bindable var settingsViewModel: SettingsViewModel
    let onReplayOnboarding: () -> Void
    let onboardingGuidanceMuted: Binding<Bool>

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(SettingsPane.phonePanes.enumerated()), id: \.element) { index, pane in
                if index > 0 { Hairline() }
                NavigationLink {
                    SettingsPaneView(
                        pane: pane,
                        viewModel: settingsViewModel,
                        onReplayOnboarding: onReplayOnboarding,
                        onboardingGuidanceMuted: onboardingGuidanceMuted
                    )
                } label: {
                    ToolkitRow(icon: pane.icon, title: pane.title, subtitle: subtitle(for: pane))
                }
                .accessibilityIdentifier("settings-\(pane.rawValue)")
            }
        }
        .buttonStyle(.plain)
        .appCard(cornerRadius: DS.Radius.card, shadow: true)
    }

    private func subtitle(for pane: SettingsPane) -> String {
        let vm = settingsViewModel
        switch pane {
        case .aiProvider:
            let provider = vm.selectedAIProvider
            return vm.hasAPIKey(for: provider) ? "\(provider.rawValue) · key saved in Keychain" : "\(provider.rawValue) · no API key yet"
        case .searchProfile:
            return "Titles, skills and pay you are aiming for"
        case .integrations:
            let calendar = GoogleCalendarConnection.shared.isConnected(to: calendarAccounts.first) ? "Google Calendar connected" : "Google Calendar not connected"
            return networkImports.isEmpty ? "\(calendar) · no LinkedIn import" : "\(calendar) · LinkedIn imported"
        case .claude:
            return "Assistants that update Pipeline"
        case .notifications:
            guard vm.notificationsEnabled else { return "Reminders off" }
            let timing: String = switch vm.reminderTiming {
            case .dayBefore: "Reminders the day before"
            case .morningOf: "Reminders on the morning"
            case .both: "Reminders the day before and on the morning"
            }
            guard vm.weeklyDigestNotificationsEnabled else { return timing }
            let symbols = Calendar.current.weekdaySymbols
            let day = symbols.indices.contains(vm.weeklyDigestWeekday - 1) ? symbols[vm.weeklyDigestWeekday - 1] : symbols[0]
            return "\(timing) · digest on \(day)"
        case .appearance:
            return "\(vm.appearanceMode.rawValue) · \(vm.lightThemeStyle.displayName) and \(vm.darkThemeStyle.displayName)"
        case .privacy, .about:
            return "App lock \(vm.appLockEnabled ? "on" : "off") · iCloud sync \(vm.cloudSyncEnabled ? "on" : "off")"
        }
    }
}

private struct ToolkitRow: View {
    let icon: AppIcon
    let title: String
    let subtitle: String
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        CardRow {
            Icon(icon).foregroundStyle(DS.Colors.ink)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).typography(.headline).foregroundStyle(DS.Colors.ink)
                Text(subtitle).typography(.body).foregroundStyle(DS.Colors.ink2).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if isEnabled {
                Icon(.forward, size: 16).foregroundStyle(DS.Colors.ink3)
            }
        }
        .opacity(isEnabled ? 1 : 0.5)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
#endif
