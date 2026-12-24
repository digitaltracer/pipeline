import Foundation
import SwiftUI
import PipelineKit

@Observable
final class SettingsViewModel {
    enum APIKeyValidationError: LocalizedError {
        case emptyKey
        case noCompatibleModels
        case noConfiguredKeys(String)

        var errorDescription: String? {
            switch self {
            case .emptyKey:
                return "API key cannot be empty."
            case .noCompatibleModels:
                return "No compatible models were returned for this key."
            case .noConfiguredKeys(let providerName):
                return "No API key configured for \(providerName)."
            }
        }
    }

    private enum StorageKeys {
        static let appearanceMode = "appearanceMode"
        static let darkThemeStyle = DarkThemeStyle.userDefaultsKey
        static let lightThemeStyle = LightThemeStyle.userDefaultsKey
        static let selectedAIProvider = "selectedAIProvider"
        static let selectedAIModel = "selectedAIModel"
        static let customAIProviderDomain = Constants.UserDefaultsKeys.customAIProviderDomain
        static let cloudSyncEnabled = Constants.UserDefaultsKeys.cloudSyncEnabled
        static let cloudSyncStartupError = Constants.UserDefaultsKeys.cloudSyncStartupError
        static let appLockEnabled = Constants.UserDefaultsKeys.appLockEnabled
        static let hiddenStatusesInAllApplications = "hiddenStatusesInAllApplications"

        static let customModelsByProviderID = "customModelsByProviderID"
        static let cachedModelsByProviderID = "cachedModelsByProviderID"
        static let modelRefreshTimestampsByProviderID = "modelRefreshTimestampsByProviderID"

        static let legacyCustomOpenAIModels = "customOpenAIModels"
        static let legacyCustomAnthropicModels = "customAnthropicModels"
        static let legacyCustomGeminiModels = "customGeminiModels"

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

    // MARK: - AI Provider

    var selectedAIProvider: AIProvider {
        didSet {
            SettingsSyncCoordinator.shared.setSyncable(selectedAIProvider.rawValue, forKey: StorageKeys.selectedAIProvider)
            if selectedAIProvider != oldValue { chooseModelForNewService() }
        }
    }

    var selectedAIModel: String {
        didSet {
            SettingsSyncCoordinator.shared.setSyncable(selectedAIModel, forKey: StorageKeys.selectedAIModel)
        }
    }

    /// Domain of the Custom provider. Requests read it through `AICustomEndpoint`.
    var customAIDomain: String {
        didSet {
            guard customAIDomain != oldValue else { return }
            SettingsSyncCoordinator.shared.setSyncable(customAIDomain, forKey: StorageKeys.customAIProviderDomain)
            // Models listed by the previous domain no longer apply.
            let providerID = AIProvider.custom.providerID
            cachedModelsByProviderID[providerID] = nil
            modelRefreshTimestampsByProviderID[providerID] = nil
            if selectedAIProvider == .custom {
                chooseModelForNewService()
            }
        }
    }

    private var hiddenStatusesInAllApplications: [String] {
        didSet {
            SettingsSyncCoordinator.shared.setSyncable(
                hiddenStatusesInAllApplications,
                forKey: StorageKeys.hiddenStatusesInAllApplications
            )
        }
    }

    private var customModelsByProviderID: [String: [String]] {
        didSet {
            SettingsSyncCoordinator.shared.setSyncable(
                customModelsByProviderID,
                forKey: StorageKeys.customModelsByProviderID
            )
        }
    }

    private var cachedModelsByProviderID: [String: [String]] {
        didSet {
            UserDefaults.standard.set(cachedModelsByProviderID, forKey: StorageKeys.cachedModelsByProviderID)
        }
    }

    private var modelRefreshTimestampsByProviderID: [String: TimeInterval] {
        didSet {
            UserDefaults.standard.set(modelRefreshTimestampsByProviderID, forKey: StorageKeys.modelRefreshTimestampsByProviderID)
        }
    }

    private(set) var refreshingProviderID: String?
    private(set) var modelRefreshErrorsByProviderID: [String: String] = [:]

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
            provider: selectedAIProvider,
            model: preferredModel(for: selectedAIProvider),
            customDomain: customAIDomain,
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

