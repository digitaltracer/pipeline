import Foundation
import SwiftUI
import PipelineKit
import SwiftData

@Observable
final class SettingsViewModel {
    enum APIKeyValidationError: LocalizedError {
        case emptyKey
        case noCompatibleModels
        case noModel(AIJob)

        var errorDescription: String? {
            switch self {
            case .emptyKey:
                return "API key cannot be empty."
            case .noCompatibleModels:
                return "No compatible models were returned for this key."
            case .noModel(let job):
                return "\(job.title) has no AI model yet. Choose one in Settings › AI providers."
            }
        }
    }

    private enum StorageKeys {
        static let appearanceMode = "appearanceMode"
        static let darkThemeStyle = DarkThemeStyle.userDefaultsKey
        static let lightThemeStyle = LightThemeStyle.userDefaultsKey
        static let cloudSyncEnabled = Constants.UserDefaultsKeys.cloudSyncEnabled
        static let cloudSyncStartupError = Constants.UserDefaultsKeys.cloudSyncStartupError
        static let appLockEnabled = Constants.UserDefaultsKeys.appLockEnabled
        static let hiddenStatusesInAllApplications = "hiddenStatusesInAllApplications"

        static let notificationsEnabled = "notificationsEnabled"
        static let reminderTiming = "reminderTiming"
        static let weeklyDigestNotificationsEnabled = Constants.UserDefaultsKeys.weeklyDigestNotificationsEnabled
        static let weeklyDigestWeekday = Constants.UserDefaultsKeys.weeklyDigestWeekday
        static let weeklyDigestHour = Constants.UserDefaultsKeys.weeklyDigestHour
        static let weeklyDigestMinute = Constants.UserDefaultsKeys.weeklyDigestMinute
        static let applyQueueDailyTarget = Constants.UserDefaultsKeys.applyQueueDailyTarget
        static let applyQueueNotificationHour = Constants.UserDefaultsKeys.applyQueueNotificationHour
        static let applyQueueNotificationMinute = Constants.UserDefaultsKeys.applyQueueNotificationMinute
        static let snoozedTodaySuggestions = Constants.UserDefaultsKeys.snoozedTodaySuggestions
        static let analyticsBaseCurrency = Constants.UserDefaultsKeys.analyticsBaseCurrency
        static let jobMatchPreferredCurrency = "jobMatchPreferredCurrency"
        static let jobMatchPreferredSalaryMinText = "jobMatchPreferredSalaryMinText"
        static let jobMatchPreferredSalaryMaxText = "jobMatchPreferredSalaryMaxText"
        static let jobMatchAllowedWorkModes = "jobMatchAllowedWorkModes"
        static let jobMatchPreferredLocations = "jobMatchPreferredLocations"
        static let discoverySearchProfile = Constants.UserDefaultsKeys.discoverySearchProfile
        static let discoveryRemotiveEnabled = Constants.UserDefaultsKeys.discoveryRemotiveEnabled
        static let discoveryRemoteOKEnabled = Constants.UserDefaultsKeys.discoveryRemoteOKEnabled
        static let discoveryHackerNewsEnabled = Constants.UserDefaultsKeys.discoveryHackerNewsEnabled
        static let discoveryAdzunaEnabled = Constants.UserDefaultsKeys.discoveryAdzunaEnabled
        static let discoveryAdzunaCountry = Constants.UserDefaultsKeys.discoveryAdzunaCountry
    }

    private static let modelCatalogRefreshInterval: TimeInterval = 60 * 60 * 24
    private let sharedDefaults = UserDefaults(suiteName: SharedContainer.appGroupID)
    private var remoteChangeObserver: NSObjectProtocol?

    // MARK: - Appearance

    var appearanceMode: AppearanceMode {
        didSet {
            SettingsSyncCoordinator.shared.setSyncable(appearanceMode.rawValue, forKey: StorageKeys.appearanceMode)
        }
    }

    var darkThemeStyle: DarkThemeStyle {
        didSet {
            DarkThemeStyle.setCurrent(darkThemeStyle)
        }
    }

    var lightThemeStyle: LightThemeStyle {
        didSet {
            LightThemeStyle.setCurrent(lightThemeStyle)
        }
    }

    // MARK: - AI providers

    /// Saved keys and the model each job uses. Change it through the methods below, which also save it.
    private(set) var aiSetup = AISetup()
    /// Keys whose model list is being fetched, and what went wrong with the last fetch.
    private(set) var refreshingConnections: Set<UUID> = []
    private(set) var modelListErrors: [UUID: String] = [:]
    /// What the checks of this session found, by model and task.
    private(set) var aiChecks: [AIModelTask: AICheckState] = [:]
    /// Where the checks' small cost is recorded.
    var usageContext: ModelContext?
    /// Set while the Keychain can't be read, so the pane doesn't offer to start over.
    private(set) var aiSetupError: String?
    private let aiStore = SettingsViewModel.makeAIStore()

    private var hiddenStatusesInAllApplications: [String] {
        didSet {
            SettingsSyncCoordinator.shared.setSyncable(
                hiddenStatusesInAllApplications,
                forKey: StorageKeys.hiddenStatusesInAllApplications
            )
        }
    }

    // MARK: - Notifications

    var notificationsEnabled: Bool {
        didSet {
            SettingsSyncCoordinator.shared.setSyncable(notificationsEnabled, forKey: StorageKeys.notificationsEnabled)
            sharedDefaults?.set(notificationsEnabled, forKey: StorageKeys.notificationsEnabled)
        }
    }

    var reminderTiming: ReminderTiming {
        didSet {
            SettingsSyncCoordinator.shared.setSyncable(reminderTiming.rawValue, forKey: StorageKeys.reminderTiming)
        }
    }

