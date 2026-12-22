import Foundation

/// The settings the share panel needs, copied to the app group because an extension can't see the app's own.
/// Holds no API key and no resume.
public struct SharePanelSettings: Codable, Equatable, Sendable {
    public var providerID: String
    public var model: String
    public var customDomain: String
    public var preferences: JobMatchPreferences
    public var isAppLockOn: Bool
    public var appearanceMode: String
    public var lightThemeStyle: String
    public var darkThemeStyle: String

    public init(
        provider: AIProvider, model: String, customDomain: String, preferences: JobMatchPreferences,
        isAppLockOn: Bool, appearanceMode: String, lightThemeStyle: String, darkThemeStyle: String
    ) {
        self.providerID = provider.providerID
        self.model = model
        self.customDomain = customDomain
        self.preferences = preferences
        self.isAppLockOn = isAppLockOn
        self.appearanceMode = appearanceMode
        self.lightThemeStyle = lightThemeStyle
        self.darkThemeStyle = darkThemeStyle
    }

    public var provider: AIProvider? { AIProvider.allCases.first { $0.providerID == providerID } }

    private static func url(in queue: SharedJobQueue) -> URL { queue.root.appendingPathComponent("settings.json") }

    /// Nil before the app has run once, or after an update it hasn't opened since.
    public static func load(from queue: SharedJobQueue) -> SharePanelSettings? {
        guard let data = try? Data(contentsOf: url(in: queue)) else { return nil }
        return try? JSONDecoder().decode(SharePanelSettings.self, from: data)
    }

    public func save(to queue: SharedJobQueue) throws {
        try FileManager.default.createDirectory(at: queue.root, withIntermediateDirectories: true)
        // Removed first, so a failed write can't leave an old copy that says app lock is off.
        if isAppLockOn { try? FileManager.default.removeItem(at: Self.url(in: queue)) }
        try JSONEncoder().encode(self).write(to: Self.url(in: queue), options: .atomic)
    }

    /// Puts the values where the theme and the Custom provider look for them. For the extension's own defaults only.
    public func applyToExtensionDefaults(_ defaults: UserDefaults = .standard) {
        defaults.set(customDomain, forKey: Constants.UserDefaultsKeys.customAIProviderDomain)
        defaults.set(lightThemeStyle, forKey: LightThemeStyle.userDefaultsKey)
        defaults.set(darkThemeStyle, forKey: DarkThemeStyle.userDefaultsKey)
        LightThemeStyle.reloadCurrentFromDefaults()
        DarkThemeStyle.reloadCurrentFromDefaults()
    }
}