        if let rawValue = UserDefaults.standard.string(forKey: StorageKeys.selectedAIProvider),
           let provider = AIProvider(rawValue: rawValue) {
            self.selectedAIProvider = provider
        } else {
            self.selectedAIProvider = .openAI
        }

        self.selectedAIModel = UserDefaults.standard.string(forKey: StorageKeys.selectedAIModel) ?? ""
        self.customAIDomain = UserDefaults.standard.string(forKey: StorageKeys.customAIProviderDomain) ?? ""
        self.hiddenStatusesInAllApplications = UserDefaults.standard.stringArray(
            forKey: StorageKeys.hiddenStatusesInAllApplications
        ) ?? []
        self.customModelsByProviderID = Self.loadStringArrayDictionary(forKey: StorageKeys.customModelsByProviderID)
        self.cachedModelsByProviderID = Self.loadStringArrayDictionary(forKey: StorageKeys.cachedModelsByProviderID)
        self.modelRefreshTimestampsByProviderID = Self.loadTimestampDictionary(
            forKey: StorageKeys.modelRefreshTimestampsByProviderID
        )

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

        migrateLegacyCustomModelStorageIfNeeded()
        ensureSelectedAIModelIsValid()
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
        // Read before the provider changes, which picks and stores a model of its own.
        let remoteModel = UserDefaults.standard.string(forKey: StorageKeys.selectedAIModel) ?? ""
        if changedKeys.contains(StorageKeys.selectedAIProvider) {
            if let rawValue = UserDefaults.standard.string(forKey: StorageKeys.selectedAIProvider),
               let provider = AIProvider(rawValue: rawValue) {
                if selectedAIProvider != provider { selectedAIProvider = provider }
            }
        }
        if changedKeys.contains(StorageKeys.selectedAIModel) {
            if selectedAIModel != remoteModel { selectedAIModel = remoteModel }
        }
        if changedKeys.contains(StorageKeys.customAIProviderDomain) {
            let remote = UserDefaults.standard.string(forKey: StorageKeys.customAIProviderDomain) ?? ""
            if customAIDomain != remote { customAIDomain = remote }
        }
        if changedKeys.contains(StorageKeys.customModelsByProviderID) {
            let remote = Self.loadStringArrayDictionary(forKey: StorageKeys.customModelsByProviderID)
            if customModelsByProviderID != remote { customModelsByProviderID = remote }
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

    func availableModels(for provider: AIProvider) -> [String] {
        // The chosen model stays on offer even when the provider's list no longer has it.
        let chosen = provider == selectedAIProvider ? [selectedAIModel.trimmingCharacters(in: .whitespacesAndNewlines)] : []
        return (listedModels(for: provider) + chosen.filter { !$0.isEmpty }).uniquedPreservingOrder()
    }

    /// Set once the provider's live list has loaded without the chosen model.
    var chosenModelProblem: String? {
        let provider = selectedAIProvider
        let chosen = selectedAIModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !chosen.isEmpty, !(cachedModelsByProviderID[provider.providerID] ?? []).isEmpty else { return nil }
        // A list may hold only the dated name, such as claude-haiku-4-5-20251001 for claude-haiku-4-5.
        let isListed = listedModels(for: provider).contains { model in
            model == chosen || (model.hasPrefix(chosen + "-") && model.dropFirst(chosen.count + 1).allSatisfy { $0.isNumber || $0 == "-" })
        }
        guard !isListed else { return nil }
        let service = provider == .custom ? customAIDomain : provider.rawValue
        return "\(chosen) isn't available from \(service). Choose another model."
    }

    private func listedModels(for provider: AIProvider) -> [String] {
        (baseModels(for: provider) + (customModelsByProviderID[provider.providerID] ?? [])).uniquedPreservingOrder()
    }

    func preferredModel(for provider: AIProvider) -> String {
        let models = availableModels(for: provider)
        guard !models.isEmpty else { return "" }

        if provider == selectedAIProvider {
            let selected = selectedAIModel.trimmingCharacters(in: .whitespacesAndNewlines)
            if models.contains(selected) {
                return selected
            }
        }

        return models.first ?? ""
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

    func addCustomModel(_ model: String, for provider: AIProvider) {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        var models = customModelsByProviderID[provider.providerID] ?? []
        let existing = Set(models.map { $0.lowercased() })
        guard !existing.contains(trimmed.lowercased()) else { return }

        models.insert(trimmed, at: 0)
        customModelsByProviderID[provider.providerID] = models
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

    func hasAPIKey(for provider: AIProvider) -> Bool {
        #if DEBUG
        if UITestSupport.usesCannedAI { return provider == .openAI }
        #endif
        return Self.usesKeychain && KeychainService.shared.hasAPIKey(for: provider)
    }

    func apiKeys(for provider: AIProvider) throws -> [String] {
        #if DEBUG
        if UITestSupport.usesCannedAI {
            return provider == .openAI ? [UITestSupport.cannedAIKey] : []
        }
        #endif
        guard Self.usesKeychain else { return [] }
        return try KeychainService.shared.getAPIKeys(for: provider)
    }

    func removeAPIKey(_ apiKey: String, for provider: AIProvider) throws {
        guard Self.usesKeychain else { return }
        try KeychainService.shared.removeAPIKey(apiKey, for: provider)
    }

    func setAPIKeys(_ apiKeys: [String], for provider: AIProvider) throws {
        guard Self.usesKeychain else { return }
        try KeychainService.shared.setAPIKeys(apiKeys, for: provider)
    }

    func isRefreshingModels(for provider: AIProvider) -> Bool {
        refreshingProviderID == provider.providerID
    }

    func modelRefreshError(for provider: AIProvider) -> String? {
        modelRefreshErrorsByProviderID[provider.providerID]
    }

    func lastModelRefreshDate(for provider: AIProvider) -> Date? {
        guard let timestamp = modelRefreshTimestampsByProviderID[provider.providerID] else {
            return nil
        }
        return Date(timeIntervalSince1970: timestamp)
    }

    @MainActor
    func refreshModelsIfNeeded(for provider: AIProvider) async {
        guard shouldRefreshModels(for: provider) else { return }
        await refreshModels(for: provider, force: false)
    }

    @MainActor
    func refreshModels(for provider: AIProvider, force: Bool = true) async {
        guard refreshingProviderID == nil else { return }
        guard force || shouldRefreshModels(for: provider) else { return }

        let keys: [String]
        do {
            keys = try apiKeys(for: provider)
        } catch {
            modelRefreshErrorsByProviderID[provider.providerID] = "Could not access API key."
            return
        }

        guard !keys.isEmpty else {
            return
        }

        refreshingProviderID = provider.providerID
        modelRefreshErrorsByProviderID[provider.providerID] = nil

        defer {
            refreshingProviderID = nil
        }

        do {
            let models = try await withAPIKeyWaterfall(for: provider) { apiKey in
                try await ModelCatalogService.shared.fetchModels(for: provider, apiKey: apiKey)
            }
            guard !models.isEmpty else {
                modelRefreshErrorsByProviderID[provider.providerID] = "No compatible models were returned."
                return
            }

            cachedModelsByProviderID[provider.providerID] = models
            modelRefreshTimestampsByProviderID[provider.providerID] = Date().timeIntervalSince1970

            if selectedAIProvider == provider {
                ensureSelectedAIModelIsValid()
            }
        } catch let aiError as AIServiceError {
            modelRefreshErrorsByProviderID[provider.providerID] = aiError.localizedDescription
        } catch {
            modelRefreshErrorsByProviderID[provider.providerID] = "Could not refresh models. Using saved list."
        }
    }

    @MainActor
    func validateAPIKeyConnection(_ rawAPIKey: String, for provider: AIProvider) async throws -> [String] {
        let apiKey = rawAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else {
            throw APIKeyValidationError.emptyKey
        }

        let models = try await ModelCatalogService.shared.fetchModels(for: provider, apiKey: apiKey)
        guard !models.isEmpty else {
            throw APIKeyValidationError.noCompatibleModels
        }

        return models
    }

    @MainActor
    func saveValidatedAPIKey(_ rawAPIKey: String, models: [String], for provider: AIProvider) throws {
        let apiKey = rawAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else {
            throw APIKeyValidationError.emptyKey
        }

        let normalizedModels = models
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .uniquedPreservingOrder()
        guard !normalizedModels.isEmpty else {
            throw APIKeyValidationError.noCompatibleModels
        }

        if Self.usesKeychain { try KeychainService.shared.addAPIKey(apiKey, for: provider) }

        cachedModelsByProviderID[provider.providerID] = normalizedModels
        modelRefreshTimestampsByProviderID[provider.providerID] = Date().timeIntervalSince1970
        modelRefreshErrorsByProviderID[provider.providerID] = nil

        if selectedAIProvider == provider {
            ensureSelectedAIModelIsValid()
        }
    }

    @MainActor
    func validateAndSaveAPIKey(_ rawAPIKey: String, for provider: AIProvider) async throws {
        let models = try await validateAPIKeyConnection(rawAPIKey, for: provider)
        try saveValidatedAPIKey(rawAPIKey, models: models, for: provider)
    }

    @MainActor
    func withAPIKeyWaterfall<T>(
        for provider: AIProvider,
        operation: (String) async throws -> T
    ) async throws -> T {
        let keys = try apiKeys(for: provider)
        guard !keys.isEmpty else {
            throw APIKeyValidationError.noConfiguredKeys(provider.rawValue)
        }

        return try await APIKeyWaterfall.run(keys: keys, operation: operation)
    }

    // MARK: - Private

    private func baseModels(for provider: AIProvider) -> [String] {
        let cached = (cachedModelsByProviderID[provider.providerID] ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .uniquedPreservingOrder()

        if !cached.isEmpty {
            return cached
        }

        return provider.defaultModels
    }

    private func shouldRefreshModels(for provider: AIProvider) -> Bool {
        if (cachedModelsByProviderID[provider.providerID] ?? []).isEmpty {
            return true
        }

        guard let lastRefreshTimestamp = modelRefreshTimestampsByProviderID[provider.providerID] else {
            return true
        }

        let age = Date().timeIntervalSince1970 - lastRefreshTimestamp
        return age >= Self.modelCatalogRefreshInterval
    }

    private func migrateLegacyCustomModelStorageIfNeeded() {
        let legacyMappings: [(AIProvider, String)] = [
            (.openAI, StorageKeys.legacyCustomOpenAIModels),
            (.anthropic, StorageKeys.legacyCustomAnthropicModels),
            (.gemini, StorageKeys.legacyCustomGeminiModels)
        ]

        for (provider, key) in legacyMappings {
            let existing = customModelsByProviderID[provider.providerID] ?? []
            guard existing.isEmpty else { continue }

            let legacyModels = UserDefaults.standard.stringArray(forKey: key) ?? []
            let normalized = legacyModels
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .uniquedPreservingOrder()

            if !normalized.isEmpty {
                customModelsByProviderID[provider.providerID] = normalized
            }

            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    /// Fills in a model when none is chosen. A chosen one is never replaced because a list changed.
    private func ensureSelectedAIModelIsValid() {
        guard selectedAIModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        selectedAIModel = listedModels(for: selectedAIProvider).first ?? ""
    }

    /// After a change of provider or custom domain, the model has to be one the new service lists.
    private func chooseModelForNewService() {
        let models = listedModels(for: selectedAIProvider)
        guard !models.contains(selectedAIModel.trimmingCharacters(in: .whitespacesAndNewlines)) else { return }
        selectedAIModel = models.first ?? ""
    }

    private var hiddenStatusLookup: Set<String> {
        Set(hiddenStatusesInAllApplications.map(normalizedStatusKey))
    }

    private func normalizedStatusKey(_ rawValue: String) -> String {
        rawValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func loadStringArrayDictionary(forKey key: String) -> [String: [String]] {
        guard let raw = UserDefaults.standard.dictionary(forKey: key) else {
            return [:]
        }

        var result: [String: [String]] = [:]
        for (dictKey, value) in raw {
            if let array = value as? [String] {
                result[dictKey] = array
            }
        }
        return result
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