    var weeklyDigestNotificationsEnabled: Bool {
        didSet {
            SettingsSyncCoordinator.shared.setSyncable(
                weeklyDigestNotificationsEnabled,
                forKey: StorageKeys.weeklyDigestNotificationsEnabled
            )
        }
    }

    var weeklyDigestWeekday: Int {
        didSet {
            SettingsSyncCoordinator.shared.setSyncable(weeklyDigestWeekday, forKey: StorageKeys.weeklyDigestWeekday)
        }
    }

    var weeklyDigestHour: Int {
        didSet {
            SettingsSyncCoordinator.shared.setSyncable(weeklyDigestHour, forKey: StorageKeys.weeklyDigestHour)
        }
    }

    var weeklyDigestMinute: Int {
        didSet {
            SettingsSyncCoordinator.shared.setSyncable(weeklyDigestMinute, forKey: StorageKeys.weeklyDigestMinute)
        }
    }

    var applyQueueDailyTarget: Int {
        didSet {
            SettingsSyncCoordinator.shared.setSyncable(applyQueueDailyTarget, forKey: StorageKeys.applyQueueDailyTarget)
            sharedDefaults?.set(applyQueueDailyTarget, forKey: StorageKeys.applyQueueDailyTarget)
        }
    }

    /// Today suggestions put off with "Not now": application id → when they may return.
    private(set) var snoozedTodaySuggestions: [String: Date] = SettingsViewModel.loadSnoozedTodaySuggestions()

    func snoozeTodaySuggestion(for application: JobApplication, now: Date = Date()) {
        let end = Calendar.current.date(byAdding: .day, value: QuietDaySuggestionService.snoozeDays, to: now) ?? now
        snoozedTodaySuggestions = snoozedTodaySuggestions.filter { $0.value > now }
        snoozedTodaySuggestions[application.id.uuidString] = end
        guard !UITestSupport.usesIsolatedStore else { return }
        SettingsSyncCoordinator.shared.setSyncable(
            snoozedTodaySuggestions.mapValues(\.timeIntervalSince1970), forKey: StorageKeys.snoozedTodaySuggestions
        )
    }

    private static func loadSnoozedTodaySuggestions() -> [String: Date] {
        guard !UITestSupport.usesIsolatedStore else { return [:] }
        return loadTimestampDictionary(forKey: StorageKeys.snoozedTodaySuggestions).mapValues(Date.init(timeIntervalSince1970:))
    }

    var applyQueueNotificationHour: Int {
        didSet {
            SettingsSyncCoordinator.shared.setSyncable(
                applyQueueNotificationHour,
                forKey: StorageKeys.applyQueueNotificationHour
            )
            sharedDefaults?.set(applyQueueNotificationHour, forKey: StorageKeys.applyQueueNotificationHour)
        }
    }

    var applyQueueNotificationMinute: Int {
        didSet {
            SettingsSyncCoordinator.shared.setSyncable(
                applyQueueNotificationMinute,
                forKey: StorageKeys.applyQueueNotificationMinute
            )
            sharedDefaults?.set(applyQueueNotificationMinute, forKey: StorageKeys.applyQueueNotificationMinute)
        }
    }

    var analyticsBaseCurrency: Currency {
        didSet {
            SettingsSyncCoordinator.shared.setSyncable(
                analyticsBaseCurrency.rawValue,
                forKey: StorageKeys.analyticsBaseCurrency
            )
        }
    }

    var jobMatchPreferredCurrency: Currency {
        didSet {
            SettingsSyncCoordinator.shared.setSyncable(
                jobMatchPreferredCurrency.rawValue,
                forKey: StorageKeys.jobMatchPreferredCurrency
            )
            shareDiscoverySettings()
        }
    }

    var jobMatchPreferredSalaryMinText: String {
        didSet {
            SettingsSyncCoordinator.shared.setSyncable(
                jobMatchPreferredSalaryMinText,
                forKey: StorageKeys.jobMatchPreferredSalaryMinText
            )
            shareDiscoverySettings()
        }
    }

    var jobMatchPreferredSalaryMaxText: String {
        didSet {
            SettingsSyncCoordinator.shared.setSyncable(
                jobMatchPreferredSalaryMaxText,
                forKey: StorageKeys.jobMatchPreferredSalaryMaxText
            )
            shareDiscoverySettings()
        }
    }

    private var jobMatchAllowedWorkModesRawValues: [String] {
        didSet {
            SettingsSyncCoordinator.shared.setSyncable(
                jobMatchAllowedWorkModesRawValues,
                forKey: StorageKeys.jobMatchAllowedWorkModes
            )
            shareDiscoverySettings()
        }
    }

    private var jobMatchPreferredLocations: [String] {
        didSet {
            SettingsSyncCoordinator.shared.setSyncable(
                jobMatchPreferredLocations,
                forKey: StorageKeys.jobMatchPreferredLocations
            )
            shareDiscoverySettings()
        }
    }

    private(set) var discoverySearchProfile: DiscoverySearchProfile {
        didSet {
            SettingsSyncCoordinator.shared.setSyncable(
                discoverySearchProfile.storageData(),
                forKey: StorageKeys.discoverySearchProfile
            )
            shareDiscoverySettings()
        }
    }

    var discoveryRemotiveEnabled: Bool {
        didSet {
            SettingsSyncCoordinator.shared.setSyncable(discoveryRemotiveEnabled, forKey: StorageKeys.discoveryRemotiveEnabled)
            shareDiscoverySettings()
        }
    }

    var discoveryRemoteOKEnabled: Bool {
        didSet {
            SettingsSyncCoordinator.shared.setSyncable(discoveryRemoteOKEnabled, forKey: StorageKeys.discoveryRemoteOKEnabled)
            shareDiscoverySettings()
        }
    }

