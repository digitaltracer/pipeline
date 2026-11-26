import Foundation

/// The app's discovery settings, written to app-group defaults so a runner in another process reads the same values.
public struct DiscoverySettingsSnapshot: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    public var profile: DiscoverySearchProfile
    public var preferences: JobMatchPreferences
    public var remotiveEnabled: Bool
    public var remoteOKEnabled: Bool
    public var hackerNewsEnabled: Bool
    /// Recorded for completeness; Adzuna needs the Keychain key, so only the app runs it.
    public var adzunaEnabled: Bool
    public var adzunaCountry: String?

    public init(
        profile: DiscoverySearchProfile = DiscoverySearchProfile(),
        preferences: JobMatchPreferences = JobMatchPreferences(),
        remotiveEnabled: Bool = false,
        remoteOKEnabled: Bool = false,
        hackerNewsEnabled: Bool = false,
        adzunaEnabled: Bool = false,
        adzunaCountry: String? = nil
    ) {
        self.version = Self.currentVersion
        self.profile = profile
        self.preferences = preferences
        self.remotiveEnabled = remotiveEnabled
        self.remoteOKEnabled = remoteOKEnabled
        self.hackerNewsEnabled = hackerNewsEnabled
        self.adzunaEnabled = adzunaEnabled
        self.adzunaCountry = adzunaCountry
    }

    private enum CodingKeys: String, CodingKey {
        case version
        case profile
        case preferences
        case remotiveEnabled
        case remoteOKEnabled
        case hackerNewsEnabled
        case adzunaEnabled
        case adzunaCountry
    }

    /// Missing or unreadable keys fall back to defaults and unknown keys are ignored, so older and newer builds can share it.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            profile: (try? container.decodeIfPresent(DiscoverySearchProfile.self, forKey: .profile)) ?? DiscoverySearchProfile(),
            preferences: ((try? container.decodeIfPresent(PreferencesRecord.self, forKey: .preferences)) ?? nil)?.preferences ?? JobMatchPreferences(),
            remotiveEnabled: (try? container.decodeIfPresent(Bool.self, forKey: .remotiveEnabled)) ?? false,
            remoteOKEnabled: (try? container.decodeIfPresent(Bool.self, forKey: .remoteOKEnabled)) ?? false,
            hackerNewsEnabled: (try? container.decodeIfPresent(Bool.self, forKey: .hackerNewsEnabled)) ?? false,
            adzunaEnabled: (try? container.decodeIfPresent(Bool.self, forKey: .adzunaEnabled)) ?? false,
            adzunaCountry: (try? container.decodeIfPresent(String.self, forKey: .adzunaCountry)) ?? nil
        )
        version = (try? container.decodeIfPresent(Int.self, forKey: .version)) ?? Self.currentVersion
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(version, forKey: .version)
        try container.encode(profile, forKey: .profile)
        try container.encode(PreferencesRecord(preferences), forKey: .preferences)
        try container.encode(remotiveEnabled, forKey: .remotiveEnabled)
        try container.encode(remoteOKEnabled, forKey: .remoteOKEnabled)
        try container.encode(hackerNewsEnabled, forKey: .hackerNewsEnabled)
        try container.encode(adzunaEnabled, forKey: .adzunaEnabled)
        try container.encodeIfPresent(adzunaCountry, forKey: .adzunaCountry)
    }

    /// `JobMatchPreferences` decodes strictly, so the snapshot keeps its own field-by-field copy.
    private struct PreferencesRecord: Codable {
        var preferredCurrency: String?
        var preferredSalaryMin: Int?
        var preferredSalaryMax: Int?
        var allowedWorkModes: [String]?
        var preferredLocations: [String]?

        init(_ preferences: JobMatchPreferences) {
            preferredCurrency = preferences.preferredCurrency.rawValue
            preferredSalaryMin = preferences.preferredSalaryMin
            preferredSalaryMax = preferences.preferredSalaryMax
            allowedWorkModes = preferences.allowedWorkModes.map(\.rawValue)
            preferredLocations = preferences.preferredLocations
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            preferredCurrency = try? container.decodeIfPresent(String.self, forKey: .preferredCurrency)
            preferredSalaryMin = try? container.decodeIfPresent(Int.self, forKey: .preferredSalaryMin)
            preferredSalaryMax = try? container.decodeIfPresent(Int.self, forKey: .preferredSalaryMax)
            allowedWorkModes = try? container.decodeIfPresent([String].self, forKey: .allowedWorkModes)
            preferredLocations = try? container.decodeIfPresent([String].self, forKey: .preferredLocations)
        }

        var preferences: JobMatchPreferences {
            JobMatchPreferences(
                preferredCurrency: preferredCurrency.flatMap(Currency.init(rawValue:)) ?? .usd,
                preferredSalaryMin: preferredSalaryMin,
                preferredSalaryMax: preferredSalaryMax,
                allowedWorkModes: allowedWorkModes.map { $0.compactMap(JobMatchWorkMode.init(rawValue:)) } ?? JobMatchWorkMode.allCases,
                preferredLocations: preferredLocations ?? []
            )
        }
    }

    /// Sources that need no key; the app adds Adzuna itself.
    public func keylessSearchSources(defaults: UserDefaults = DiscoverySharedState.defaults) -> [any DiscoverySearchSource] {
        var sources: [any DiscoverySearchSource] = []
        if remotiveEnabled {
            sources.append(RemotiveSearchSource())
        }
        if remoteOKEnabled {
            sources.append(RemoteOKSearchSource())
        }
        if hackerNewsEnabled {
            sources.append(HackerNewsSearchSource(defaults: defaults))
        }
        return sources
    }

    public static func load(from defaults: UserDefaults = DiscoverySharedState.defaults) -> DiscoverySettingsSnapshot? {
        guard let data = defaults.data(forKey: Constants.UserDefaultsKeys.discoverySettingsSnapshot) else { return nil }
        return try? JSONDecoder().decode(DiscoverySettingsSnapshot.self, from: data)
    }

    public func save(to defaults: UserDefaults = DiscoverySharedState.defaults) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(self) else { return }
        defaults.set(data, forKey: Constants.UserDefaultsKeys.discoverySettingsSnapshot)
    }
}

