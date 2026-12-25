import Foundation

/// A model the share panel may ask, without its key.
public struct SharedAIRoute: Codable, Equatable, Sendable {
    public var connectionID: UUID
    public var providerID: String
    public var model: String
    public var address: String
    /// Optional, so settings copied by an earlier version still load.
    public var keyName: String?

    public init(connectionID: UUID, provider: AIProvider, model: String, address: String = "", keyName: String? = nil) {
        self.connectionID = connectionID
        self.providerID = provider.providerID
        self.model = model
        self.address = address
        self.keyName = keyName
    }

    /// Nil when this device has no key for it.
    func route(key: (UUID) -> String?) -> AIRoute? {
        guard let provider = AIProvider.allCases.first(where: { $0.providerID == providerID }),
              let apiKey = key(connectionID), !apiKey.isEmpty else { return nil }
        return AIRoute(provider: provider, model: model, apiKey: apiKey, address: address, keyName: keyName ?? "")
    }
}

/// The settings the share panel needs, copied to the app group because an extension can't see the app's own.
/// Holds no API key and no resume.
public struct SharePanelSettings: Codable, Equatable, Sendable {
    /// For reading and scoring jobs, in the order to try them.
    public var routes: [SharedAIRoute]
    public var preferences: JobMatchPreferences
    public var isAppLockOn: Bool
    public var appearanceMode: String
    public var lightThemeStyle: String
    public var darkThemeStyle: String

    public init(
        routes: [SharedAIRoute], preferences: JobMatchPreferences,
        isAppLockOn: Bool, appearanceMode: String, lightThemeStyle: String, darkThemeStyle: String
    ) {
        self.routes = routes
        self.preferences = preferences
        self.isAppLockOn = isAppLockOn
        self.appearanceMode = appearanceMode
        self.lightThemeStyle = lightThemeStyle
        self.darkThemeStyle = darkThemeStyle
    }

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

    /// Puts the values where the theme looks for them. For the extension's own defaults only.
    public func applyToExtensionDefaults(_ defaults: UserDefaults = .standard) {
        defaults.set(lightThemeStyle, forKey: LightThemeStyle.userDefaultsKey)
        defaults.set(darkThemeStyle, forKey: DarkThemeStyle.userDefaultsKey)
        LightThemeStyle.reloadCurrentFromDefaults()
        DarkThemeStyle.reloadCurrentFromDefaults()
    }
}