    var discoveryHackerNewsEnabled: Bool {
        didSet {
            SettingsSyncCoordinator.shared.setSyncable(discoveryHackerNewsEnabled, forKey: StorageKeys.discoveryHackerNewsEnabled)
            shareDiscoverySettings()
        }
    }

    var discoveryAdzunaEnabled: Bool {
        didSet {
            SettingsSyncCoordinator.shared.setSyncable(discoveryAdzunaEnabled, forKey: StorageKeys.discoveryAdzunaEnabled)
            shareDiscoverySettings()
        }
    }

    var discoveryAdzunaCountry: String {
        didSet {
            SettingsSyncCoordinator.shared.setSyncable(discoveryAdzunaCountry, forKey: StorageKeys.discoveryAdzunaCountry)
            shareDiscoverySettings()
        }
    }

    /// Whether this device's Keychain holds an Adzuna app ID and key; the values never leave it.
    private(set) var hasAdzunaCredentials: Bool

    var hasEnabledDiscoverySearchSources: Bool {
        discoveryRemotiveEnabled || discoveryRemoteOKEnabled || discoveryHackerNewsEnabled || discoveryAdzunaEnabled
    }

    /// Reads the Keychain, so call it when a run starts rather than from a view body.
    var adzunaSearchSource: AdzunaSearchSource? {
        guard discoveryAdzunaEnabled else { return nil }
        return AdzunaSearchSource(credentials: Self.usesKeychain ? AdzunaCredentialStore.load() : nil, countryCode: discoveryAdzunaCountry)
    }

    var discoverySettingsSnapshot: DiscoverySettingsSnapshot {
        DiscoverySettingsSnapshot(
            profile: discoverySearchProfile,
            preferences: jobMatchPreferences,
            remotiveEnabled: discoveryRemotiveEnabled,
            remoteOKEnabled: discoveryRemoteOKEnabled,
            hackerNewsEnabled: discoveryHackerNewsEnabled,
            adzunaEnabled: discoveryAdzunaEnabled,
            adzunaCountry: discoveryAdzunaCountry
        )
    }

    /// What the iPhone share panel needs to know; an extension can't read these settings itself.
    var sharePanelSettings: SharePanelSettings {
        SharePanelSettings(
            routes: aiSetup.candidates(for: .reading).compactMap { choice in
                aiSetup.connection(choice.connectionID).map {
                    SharedAIRoute(connectionID: $0.id, provider: $0.provider, model: choice.model, address: $0.address)
                }
            },
            preferences: jobMatchPreferences,
            isAppLockOn: appLockEnabled || UITestSupport.sharesWithAppLock,
            appearanceMode: appearanceMode.rawValue,
            lightThemeStyle: lightThemeStyle.rawValue,
            darkThemeStyle: darkThemeStyle.rawValue
        )
    }

    /// Keeps the app-group copy current for discovery runs outside the app.
    private func shareDiscoverySettings() {
        discoverySettingsSnapshot.save()
    }

    func saveAdzunaCredentials(appID: String, appKey: String) throws {
        guard Self.usesKeychain else { return }
        try AdzunaCredentialStore.save(AdzunaCredentials(appID: appID, appKey: appKey))
        hasAdzunaCredentials = AdzunaCredentialStore.load() != nil
    }

    func clearAdzunaCredentials() throws {
        guard Self.usesKeychain else { return }
        try AdzunaCredentialStore.clear()
        hasAdzunaCredentials = false
    }

    // MARK: - Security

    var appLockEnabled: Bool {
        didSet {
            UserDefaults.standard.set(appLockEnabled, forKey: StorageKeys.appLockEnabled)
        }
    }

    // MARK: - Sync

    let cloudSyncSupported: Bool
    let cloudSyncEnabledAtLaunch: Bool
    let cloudSyncStartupError: String?

    var cloudSyncEnabled: Bool {
        didSet {
            UserDefaults.standard.set(cloudSyncEnabled, forKey: StorageKeys.cloudSyncEnabled)
            if !cloudSyncEnabled {
                UserDefaults.standard.removeObject(forKey: StorageKeys.cloudSyncStartupError)
            }
        }
    }

    var cloudSyncNeedsRestart: Bool {
        cloudSyncEnabled != cloudSyncEnabledAtLaunch && cloudSyncStartupError == nil
    }

    var cloudSyncFailedToStartAtLaunch: Bool {
        cloudSyncEnabled && !cloudSyncEnabledAtLaunch && cloudSyncStartupError != nil
    }

    // MARK: - Initialization