/// Discovery state shared by the app and a background runner through app-group defaults; none of it syncs to iCloud.
public enum DiscoverySharedState {
    public static var defaults: UserDefaults {
        UserDefaults(suiteName: SharedContainer.appGroupID) ?? .standard
    }

    public static func lastRunAt(in defaults: UserDefaults = defaults) -> Date? {
        defaults.object(forKey: Constants.UserDefaultsKeys.discoveryLastRunAt) as? Date
    }

    public static func recordRun(at date: Date, in defaults: UserDefaults = defaults) {
        defaults.set(date, forKey: Constants.UserDefaultsKeys.discoveryLastRunAt)
    }

    /// Changes whenever any process writes the discovery store, so the app knows to reread it.
    public static func storeRevision(in defaults: UserDefaults = defaults) -> String? {
        defaults.string(forKey: Constants.UserDefaultsKeys.discoveryStoreRevision)
    }

    public static func markStoreWritten(in defaults: UserDefaults = defaults) {
        defaults.set(UUID().uuidString, forKey: Constants.UserDefaultsKeys.discoveryStoreRevision)
    }

    /// Moves the throttle keys from the app's standard defaults once; a value already in the app group wins.
    public static func migrateLegacyValues(from standard: UserDefaults = .standard, to shared: UserDefaults = defaults) {
        guard standard !== shared else { return }
        for key in [Constants.UserDefaultsKeys.discoveryLastRunAt, Constants.UserDefaultsKeys.discoverySearchSourceLastFetchAt] {
            guard let legacy = standard.object(forKey: key) else { continue }
            if shared.object(forKey: key) == nil {
                shared.set(legacy, forKey: key)
            }
            standard.removeObject(forKey: key)
        }
    }
}

/// A non-blocking `flock` on a file in the app-group container, so only one process runs discovery at a time.
public final class DiscoveryRunLock {
    public static var defaultURL: URL {
        SharedContainer.resolvedStoreURL()
            .deletingLastPathComponent()
            .appendingPathComponent("Discovery.lock")
    }

    private var descriptor: Int32

    private init(descriptor: Int32) {
        self.descriptor = descriptor
    }

    /// Nil when another holder has the lock or the file can't be opened; the caller skips its run rather than wait.
    public static func acquire(at url: URL = defaultURL) -> DiscoveryRunLock? {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let descriptor = open(url.path, O_RDWR | O_CREAT, 0o644)
        guard descriptor >= 0 else { return nil }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            close(descriptor)
            return nil
        }
        return DiscoveryRunLock(descriptor: descriptor)
    }

    public func release() {
        guard descriptor >= 0 else { return }
        flock(descriptor, LOCK_UN)
        close(descriptor)
        descriptor = -1
    }

    deinit {
        release()
    }
}
