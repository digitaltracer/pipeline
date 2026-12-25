import SwiftUI
import SwiftData
import PipelineKit

// MARK: - Development Flag
// Set to false to hide/disable CloudKit sync controls and force local-only storage.
// Useful when signing does not include iCloud capabilities.
private let cloudSyncSupportedInThisBuild = true

@main
struct PipelineApp: App {
    let modelContainer: ModelContainer
    @State private var settingsViewModel: SettingsViewModel
    @State private var appLockCoordinator: AppLockCoordinator
    @State private var onboardingStore = OnboardingStore()

    init() {
        #if DEBUG
        CloudSchema.runIfAsked()
        #endif
        // Migrate legacy store to App Group container before opening
        SharedContainer.migrateStoreIfNeeded()
        #if DEBUG && targetEnvironment(simulator)
        if !UITestSupport.usesShareTour { SharePanelTour.end() }
        #endif

        // Pull any iCloud-synced preferences into UserDefaults BEFORE any
        // view model reads them, and seed the cloud store with already-set
        // local values on first launch after upgrade.
        SettingsSyncCoordinator.shared.start()

        CloudSyncMonitor.shared.start()
        do {
            let storedSyncPreference = UserDefaults.standard.object(
                forKey: Constants.UserDefaultsKeys.cloudSyncEnabled
            ) as? Bool

            let preferredSyncEnabled = cloudSyncSupportedInThisBuild && (storedSyncPreference ?? true)

            let container: ModelContainer
            let syncEnabledAtLaunch: Bool

            if UITestSupport.usesIsolatedStore {
                #if DEBUG
                NotificationService.isSuppressed = true
                GoogleCalendarStandIn.install()
                if UITestSupport.usesCannedAI {
                    CannedAI.install()
                    // The walk opens the app again within seconds.
                    AIRetryState.firstPause = 2
                }
                #endif
                if let shareTour = try UITestSupport.shareTourContainer() {
                    container = shareTour
                } else {
                    container = try SharedContainer.makeInMemoryModelContainer()
                    UITestSupport.seedSampleData(in: ModelContext(container))
                }
                syncEnabledAtLaunch = false
            } else if preferredSyncEnabled {
                do {
                    container = try SharedContainer.makeModelContainer(
                        cloudKitDatabase: .private(Constants.iCloud.containerID)
                    )
                    syncEnabledAtLaunch = true
                    UserDefaults.standard.removeObject(forKey: Constants.UserDefaultsKeys.cloudSyncStartupError)
                } catch {
                    // If CloudKit setup is invalid for the current signing profile, keep the app usable.
                    container = try SharedContainer.makeModelContainer(
                        cloudKitDatabase: .none
                    )
                    syncEnabledAtLaunch = false
                    let detailedMessage = Self.cloudSyncStartupErrorMessage(for: error)
                    UserDefaults.standard.set(
                        detailedMessage,
                        forKey: Constants.UserDefaultsKeys.cloudSyncStartupError
                    )
                    print("CloudKit initialization failed; using local storage only.\n\(detailedMessage)")
                }
            } else {
                container = try SharedContainer.makeModelContainer(
                    cloudKitDatabase: .none
                )
                syncEnabledAtLaunch = false
                UserDefaults.standard.removeObject(forKey: Constants.UserDefaultsKeys.cloudSyncStartupError)
            }

            self.modelContainer = container
            GoogleCalendarImportCoordinator.shared.loadSavedSignIn()

            let migrationContext = ModelContext(container)
            _ = try? ApplicationTimelineMigrationService.migrateLegacyInterviewLogs(in: migrationContext)
            _ = try? JobSearchCycleMigrationService.backfillImportedCycleIfNeeded(in: migrationContext)
            _ = try? CompanyLinkingService.backfillApplicationsIfNeeded(in: migrationContext)

            let settingsViewModel = SettingsViewModel(
                cloudSyncSupported: cloudSyncSupportedInThisBuild,
                cloudSyncEnabledAtLaunch: syncEnabledAtLaunch
            )
            settingsViewModel.usageContext = container.mainContext
            _settingsViewModel = State(initialValue: settingsViewModel)
            let appLockCoordinator = AppLockCoordinator(settingsViewModel: settingsViewModel)
            _appLockCoordinator = State(initialValue: appLockCoordinator)
            ClaudeConnectorService.shared.configure(container: container, appLock: appLockCoordinator)
            PipelineIntentStore.configure(container: container)

            NotificationService.shared.registerCategories()
            #if os(macOS)
            CursorCoordinator.shared.start()
            #endif
        } catch {
            fatalError("Could not initialize ModelContainer: \(error)")
        }
    }