    init(
        cloudSyncSupported: Bool = true,
        cloudSyncEnabledAtLaunch: Bool? = nil
    ) {
        self.cloudSyncSupported = cloudSyncSupported
        let storedCloudSyncPreference = UserDefaults.standard.object(forKey: StorageKeys.cloudSyncEnabled) as? Bool
        let initialCloudSyncEnabled = cloudSyncSupported ? (storedCloudSyncPreference ?? true) : false
        self.cloudSyncEnabled = initialCloudSyncEnabled
        self.cloudSyncEnabledAtLaunch = cloudSyncEnabledAtLaunch ?? initialCloudSyncEnabled
        if cloudSyncSupported && initialCloudSyncEnabled {
            self.cloudSyncStartupError = UserDefaults.standard.string(forKey: StorageKeys.cloudSyncStartupError)
        } else {
            self.cloudSyncStartupError = nil
        }

        if let rawValue = UserDefaults.standard.string(forKey: StorageKeys.appearanceMode),
           let mode = AppearanceMode(rawValue: rawValue) {
            self.appearanceMode = mode
        } else {
            self.appearanceMode = .system
        }

        if let rawValue = UserDefaults.standard.string(forKey: StorageKeys.darkThemeStyle),
           let style = DarkThemeStyle(rawValue: rawValue) {
            self.darkThemeStyle = style
        } else {
            self.darkThemeStyle = .coolBlue
        }

        if let rawValue = UserDefaults.standard.string(forKey: StorageKeys.lightThemeStyle),
           let style = LightThemeStyle(rawValue: rawValue) {
            self.lightThemeStyle = style
        } else {
            self.lightThemeStyle = .classic
        }

        self.hiddenStatusesInAllApplications = UserDefaults.standard.stringArray(
            forKey: StorageKeys.hiddenStatusesInAllApplications
        ) ?? []

        self.notificationsEnabled = UserDefaults.standard.bool(forKey: StorageKeys.notificationsEnabled)

        if let rawValue = UserDefaults.standard.string(forKey: StorageKeys.reminderTiming),
           let timing = ReminderTiming(rawValue: rawValue) {
            self.reminderTiming = timing
        } else {
            self.reminderTiming = .dayBefore
        }

        self.weeklyDigestNotificationsEnabled = UserDefaults.standard.bool(
            forKey: StorageKeys.weeklyDigestNotificationsEnabled
        )

        let storedWeekday = UserDefaults.standard.integer(forKey: StorageKeys.weeklyDigestWeekday)
        self.weeklyDigestWeekday = (1...7).contains(storedWeekday) ? storedWeekday : WeeklyDigestSchedule.sundayEvening.weekday

        let storedHour = UserDefaults.standard.integer(forKey: StorageKeys.weeklyDigestHour)
        self.weeklyDigestHour = (0...23).contains(storedHour) ? storedHour : WeeklyDigestSchedule.sundayEvening.hour

        let storedMinute = UserDefaults.standard.integer(forKey: StorageKeys.weeklyDigestMinute)
        self.weeklyDigestMinute = (0...59).contains(storedMinute) ? storedMinute : WeeklyDigestSchedule.sundayEvening.minute

        let storedDailyTarget = UserDefaults.standard.integer(forKey: StorageKeys.applyQueueDailyTarget)
        self.applyQueueDailyTarget = (1...12).contains(storedDailyTarget) ? storedDailyTarget : ApplyQueueService.defaultDailyTarget

        let storedQueueHour = UserDefaults.standard.integer(forKey: StorageKeys.applyQueueNotificationHour)
        self.applyQueueNotificationHour = (0...23).contains(storedQueueHour) ? storedQueueHour : 9

        let storedQueueMinute = UserDefaults.standard.integer(forKey: StorageKeys.applyQueueNotificationMinute)
        self.applyQueueNotificationMinute = (0...59).contains(storedQueueMinute) ? storedQueueMinute : 0

        if let rawValue = UserDefaults.standard.string(forKey: StorageKeys.analyticsBaseCurrency),
           let currency = Currency(rawValue: rawValue) {
            self.analyticsBaseCurrency = currency
        } else {
            self.analyticsBaseCurrency = .usd
        }

        if let rawValue = UserDefaults.standard.string(forKey: StorageKeys.jobMatchPreferredCurrency),
           let currency = Currency(rawValue: rawValue) {
            self.jobMatchPreferredCurrency = currency
        } else {
            self.jobMatchPreferredCurrency = .usd
        }

        self.jobMatchPreferredSalaryMinText = UserDefaults.standard.string(
            forKey: StorageKeys.jobMatchPreferredSalaryMinText
        ) ?? ""
        self.jobMatchPreferredSalaryMaxText = UserDefaults.standard.string(
            forKey: StorageKeys.jobMatchPreferredSalaryMaxText
        ) ?? ""
        self.jobMatchAllowedWorkModesRawValues = UserDefaults.standard.stringArray(
            forKey: StorageKeys.jobMatchAllowedWorkModes
        ) ?? JobMatchWorkMode.allCases.map(\.rawValue)
        self.jobMatchPreferredLocations = UserDefaults.standard.stringArray(
            forKey: StorageKeys.jobMatchPreferredLocations
        ) ?? []
        self.discoverySearchProfile = DiscoverySearchProfile(
            storageData: UserDefaults.standard.data(forKey: StorageKeys.discoverySearchProfile)
        ) ?? DiscoverySearchProfile()
        self.discoveryRemotiveEnabled = UserDefaults.standard.bool(forKey: StorageKeys.discoveryRemotiveEnabled)
        self.discoveryRemoteOKEnabled = UserDefaults.standard.bool(forKey: StorageKeys.discoveryRemoteOKEnabled)
        self.discoveryHackerNewsEnabled = UserDefaults.standard.bool(forKey: StorageKeys.discoveryHackerNewsEnabled)
        self.discoveryAdzunaEnabled = UserDefaults.standard.bool(forKey: StorageKeys.discoveryAdzunaEnabled)
        self.discoveryAdzunaCountry = UserDefaults.standard.string(forKey: StorageKeys.discoveryAdzunaCountry)
            ?? AdzunaSearchSource.defaultCountryCode
        self.hasAdzunaCredentials = Self.usesKeychain && AdzunaCredentialStore.load() != nil

        self.appLockEnabled = UserDefaults.standard.bool(forKey: StorageKeys.appLockEnabled)

        loadAISetup()
        syncSharedNotificationSettings()
        shareDiscoverySettings()

        self.remoteChangeObserver = NotificationCenter.default.addObserver(
            forName: .settingsDidChangeRemotely,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let changedKeys = (notification.userInfo?["changedKeys"] as? [String]) ?? []
            self?.rehydrate(changedKeys: Set(changedKeys))
        }
    }

