import Foundation
import Observation
import PipelineKit

enum OnboardingAction: Hashable {
    case addApplication
    case openAISettings
    case openResumeWorkspace
    case openIntegrations
    case openDashboard
    case replayTour
}

struct OnboardingChecklistItem: Identifiable, Hashable {
    let id: String
    let title: String
    let detail: String
    let action: OnboardingAction
    let isComplete: Bool
    let isRequired: Bool
}

struct OnboardingProgress: Hashable {
    let applicationCount: Int
    let hasApplication: Bool
    let hasConfiguredAI: Bool
    let hasSavedResume: Bool
    let guidanceMuted: Bool
    let hasCompletedIntro: Bool

    var isSetupComplete: Bool {
        hasApplication && hasConfiguredAI && hasSavedResume
    }

    var shouldShowSetupGuidance: Bool {
        !guidanceMuted && !isSetupComplete
    }

    var completedRequiredCount: Int {
        requiredItems.filter(\.isComplete).count
    }

    var totalRequiredCount: Int {
        requiredItems.count
    }

    var progressLabel: String {
        "\(completedRequiredCount)/\(totalRequiredCount) complete"
    }

    var summary: String {
        if isSetupComplete {
            return "Core setup is complete. Replay the guided tour any time from Settings."
        }

        if hasApplication {
            return "You have live data now. Finish AI and resume setup to unlock the strongest workflows."
        }

        return "Start with one real application, then wire up AI and your master resume when you are ready."
    }

    var requiredItems: [OnboardingChecklistItem] {
        [
            OnboardingChecklistItem(
                id: "application",
                title: hasApplication ? "First application added" : "Add your first application",
                detail: hasApplication
                    ? "\(applicationCount) application\(applicationCount == 1 ? "" : "s") in the workspace."
                    : "Create one real application to light up Today, Pipeline and Insights.",
                action: .addApplication,
                isComplete: hasApplication,
                isRequired: true
            ),
            OnboardingChecklistItem(
                id: "ai",
                title: hasConfiguredAI ? "AI provider configured" : "Configure AI parsing",
                detail: hasConfiguredAI
                    ? "Job parsing, resume tailoring, and offer analysis can use your configured provider."
                    : "Add at least one provider API key so Pipeline can parse jobs and power AI workflows.",
                action: .openAISettings,
                isComplete: hasConfiguredAI,
                isRequired: true
            ),
            OnboardingChecklistItem(
                id: "resume",
                title: hasSavedResume ? "Master resume saved" : "Import or draft your master resume",
                detail: hasSavedResume
                    ? "Resume tailoring can work from your saved master revision."
                    : "Save one master resume revision so tailoring and ATS checks have a base document.",
                action: .openResumeWorkspace,
                isComplete: hasSavedResume,
                isRequired: true
            )
        ]
    }

    var optionalItems: [OnboardingChecklistItem] {
        [
            OnboardingChecklistItem(
                id: "integrations",
                title: "Review integrations",
                detail: "Connect the extension and workflow integrations when you want faster capture and richer automation.",
                action: .openIntegrations,
                isComplete: false,
                isRequired: false
            )
        ]
    }

    var nextRecommendedAction: OnboardingAction {
        requiredItems.first(where: { !$0.isComplete })?.action ?? .openDashboard
    }

    static let preview = OnboardingProgress(
        applicationCount: 0,
        hasApplication: false,
        hasConfiguredAI: false,
        hasSavedResume: false,
        guidanceMuted: false,
        hasCompletedIntro: false
    )
}

@Observable
final class OnboardingStore {
    var isPresentingIntro = false
    var guidanceMuted: Bool {
        didSet {
            SettingsSyncCoordinator.shared.setSyncable(
                guidanceMuted,
                forKey: Constants.UserDefaultsKeys.onboardingGuidanceMuted
            )
        }
    }

    var hasCompletedIntro: Bool {
        didSet {
            SettingsSyncCoordinator.shared.setSyncable(
                hasCompletedIntro,
                forKey: Constants.UserDefaultsKeys.hasCompletedOnboarding
            )
        }
    }

    var lastSeenVersion: String {
        didSet {
            SettingsSyncCoordinator.shared.setSyncable(
                lastSeenVersion,
                forKey: Constants.UserDefaultsKeys.onboardingLastSeenVersion
            )
        }
    }

    private let defaults: UserDefaults
    private var remoteChangeObserver: NSObjectProtocol?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.guidanceMuted = defaults.bool(forKey: Constants.UserDefaultsKeys.onboardingGuidanceMuted)
        self.hasCompletedIntro = defaults.bool(forKey: Constants.UserDefaultsKeys.hasCompletedOnboarding)
        self.lastSeenVersion = defaults.string(forKey: Constants.UserDefaultsKeys.onboardingLastSeenVersion) ?? ""

        self.remoteChangeObserver = NotificationCenter.default.addObserver(
            forName: .settingsDidChangeRemotely,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let changedKeys = Set((notification.userInfo?["changedKeys"] as? [String]) ?? [])
            self?.rehydrate(changedKeys: changedKeys)
        }
    }

    deinit {
        if let observer = remoteChangeObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    private func rehydrate(changedKeys: Set<String>) {
        if changedKeys.contains(Constants.UserDefaultsKeys.onboardingGuidanceMuted) {
            let remote = defaults.bool(forKey: Constants.UserDefaultsKeys.onboardingGuidanceMuted)
            if guidanceMuted != remote { guidanceMuted = remote }
        }
        if changedKeys.contains(Constants.UserDefaultsKeys.hasCompletedOnboarding) {
            let remote = defaults.bool(forKey: Constants.UserDefaultsKeys.hasCompletedOnboarding)
            if hasCompletedIntro != remote { hasCompletedIntro = remote }
        }
        if changedKeys.contains(Constants.UserDefaultsKeys.onboardingLastSeenVersion) {
            let remote = defaults.string(forKey: Constants.UserDefaultsKeys.onboardingLastSeenVersion) ?? ""
            if lastSeenVersion != remote { lastSeenVersion = remote }
        }
    }

    func presentIntroIfNeeded() {
        guard !hasCompletedIntro, !isPresentingIntro else { return }
        isPresentingIntro = true
    }

    func presentIntro(force: Bool = false) {
        guard force || !hasCompletedIntro else { return }
        lastSeenVersion = Constants.App.version
        isPresentingIntro = true
    }

    func completeIntro() {
        hasCompletedIntro = true
        lastSeenVersion = Constants.App.version
        isPresentingIntro = false
    }

    func skipIntro() {
        completeIntro()
    }

    func muteGuidance() {
        guidanceMuted = true
    }

    func restoreGuidance() {
        guidanceMuted = false
    }
}
