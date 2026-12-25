import Foundation

/// The kinds of AI work a person can give a model of its own.
public enum AIJob: String, Codable, CaseIterable, Identifiable, Sendable {
    case reading, writing, research

    public var id: String { rawValue }
}

public extension AIUsageFeature {
    /// Which job a feature belongs to.
    var job: AIJob {
        switch self {
        case .jobParsing, .jobDescriptionDenoise, .jobMatchScoring, .atsKeywordExtraction, .checklistSuggestions,
             .discoveryProfile, .skillGapAnalysis, .interviewLearnings, .rejectionLearnings:
            return .reading
        case .resumeTailoring, .resumeATSFixes, .coverLetterDraft, .followUpDraft, .referralRequestDraft,
             .skillBulletDrafting, .interviewPrep, .prepPlan:
            return .writing
        case .companyResearch, .companySuggestions:
            return .research
        }
    }
}

/// One saved key: where it is used and which models it offers. The key itself is only ever in the Keychain.
public struct AIConnection: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let providerID: String
    public var name: String
    /// Host or path of a Custom service; empty for the others.
    public var address: String
    public var keyEnding: String
    public var models: [String]
    public var modelsCheckedAt: Date?
    /// Whether each model searched the web when it was tried. Optional, so earlier setups still load.
    public var webSearch: [String: Bool]?

    public init(
        id: UUID = UUID(), provider: AIProvider, name: String, address: String = "", key: String,
        models: [String], modelsCheckedAt: Date? = nil
    ) {
        self.id = id
        self.providerID = provider.providerID
        self.name = name
        self.address = address
        self.keyEnding = String(key.suffix(4))
        self.models = models
        self.modelsCheckedAt = modelsCheckedAt
    }

    public var provider: AIProvider { AIProvider.allCases.first { $0.providerID == providerID } ?? .custom }

    /// What the key can be asked for: its own list, or the built-in one until that has loaded.
    public var offeredModels: [String] { models.isEmpty ? provider.defaultModels : models }

    /// The provider's usual model when the key offers it.
    public var suggestedModel: String {
        provider.defaultModels.first(where: offeredModels.contains) ?? offeredModels.first ?? ""
    }

    /// True once the key's own list has loaded without this model.
    public func hasDropped(_ model: String) -> Bool {
        guard !models.isEmpty else { return false }
        // A list may hold only the dated name, such as claude-haiku-4-5-20251001 for claude-haiku-4-5.
        return !models.contains { listed in
            guard listed != model else { return true }
            guard listed.hasPrefix(model + "-") else { return false }
            let parts = listed.dropFirst(model.count + 1).split(separator: "-")
            return (parts.first?.count ?? 0) >= 4 && parts.allSatisfy { $0.allSatisfy(\.isNumber) }
        }
    }
}

public struct AIModelChoice: Codable, Hashable, Sendable {
    public var connectionID: UUID
    public var model: String

    public init(connectionID: UUID, model: String) {
        self.connectionID = connectionID
        self.model = model
    }
}

/// Saved keys, the model each job uses, and the one that steps in.
public struct AISetup: Codable, Equatable, Sendable {
    public private(set) var connections: [AIConnection] = []
    private var choices: [String: AIModelChoice] = [:]
    public var backup: AIModelChoice?

    public init() {}

    public func connection(_ id: UUID) -> AIConnection? { connections.first { $0.id == id } }

    public func choice(for job: AIJob) -> AIModelChoice? { choices[job.rawValue] }

    public mutating func choose(_ choice: AIModelChoice?, for job: AIJob) { choices[job.rawValue] = choice }

    /// The first key does every job until told otherwise; a later one only fills jobs that have no model.
    public mutating func add(_ connection: AIConnection, model: String? = nil) {
        connections.append(connection)
        let choice = AIModelChoice(connectionID: connection.id, model: model ?? connection.suggestedModel)
        guard !choice.model.isEmpty else { return }
        for job in AIJob.allCases where self.choice(for: job) == nil { choose(choice, for: job) }
    }

    public mutating func update(_ connection: AIConnection) {
        guard let index = connections.firstIndex(where: { $0.id == connection.id }) else { return }
        connections[index] = connection
    }

    /// Jobs that used it are left without a model, so nothing moves to another provider unasked.
    public mutating func remove(_ id: UUID) {
        connections.removeAll { $0.id == id }
        choices = choices.filter { $0.value.connectionID != id }
        if backup?.connectionID == id { backup = nil }
    }

    public func jobs(using id: UUID) -> [AIJob] { AIJob.allCases.filter { choice(for: $0)?.connectionID == id } }

    /// What the model did when asked to search the web; nil until it has been tried.
    public func searchesWeb(_ choice: AIModelChoice) -> Bool? { connection(choice.connectionID)?.webSearch?[choice.model] }

    /// The job's own model, then the backup. Research skips a model seen not to search, unless there is nothing else.
    public func candidates(for job: AIJob) -> [AIModelChoice] {
        let all = [choice(for: job), backup].compactMap { $0 }.uniquedPreservingOrder()
            .filter { connection($0.connectionID) != nil && !$0.model.isEmpty }
        guard job == .research else { return all }
        let possible = all.filter { searchesWeb($0) != false }
        return possible.isEmpty ? all : possible
    }
}

/// A model with everything needed to ask it.
public struct AIRoute: Equatable, Sendable {
    public var provider: AIProvider
    public var model: String
    public var apiKey: String
    public var address: String
    /// Whether this model was seen to search the web with this key.
    public var searchesWeb: Bool
    /// What the saved key is called, for the spend page.
    public var keyName: String

    /// Nil for a key without a name.
    public var key: AIKeyLabel? { keyName.isEmpty ? nil : AIKeyLabel(name: keyName, ending: String(apiKey.suffix(4))) }

    public init(provider: AIProvider, model: String, apiKey: String, address: String = "", searchesWeb: Bool = false, keyName: String = "") {
        self.provider = provider
        self.model = model
        self.apiKey = apiKey
        self.address = address
        self.searchesWeb = searchesWeb
        self.keyName = keyName
    }
}

/// A saved key as people know it: its name and last four characters.
public struct AIKeyLabel: Codable, Hashable, Sendable {
    public let name: String
    public let ending: String

    public init(name: String, ending: String) {
        self.name = name
        self.ending = ending
    }
}