    deinit {
        if let observer = remoteChangeObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    // MARK: - Methods

    func getColorScheme() -> ColorScheme? {
        switch appearanceMode {
        case .light: return .light
        case .dark: return .dark
        case .system: return nil
        }
    }

    private func rehydrate(changedKeys: Set<String>) {
        if changedKeys.contains(StorageKeys.appearanceMode) {
            if let rawValue = UserDefaults.standard.string(forKey: StorageKeys.appearanceMode),
               let mode = AppearanceMode(rawValue: rawValue) {
                if appearanceMode != mode { appearanceMode = mode }
            }
        }
        if changedKeys.contains(StorageKeys.darkThemeStyle) {
            DarkThemeStyle.reloadCurrentFromDefaults()
            if let rawValue = UserDefaults.standard.string(forKey: StorageKeys.darkThemeStyle),
               let style = DarkThemeStyle(rawValue: rawValue) {
                if darkThemeStyle != style { darkThemeStyle = style }
            }
        }
        if changedKeys.contains(StorageKeys.lightThemeStyle) {
            LightThemeStyle.reloadCurrentFromDefaults()
            if let rawValue = UserDefaults.standard.string(forKey: StorageKeys.lightThemeStyle),
               let style = LightThemeStyle(rawValue: rawValue) {
                if lightThemeStyle != style { lightThemeStyle = style }
            }
        }
        if changedKeys.contains(StorageKeys.hiddenStatusesInAllApplications) {
            let remote = UserDefaults.standard.stringArray(forKey: StorageKeys.hiddenStatusesInAllApplications) ?? []
            if hiddenStatusesInAllApplications != remote { hiddenStatusesInAllApplications = remote }
        }
        if changedKeys.contains(StorageKeys.notificationsEnabled) {
            let remote = UserDefaults.standard.bool(forKey: StorageKeys.notificationsEnabled)
            if notificationsEnabled != remote { notificationsEnabled = remote }
        }
        if changedKeys.contains(StorageKeys.reminderTiming) {
            if let rawValue = UserDefaults.standard.string(forKey: StorageKeys.reminderTiming),
               let timing = ReminderTiming(rawValue: rawValue) {
                if reminderTiming != timing { reminderTiming = timing }
            }
        }
        if changedKeys.contains(StorageKeys.weeklyDigestNotificationsEnabled) {
            let remote = UserDefaults.standard.bool(forKey: StorageKeys.weeklyDigestNotificationsEnabled)
            if weeklyDigestNotificationsEnabled != remote { weeklyDigestNotificationsEnabled = remote }
        }
        if changedKeys.contains(StorageKeys.weeklyDigestWeekday) {
            let raw = UserDefaults.standard.integer(forKey: StorageKeys.weeklyDigestWeekday)
            let remote = (1...7).contains(raw) ? raw : weeklyDigestWeekday
            if weeklyDigestWeekday != remote { weeklyDigestWeekday = remote }
        }
        if changedKeys.contains(StorageKeys.weeklyDigestHour) {
            let raw = UserDefaults.standard.integer(forKey: StorageKeys.weeklyDigestHour)
            let remote = (0...23).contains(raw) ? raw : weeklyDigestHour
            if weeklyDigestHour != remote { weeklyDigestHour = remote }
        }
        if changedKeys.contains(StorageKeys.weeklyDigestMinute) {
            let raw = UserDefaults.standard.integer(forKey: StorageKeys.weeklyDigestMinute)
            let remote = (0...59).contains(raw) ? raw : weeklyDigestMinute
            if weeklyDigestMinute != remote { weeklyDigestMinute = remote }
        }
        if changedKeys.contains(StorageKeys.applyQueueDailyTarget) {
            let raw = UserDefaults.standard.integer(forKey: StorageKeys.applyQueueDailyTarget)
            let remote = (1...12).contains(raw) ? raw : applyQueueDailyTarget
            if applyQueueDailyTarget != remote { applyQueueDailyTarget = remote }
        }
        if changedKeys.contains(StorageKeys.snoozedTodaySuggestions) {
            snoozedTodaySuggestions = Self.loadSnoozedTodaySuggestions()
        }
        if changedKeys.contains(StorageKeys.applyQueueNotificationHour) {
            let raw = UserDefaults.standard.integer(forKey: StorageKeys.applyQueueNotificationHour)
            let remote = (0...23).contains(raw) ? raw : applyQueueNotificationHour
            if applyQueueNotificationHour != remote { applyQueueNotificationHour = remote }
        }
        if changedKeys.contains(StorageKeys.applyQueueNotificationMinute) {
            let raw = UserDefaults.standard.integer(forKey: StorageKeys.applyQueueNotificationMinute)
            let remote = (0...59).contains(raw) ? raw : applyQueueNotificationMinute
            if applyQueueNotificationMinute != remote { applyQueueNotificationMinute = remote }
        }
        if changedKeys.contains(StorageKeys.analyticsBaseCurrency) {
            if let rawValue = UserDefaults.standard.string(forKey: StorageKeys.analyticsBaseCurrency),
               let currency = Currency(rawValue: rawValue) {
                if analyticsBaseCurrency != currency { analyticsBaseCurrency = currency }
            }
        }
        if changedKeys.contains(StorageKeys.jobMatchPreferredCurrency) {
            if let rawValue = UserDefaults.standard.string(forKey: StorageKeys.jobMatchPreferredCurrency),
               let currency = Currency(rawValue: rawValue) {
                if jobMatchPreferredCurrency != currency { jobMatchPreferredCurrency = currency }
            }
        }
        if changedKeys.contains(StorageKeys.jobMatchPreferredSalaryMinText) {
            let remote = UserDefaults.standard.string(forKey: StorageKeys.jobMatchPreferredSalaryMinText) ?? ""
            if jobMatchPreferredSalaryMinText != remote { jobMatchPreferredSalaryMinText = remote }
        }
        if changedKeys.contains(StorageKeys.jobMatchPreferredSalaryMaxText) {
            let remote = UserDefaults.standard.string(forKey: StorageKeys.jobMatchPreferredSalaryMaxText) ?? ""
            if jobMatchPreferredSalaryMaxText != remote { jobMatchPreferredSalaryMaxText = remote }
        }
        if changedKeys.contains(StorageKeys.jobMatchAllowedWorkModes) {
            let remote = UserDefaults.standard.stringArray(forKey: StorageKeys.jobMatchAllowedWorkModes)
                ?? JobMatchWorkMode.allCases.map(\.rawValue)
            if jobMatchAllowedWorkModesRawValues != remote { jobMatchAllowedWorkModesRawValues = remote }
        }
        if changedKeys.contains(StorageKeys.jobMatchPreferredLocations) {
            let remote = UserDefaults.standard.stringArray(forKey: StorageKeys.jobMatchPreferredLocations) ?? []
            if jobMatchPreferredLocations != remote { jobMatchPreferredLocations = remote }
        }
        if changedKeys.contains(StorageKeys.discoverySearchProfile) {
            let remote = DiscoverySearchProfile(
                storageData: UserDefaults.standard.data(forKey: StorageKeys.discoverySearchProfile)
            ) ?? DiscoverySearchProfile()
            if discoverySearchProfile != remote { discoverySearchProfile = remote }
        }
        if changedKeys.contains(StorageKeys.discoveryRemotiveEnabled) {
            let remote = UserDefaults.standard.bool(forKey: StorageKeys.discoveryRemotiveEnabled)
            if discoveryRemotiveEnabled != remote { discoveryRemotiveEnabled = remote }
        }
        if changedKeys.contains(StorageKeys.discoveryRemoteOKEnabled) {
            let remote = UserDefaults.standard.bool(forKey: StorageKeys.discoveryRemoteOKEnabled)
            if discoveryRemoteOKEnabled != remote { discoveryRemoteOKEnabled = remote }
        }
        if changedKeys.contains(StorageKeys.discoveryHackerNewsEnabled) {
            let remote = UserDefaults.standard.bool(forKey: StorageKeys.discoveryHackerNewsEnabled)
            if discoveryHackerNewsEnabled != remote { discoveryHackerNewsEnabled = remote }
        }
        if changedKeys.contains(StorageKeys.discoveryAdzunaEnabled) {
            let remote = UserDefaults.standard.bool(forKey: StorageKeys.discoveryAdzunaEnabled)
            if discoveryAdzunaEnabled != remote { discoveryAdzunaEnabled = remote }
        }
        if changedKeys.contains(StorageKeys.discoveryAdzunaCountry) {
            let remote = UserDefaults.standard.string(forKey: StorageKeys.discoveryAdzunaCountry) ?? AdzunaSearchSource.defaultCountryCode
            if discoveryAdzunaCountry != remote { discoveryAdzunaCountry = remote }
        }
    }

    private func syncSharedNotificationSettings() {
        sharedDefaults?.set(notificationsEnabled, forKey: StorageKeys.notificationsEnabled)
        sharedDefaults?.set(applyQueueDailyTarget, forKey: StorageKeys.applyQueueDailyTarget)
        sharedDefaults?.set(applyQueueNotificationHour, forKey: StorageKeys.applyQueueNotificationHour)
        sharedDefaults?.set(applyQueueNotificationMinute, forKey: StorageKeys.applyQueueNotificationMinute)
    }

    var weeklyDigestSchedule: WeeklyDigestSchedule {
        WeeklyDigestSchedule(
            weekday: weeklyDigestWeekday,
            hour: weeklyDigestHour,
            minute: weeklyDigestMinute
        )
    }

    var applyQueueNotificationTime: Date {
        var components = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        components.hour = applyQueueNotificationHour
        components.minute = applyQueueNotificationMinute
        return Calendar.current.date(from: components) ?? Date()
    }

    var jobMatchPreferredSalaryMin: Int? {
        parseInteger(from: jobMatchPreferredSalaryMinText)
    }

    var jobMatchPreferredSalaryMax: Int? {
        parseInteger(from: jobMatchPreferredSalaryMaxText)
    }

    var jobMatchPreferredLocationsText: String {
        get {
            jobMatchPreferredLocations.joined(separator: ", ")
        }
        set {
            jobMatchPreferredLocations = Self.parseLocationTokens(newValue)
        }
    }

    var jobMatchPreferences: JobMatchPreferences {
        JobMatchPreferences(
            preferredCurrency: jobMatchPreferredCurrency,
            preferredSalaryMin: jobMatchPreferredSalaryMin,
            preferredSalaryMax: jobMatchPreferredSalaryMax,
            allowedWorkModes: jobMatchAllowedWorkModes,
            preferredLocations: jobMatchPreferredLocations
        )
    }

    var jobMatchAllowedWorkModes: [JobMatchWorkMode] {
        jobMatchAllowedWorkModesRawValues.compactMap(JobMatchWorkMode.init(rawValue:))
    }

    func isJobMatchWorkModeAllowed(_ mode: JobMatchWorkMode) -> Bool {
        jobMatchAllowedWorkModes.contains(mode)
    }

    func setJobMatchWorkMode(_ mode: JobMatchWorkMode, allowed: Bool) {
        var values = jobMatchAllowedWorkModes
        if allowed {
            if !values.contains(mode) {
                values.append(mode)
            }
        } else {
            values.removeAll(where: { $0 == mode })
        }
        jobMatchAllowedWorkModesRawValues = values.map(\.rawValue)
    }

    func updateDiscoverySearchProfile(_ update: (inout DiscoverySearchProfile) -> Void) {
        var profile = discoverySearchProfile
        update(&profile)
        guard profile != discoverySearchProfile else { return }
        profile.updatedAt = Date()
        discoverySearchProfile = profile
    }

    func allApplicationsStatusOptions() -> [ApplicationStatus] {
        let defaults = ApplicationStatus.allCases.sorted { $0.sortOrder < $1.sortOrder }
        let customs = CustomValuesStore.customStatuses()
            .map { ApplicationStatus(rawValue: $0) }
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }

        var seen = Set<String>()
        return (defaults + customs).filter { status in
            let key = normalizedStatusKey(status.rawValue)
            guard !seen.contains(key) else { return false }
            seen.insert(key)
            return true
        }
    }