    var body: some Scene {
        WindowGroup {
            AppLockRootView {
                ContentView(
                    settingsViewModel: settingsViewModel,
                    onboardingStore: onboardingStore
                )
            }
            .environment(appLockCoordinator)
            .inkSwitchOnPhone()
            .onOpenURL { url in
                if PipelineImportCoordinator.handlesURL(url) {
                    Task { @MainActor in PipelineImportCoordinator.open(url) }
                } else if !GoogleCalendarConfiguration.handleSignInURL(url) {
                    Task { @MainActor in
                        if url.scheme == "pipeline", url.host == "job-imports" {
                            NotificationCenter.default.post(name: .pipelinePendingJobImportDidChange, object: nil)
                        }
                        NotificationService.shared.handleDeepLinkURL(url)
                    }
                }
            }
        }
        .modelContainer(modelContainer)
        #if os(macOS)
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1500, height: 860)
        .commands {
            CommandGroup(replacing: .newItem) {
                NewApplicationCommand()
            }
            CommandGroup(after: .pasteboard) {
                PasteImportCommand()
            }
        }
        #endif

        #if os(macOS)
        Settings {
            AppLockRootView {
                SettingsWindowView(
                    viewModel: settingsViewModel,
                    onReplayOnboarding: {
                        onboardingStore.presentIntro(force: true)
                    },
                    onboardingGuidanceMuted: Binding(
                        get: { onboardingStore.guidanceMuted },
                        set: { onboardingStore.guidanceMuted = $0 }
                    )
                )
                .modelContainer(modelContainer)
                .privacySensitive()
            }
            .environment(appLockCoordinator)
            .preferredColorScheme(settingsViewModel.getColorScheme())
            .id("\(settingsViewModel.darkThemeStyle.rawValue)-\(settingsViewModel.lightThemeStyle.rawValue)")
        }
        #endif
    }

    private static func cloudSyncStartupErrorMessage(for error: Error) -> String {
        let lines = collectErrorLines(from: error as NSError, depth: 0)
        let deduped = Array(NSOrderedSet(array: lines)) as? [String] ?? lines
        let joined = deduped.joined(separator: "\n")
        return joined.isEmpty ? "CloudKit could not start for this launch." : joined
    }

    private static func collectErrorLines(from nsError: NSError, depth: Int) -> [String] {
        let indent = String(repeating: "  ", count: depth)
        var lines: [String] = []

        lines.append("\(indent)[\(nsError.domain) \(nsError.code)] \(nsError.localizedDescription)")
        if let reason = nsError.localizedFailureReason?.trimmingCharacters(in: .whitespacesAndNewlines),
           !reason.isEmpty {
            lines.append("\(indent)Reason: \(reason)")
        }
        if let suggestion = nsError.localizedRecoverySuggestion?.trimmingCharacters(in: .whitespacesAndNewlines),
           !suggestion.isEmpty {
            lines.append("\(indent)Suggestion: \(suggestion)")
        }

        let skippedUserInfoKeys: Set<String> = [
            NSLocalizedDescriptionKey,
            NSLocalizedFailureReasonErrorKey,
            NSLocalizedRecoverySuggestionErrorKey,
            NSUnderlyingErrorKey,
            "NSMultipleUnderlyingErrorsKey"
        ]
        for (key, value) in nsError.userInfo where !skippedUserInfoKeys.contains(key) {
            lines.append("\(indent)\(key): \(value)")
        }

        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError {
            lines.append(contentsOf: collectErrorLines(from: underlying, depth: depth + 1))
        }
        if let siblings = nsError.userInfo["NSMultipleUnderlyingErrorsKey"] as? [NSError] {
            for sibling in siblings {
                lines.append(contentsOf: collectErrorLines(from: sibling, depth: depth + 1))
            }
        }

        return lines
    }
}

/// Opens the new-application sheet; published only while the window can take it.
struct NewApplicationAction {
    let perform: () -> Void
}

private struct NewApplicationActionKey: FocusedValueKey {
    typealias Value = NewApplicationAction
}

extension FocusedValues {
    var newApplicationAction: NewApplicationAction? {
        get { self[NewApplicationActionKey.self] }
        set { self[NewApplicationActionKey.self] = newValue }
    }
}

#if os(macOS)
/// File > New Application (⌘N), in place of New Window. Disabled while the app is locked or the tour is showing.
private struct NewApplicationCommand: View {
    @FocusedValue(\.newApplicationAction) private var action

    var body: some View {
        Button("New Application") { action?.perform() }
            .keyboardShortcut("n", modifiers: .command)
            .disabled(action == nil)
    }
}
#endif

