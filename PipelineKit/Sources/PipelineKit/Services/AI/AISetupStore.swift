import Foundation

/// Where the keys behind `AIConnection`s live.
public protocol AIKeyStore: Sendable {
    func aiKey(for id: UUID) throws -> String?
    func saveAIKey(_ key: String, for id: UUID) throws
    func deleteAIKey(for id: UUID) throws
    /// Keys saved per provider by versions up to 0.10.
    func legacyAIKeys(for provider: AIProvider) throws -> [String]
    func removeLegacyAIKey(_ key: String, for provider: AIProvider) throws
}

extension KeychainService: AIKeyStore {
    private func account(_ id: UUID) -> String { "ai.\(id.uuidString)" }

    public func aiKey(for id: UUID) throws -> String? { try secret(account: account(id)) }
    public func saveAIKey(_ key: String, for id: UUID) throws { try saveSecret(key, account: account(id)) }
    public func deleteAIKey(for id: UUID) throws { try deleteSecret(account: account(id)) }
    public func legacyAIKeys(for provider: AIProvider) throws -> [String] { try getAPIKeys(for: provider) }
    public func removeLegacyAIKey(_ key: String, for provider: AIProvider) throws { try removeAPIKey(key, for: provider) }
}

/// Keys that last as long as the process, for tests and the UI tour.
public final class InMemoryAIKeys: AIKeyStore, @unchecked Sendable {
    private let lock = NSLock()
    private var keys: [UUID: String] = [:]
    private var legacy: [AIProvider: [String]]

    public init(legacy: [AIProvider: [String]] = [:]) { self.legacy = legacy }

    public func aiKey(for id: UUID) -> String? { lock.withLock { keys[id] } }
    public func saveAIKey(_ key: String, for id: UUID) { lock.withLock { keys[id] = key } }
    public func deleteAIKey(for id: UUID) { lock.withLock { keys[id] = nil } }
    public func legacyAIKeys(for provider: AIProvider) -> [String] { lock.withLock { legacy[provider] ?? [] } }
    public func removeLegacyAIKey(_ key: String, for provider: AIProvider) { lock.withLock { legacy[provider]?.removeAll { $0 == key } } }
}

/// Keeps the setup on this device, next to its keys: neither syncs.
public struct AISetupStore: Sendable {
    private nonisolated(unsafe) let defaults: UserDefaults
    public let keys: any AIKeyStore

    public init(defaults: UserDefaults = .standard, keys: any AIKeyStore = KeychainService.shared) {
        self.defaults = defaults
        self.keys = keys
    }

    /// The saved setup, or one made from the single provider and model of earlier versions.
    /// Throws while the Keychain is locked, so nothing is saved without its keys.
    public func load() throws -> AISetup {
        if let data = defaults.data(forKey: Constants.UserDefaultsKeys.aiSetup),
           let setup = try? JSONDecoder().decode(AISetup.self, from: data) {
            return setup
        }
        let setup = try carriedOver()
        save(setup)
        return setup
    }

    public func save(_ setup: AISetup) {
        guard let data = try? JSONEncoder().encode(setup) else { return }
        defaults.set(data, forKey: Constants.UserDefaultsKeys.aiSetup)
    }

    public func routes(in setup: AISetup, for job: AIJob) throws -> [AIRoute] {
        try setup.candidates(for: job).compactMap { choice in
            guard let connection = setup.connection(choice.connectionID),
                  let key = try keys.aiKey(for: connection.id), !key.isEmpty else { return nil }
            return AIRoute(provider: connection.provider, model: choice.model, apiKey: key, address: connection.address, searchesWeb: setup.searchesWeb(choice) == true, keyName: connection.name)
        }
    }

    /// Old keys stay where they were, so going back to an earlier version still works.
    private func carriedOver() throws -> AISetup {
        typealias Keys = Constants.UserDefaultsKeys
        let chosen = defaults.string(forKey: Keys.selectedAIProvider).flatMap(AIProvider.init(rawValue:)) ?? .openAI
        let chosenModel = (defaults.string(forKey: Keys.selectedAIModel) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let domain = (defaults.string(forKey: Keys.customAIProviderDomain) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let listed = defaults.dictionary(forKey: "cachedModelsByProviderID") as? [String: [String]] ?? [:]
        let typed = defaults.dictionary(forKey: Keys.customModelsByProviderID) as? [String: [String]] ?? [:]

        var setup = AISetup()
        // The chosen provider first, so its first key takes every job.
        for provider in [chosen] + AIProvider.allCases.filter({ $0 != chosen }) {
            let saved = try keys.legacyAIKeys(for: provider)
            let models = listed[provider.providerID] ?? []
            for (index, key) in saved.enumerated() {
                let base = provider == .custom ? Self.name(forAddress: domain) : provider.rawValue
                let connection = AIConnection(
                    provider: provider, name: index == 0 ? base : "\(base) \(index + 1)", address: provider == .custom ? domain : "", key: key,
                    models: models.isEmpty ? [] : (models + (typed[provider.providerID] ?? [])).uniquedPreservingOrder()
                )
                try keys.saveAIKey(key, for: connection.id)
                let model = provider == chosen && !chosenModel.isEmpty ? chosenModel : connection.suggestedModel
                setup.add(connection, model: model)
                // The next key of the same provider was already the fallback; another provider never was.
                if provider == chosen && index == 1 { setup.backup = AIModelChoice(connectionID: connection.id, model: model) }
            }
        }
        return setup
    }

    /// `llm.example.com/v1` reads as `llm.example.com`.
    public static func name(forAddress address: String) -> String {
        AICustomEndpoint.normalizedBase(address).flatMap { URL(string: $0)?.host } ?? AIProvider.custom.rawValue
    }
}