    func isStatusVisibleInAllApplications(_ status: ApplicationStatus) -> Bool {
        !hiddenStatusLookup.contains(normalizedStatusKey(status.rawValue))
    }

    func setStatus(_ status: ApplicationStatus, visibleInAllApplications isVisible: Bool) {
        let key = normalizedStatusKey(status.rawValue)
        var hidden = hiddenStatusLookup

        if isVisible {
            hidden.remove(key)
        } else {
            hidden.insert(key)
        }

        hiddenStatusesInAllApplications = Array(hidden)
    }

    func resetAllApplicationsVisibilityToDefault() {
        hiddenStatusesInAllApplications = []
    }

    func shouldIncludeInAllApplications(_ application: JobApplication) -> Bool {
        !hiddenStatusLookup.contains(normalizedStatusKey(application.status.rawValue))
    }

    /// The UI tour's isolated store must not read or write real keys, so it behaves as if none are saved.
    static var usesKeychain: Bool { !UITestSupport.usesIsolatedStore }

    // MARK: AI routes

    private static func makeAIStore() -> AISetupStore {
        guard UITestSupport.usesIsolatedStore else { return AISetupStore() }
        return UITestSupport.aiStore
    }

    private func loadAISetup() {
        do {
            aiSetup = try aiStore.load()
            aiSetupError = nil
        } catch {
            aiSetupError = error.localizedDescription
        }
    }

    private func changeAISetup(_ change: (inout AISetup) throws -> Void) throws {
        // Earlier keys have to be carried over before anything is saved.
        if aiSetupError != nil {
            aiSetup = try aiStore.load()
            aiSetupError = nil
        }
        try change(&aiSetup)
        aiStore.save(aiSetup)
    }

    /// The provider and model a job asks first; the model is empty when none is chosen.
    func aiModel(for job: AIJob) -> (AIProvider, String) {
        guard let choice = aiSetup.candidates(for: job).first,
              let connection = aiSetup.connection(choice.connectionID) else { return (.openAI, "") }
        return (connection.provider, choice.model)
    }

    func aiRoutes(for job: AIJob) throws -> [AIRoute] { try aiStore.routes(in: aiSetup, for: job) }

    func hasAI(for job: AIJob) -> Bool { !((try? aiRoutes(for: job)) ?? []).isEmpty }

    func aiModel(for feature: AIUsageFeature) -> (AIProvider, String) { aiModel(for: feature.job) }
    func aiRoutes(for feature: AIUsageFeature) throws -> [AIRoute] { try aiRoutes(for: feature.job) }
    func hasAI(for feature: AIUsageFeature) -> Bool { hasAI(for: feature.job) }

    @MainActor
    func withAI<T>(for feature: AIUsageFeature, operation: (AIRoute) async throws -> T) async throws -> T {
        try await withAI(for: feature.job, operation: operation)
    }

    /// Runs `operation` with the job's model, then with the backup if that fails.
    @MainActor
    func withAI<T>(for job: AIJob, operation: (AIRoute) async throws -> T) async throws -> T {
        if job == .research { await checkResearchModels() }
        let routes = try aiRoutes(for: job)
        guard !routes.isEmpty else { throw APIKeyValidationError.noModel(job) }
        return try await AIRouteRunner.run(routes, operation: operation)
    }

    // MARK: AI providers

    /// The models a key offers, which is also the test that it works.
    @MainActor
    func models(for provider: AIProvider, key: String, address: String) async throws -> [String] {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw APIKeyValidationError.emptyKey }
        let models = try await ModelCatalogService.shared.fetchModels(for: provider, apiKey: key, address: address)
        guard !models.isEmpty else { throw APIKeyValidationError.noCompatibleModels }
        return models
    }

    /// A research model is set and hasn't been seen to fail at searching. One that is still unchecked is checked before its first use.
    var canResearchWeb: Bool {
        guard let choice = aiSetup.candidates(for: .research).first else { return false }
        return aiSetup.searchesWeb(choice) != false && hasAI(for: .research)
    }

    /// Gives a model a small real task and remembers whether it can do it.
    @MainActor
    func check(_ choice: AIModelChoice, _ kind: AIModelTask.Kind) async {
        let task = AIModelTask(choice: choice, kind: kind)
        guard aiChecks[task] != .running, let connection = aiSetup.connection(choice.connectionID) else { return }
        guard let key = savedAIKey(for: connection), !key.isEmpty else {
            aiChecks[task] = .failed("This device has no key for \(connection.name).")
            return
        }
        aiChecks[task] = .running
        let route = AIRoute(provider: connection.provider, model: choice.model, apiKey: key, address: connection.address)
        let startedAt = Date()
        do {
            let usage: AIUsageMetrics?
            var refusal: String?
            switch kind {
            case .answer:
                usage = try await AIModelCheck.answer(route: route)
            case .search:
                let search = try await AIModelCheck.search(route: route)
                usage = search.usage
                if case .fails(let reason) = search.result { refusal = reason }
                // The address may have been edited, or the key removed, meanwhile.
                if var current = aiSetup.connection(connection.id), current.address == connection.address {
                    current.webSearch = (current.webSearch ?? [:]).merging([choice.model: refusal == nil]) { $1 }
                    try updateAIConnection(current)
                }
            }
            record(kind, choice, connection, usage: usage, startedAt: startedAt, error: refusal)
            aiChecks[task] = refusal.map(AICheckState.failed) ?? .passed
        } catch {
            record(kind, choice, connection, usage: nil, startedAt: startedAt, error: error.localizedDescription)
            aiChecks[task] = .failed(error.localizedDescription)
        }
    }

    private func record(_ kind: AIModelTask.Kind, _ choice: AIModelChoice, _ connection: AIConnection, usage: AIUsageMetrics?, startedAt: Date, error: String?) {
        guard let usageContext else { return }
        _ = try? AIUsageLedgerService.record(
            feature: kind == .search ? .companyResearch : .checklistSuggestions, provider: connection.provider, model: choice.model,
            usage: usage, status: error == nil ? .succeeded : .failed, startedAt: startedAt, finishedAt: Date(), errorMessage: error, in: usageContext
        )
    }

    /// Research never relies on a model nobody has tried.
    @MainActor
    func checkResearchModels() async {
        for choice in aiSetup.candidates(for: .research) {
            if aiSetup.searchesWeb(choice) == nil { await check(choice, .search) }
            if aiSetup.searchesWeb(choice) == true { return }
        }
    }

    func savedAIKey(for connection: AIConnection) -> String? { try? aiStore.keys.aiKey(for: connection.id) }

    func addAIConnection(_ connection: AIConnection, key: String, model: String?) throws {
        try changeAISetup { setup in
            try aiStore.keys.saveAIKey(key, for: connection.id)
            setup.add(connection, model: model)
        }
    }

    func updateAIConnection(_ connection: AIConnection, newKey: String? = nil) throws {
        try changeAISetup { setup in
            if let newKey {
                try removeLegacyCopy(of: connection)
                try aiStore.keys.saveAIKey(newKey, for: connection.id)
            }
            setup.update(connection)
        }
        modelListErrors[connection.id] = nil
        if newKey != nil { aiChecks = aiChecks.filter { $0.key.choice.connectionID != connection.id } }
    }

    func removeAIConnection(_ connection: AIConnection) throws {
        try changeAISetup { setup in
            try removeLegacyCopy(of: connection)
            try aiStore.keys.deleteAIKey(for: connection.id)
            setup.remove(connection.id)
        }
    }

    /// A key carried over from an earlier version is still under its old name too.
    private func removeLegacyCopy(of connection: AIConnection) throws {
        guard let key = try aiStore.keys.aiKey(for: connection.id),
              try aiStore.keys.legacyAIKeys(for: connection.provider).contains(key) else { return }
        try aiStore.keys.removeLegacyAIKey(key, for: connection.provider)
    }

    func chooseAIModel(_ choice: AIModelChoice?, for job: AIJob) { try? changeAISetup { $0.choose(choice, for: job) } }

    func chooseAIBackup(_ choice: AIModelChoice?) { try? changeAISetup { $0.backup = choice } }

    /// Fetches lists that are more than a day old, or every list when forced.
    @MainActor
    func refreshModelLists(of connections: [AIConnection]? = nil, force: Bool = false) async {
        for connection in connections ?? aiSetup.connections where !refreshingConnections.contains(connection.id) {
            let age = connection.modelsCheckedAt.map { Date().timeIntervalSince($0) } ?? .infinity
            guard force || age >= Self.modelCatalogRefreshInterval else { continue }
            refreshingConnections.insert(connection.id)
            defer { refreshingConnections.remove(connection.id) }
            do {
                guard let key = try aiStore.keys.aiKey(for: connection.id) else { throw APIKeyValidationError.emptyKey }
                let models = try await models(for: connection.provider, key: key, address: connection.address)
                // It may have been renamed or removed meanwhile.
                guard var current = aiSetup.connection(connection.id) else { continue }
                current.models = models
                current.modelsCheckedAt = Date()
                try updateAIConnection(current)
            } catch {
                modelListErrors[connection.id] = error.localizedDescription
            }
        }
    }

    // MARK: - Private

    private var hiddenStatusLookup: Set<String> {
        Set(hiddenStatusesInAllApplications.map(normalizedStatusKey))
    }

    private func normalizedStatusKey(_ rawValue: String) -> String {
        rawValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func loadTimestampDictionary(forKey key: String) -> [String: TimeInterval] {
        guard let raw = UserDefaults.standard.dictionary(forKey: key) else {
            return [:]
        }

        var result: [String: TimeInterval] = [:]
        for (dictKey, value) in raw {
            if let interval = value as? TimeInterval {
                result[dictKey] = interval
                continue
            }

            if let number = value as? NSNumber {
                result[dictKey] = number.doubleValue
            }
        }
        return result
    }

    private func parseInteger(from string: String) -> Int? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return Int(trimmed.filter(\.isNumber))
    }

    private static func parseLocationTokens(_ raw: String) -> [String] {
        raw
            .split(whereSeparator: { $0 == "," || $0 == "\n" || $0 == ";" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .uniquedPreservingOrder()
    }
}

extension AIJob {
    var title: String {
        switch self {
        case .reading: "Reading and scoring"
        case .writing: "Writing"
        case .research: "Web research"
        }
    }

    var detail: String {
        switch self {
        case .reading: "Job postings, match scores, checklists"
        case .writing: "Tailored resumes, cover letters, follow-ups"
        case .research: "Company research, pay benchmarks"
        }
    }

    var icon: AppIcon {
        switch self {
        case .reading: .readJob
        case .writing: .writeJob
        case .research: .webResearch
        }
    }
}

/// One thing a model was asked to show it can do.
struct AIModelTask: Hashable {
    enum Kind { case answer, search }

    let choice: AIModelChoice
    let kind: Kind
}

enum AICheckState: Equatable {
    case running, passed, failed(String)
}
