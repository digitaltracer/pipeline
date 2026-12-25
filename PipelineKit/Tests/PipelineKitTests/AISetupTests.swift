import Foundation
import Testing
@testable import PipelineKit

private func emptyDefaults() -> UserDefaults {
    let name = "ai-setup-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return defaults
}

private func connection(_ provider: AIProvider, _ models: [String], address: String = "") -> AIConnection {
    AIConnection(provider: provider, name: provider.rawValue, address: address, key: "key-\(provider.providerID)-1234", models: models)
}

@Test func earlierKeysAddressAndModelAreCarriedOverOnce() throws {
    let defaults = emptyDefaults()
    defaults.set("Custom", forKey: "selectedAIProvider")
    defaults.set("model-b", forKey: "selectedAIModel")
    defaults.set("https://llm.example.com/v1", forKey: "customAIProviderDomain")
    defaults.set(["custom": ["model-a", "model-b"]], forKey: "cachedModelsByProviderID")
    let keys = InMemoryAIKeys(legacy: [.custom: ["first", "second"], .openAI: ["other"]])
    let store = AISetupStore(defaults: defaults, keys: keys)

    let setup = try store.load()
    #expect(setup.connections.map(\.name) == ["llm.example.com", "llm.example.com 2", "OpenAI"])
    for job in AIJob.allCases {
        // The second key was already the fallback. OpenAI never was, so it isn't one now.
        let routes = try store.routes(in: setup, for: job)
        #expect(routes.map(\.apiKey) == ["first", "second"])
        #expect(routes.allSatisfy { $0.model == "model-b" && $0.address == "https://llm.example.com/v1" })
    }
    #expect(keys.legacyAIKeys(for: .custom) == ["first", "second"])

    defaults.set("OpenAI", forKey: "selectedAIProvider")
    #expect(try store.load() == setup)
}

@Test func nothingIsKeptWhileTheKeychainIsLocked() {
    struct Locked: AIKeyStore {
        func aiKey(for id: UUID) throws -> String? { throw KeychainService.KeychainError.authenticationFailed }
        func saveAIKey(_ key: String, for id: UUID) throws {}
        func deleteAIKey(for id: UUID) throws {}
        func legacyAIKeys(for provider: AIProvider) throws -> [String] { throw KeychainService.KeychainError.authenticationFailed }
        func removeLegacyAIKey(_ key: String, for provider: AIProvider) throws {}
    }
    let defaults = emptyDefaults()
    #expect(throws: KeychainService.KeychainError.self) { try AISetupStore(defaults: defaults, keys: Locked()).load() }
    #expect(defaults.data(forKey: Constants.UserDefaultsKeys.aiSetup) == nil)
}

@Test func theFirstKeyDoesEveryJobAndRemovingItLeavesThemUnset() {
    var setup = AISetup()
    let first = connection(.anthropic, ["claude-opus-5-6", "claude-sonnet-5-6"])
    let second = connection(.openAI, ["gpt-6-luna"])
    setup.add(first)
    setup.add(second)
    #expect(setup.jobs(using: first.id) == AIJob.allCases)
    #expect(setup.choice(for: .writing)?.model == "claude-sonnet-5-6")
    setup.remove(first.id)
    #expect(AIJob.allCases.allSatisfy { setup.candidates(for: $0).isEmpty })
}

@Test func researchSkipsAModelSeenNotToSearch() {
    var setup = AISetup()
    var first = connection(.openAI, ["a"])
    var second = connection(.custom, ["b"], address: "llm.example.com")
    setup.add(first, model: "a")
    setup.add(second)
    setup.backup = AIModelChoice(connectionID: second.id, model: "b")
    func order(_ job: AIJob) -> [UUID] { setup.candidates(for: job).map(\.connectionID) }
    // Unknown is not no, whoever makes the model.
    #expect(setup.searchesWeb(AIModelChoice(connectionID: first.id, model: "a")) == nil)
    #expect(order(.research) == [first.id, second.id])
    first.webSearch = ["a": false]
    setup.update(first)
    #expect(order(.research) == [second.id])
    #expect(order(.writing) == [first.id, second.id])
    second.webSearch = ["b": false]
    setup.update(second)
    #expect(order(.research) == [first.id, second.id])
}

@Test func aModelLeavesTheListOnlyWhenNoDatedNameIsLeft() {
    let key = connection(.anthropic, ["claude-haiku-4-5-20251001"])
    #expect(!key.hasDropped("claude-haiku-4-5"))
    #expect(key.hasDropped("claude-haiku-4"))
    #expect(!connection(.anthropic, []).hasDropped("anything"))
}

@Test func theBackupAnswersWithItsOwnKeyModelAndAddress() async throws {
    let routes = [
        AIRoute(provider: .custom, model: "a", apiKey: "one", address: "first.example.com"),
        AIRoute(provider: .custom, model: "b", apiKey: "two", address: "second.example.com")
    ]
    var asked: [String] = []
    let answer = try await AIRouteRunner.run(routes) { route -> String in
        let url = try AICustomEndpoint.url(path: "/models").absoluteString
        asked.append(url)
        if route.apiKey == "one" { throw AIServiceError.noAnswer(service: "a", reason: .down(502)) }
        return route.model
    }
    #expect(answer == "b")
    #expect(asked == ["https://first.example.com/v1/models", "https://second.example.com/v1/models"])
}

@Test func anAnswerKnowsWhichSavedKeyPaidForIt() async throws {
    let routes = [
        AIRoute(provider: .custom, model: "a", apiKey: "sk-one-1111", keyName: "Work"),
        AIRoute(provider: .custom, model: "b", apiKey: "sk-two-2222", keyName: "Home")
    ]
    let usage = try await AIRouteRunner.run(routes) { route -> AIUsageMetrics in
        if route.model == "a" { throw AIServiceError.unauthorized }
        return AIUsageMetrics(totalTokens: 1)
    }
    #expect(usage.key == AIKeyLabel(name: "Home", ending: "2222"))
    #expect(AIUsageMetrics(totalTokens: 1).key == nil)
}

@Test func settingsCopiedToTheSharePanelBeforeKeyNamesStillLoad() throws {
    let old = try JSONSerialization.data(withJSONObject: ["connectionID": UUID().uuidString, "providerID": "openai", "model": "m", "address": ""])
    #expect(try JSONDecoder().decode(SharedAIRoute.self, from: old).keyName == nil)
}

@Test func onlyFailuresAnotherModelCouldFixMoveOn() {
    let first = AIRoute(provider: .openAI, model: "a", apiKey: "one")
    let sameService = AIRoute(provider: .openAI, model: "a", apiKey: "two")
    let other = AIRoute(provider: .anthropic, model: "b", apiKey: "three")
    let down = AIServiceError.noAnswer(service: "s", reason: .down(500))
    let gone = AIServiceError.modelUnavailable(model: "a", service: "s")
    #expect(AIRouteRunner.shouldMoveOn(after: AIServiceError.unauthorized, from: first, to: sameService))
    #expect(!AIRouteRunner.shouldMoveOn(after: down, from: first, to: sameService))
    #expect(AIRouteRunner.shouldMoveOn(after: down, from: first, to: other))
    #expect(!AIRouteRunner.shouldMoveOn(after: gone, from: first, to: sameService))
    #expect(AIRouteRunner.shouldMoveOn(after: gone, from: first, to: other))
    #expect(!AIRouteRunner.shouldMoveOn(after: AIServiceError.noAnswer(service: "s", reason: .timedOut), from: first, to: other))
    #expect(!AIRouteRunner.shouldMoveOn(after: AIServiceError.answerCutOff, from: first, to: other))
}

@Test func aSetupSavedBeforeChecksExistedStillLoads() throws {
    let old = try JSONSerialization.data(withJSONObject: ["id": UUID().uuidString, "providerID": "custom", "name": "n", "address": "x", "keyEnding": "1234", "models": ["a"]])
    #expect(try JSONDecoder().decode(AIConnection.self, from: old).webSearch == nil)
}

@Test func aSearchCountsOnlyWithSources() async throws {
    CannedAI.install()
    func search(_ model: String, at address: String) async throws -> AIModelCheck.Search {
        try await AIModelCheck.search(route: AIRoute(provider: .custom, model: model, apiKey: "k", address: address)).result
    }
    #expect(try await search("gpt-6.2-sol", at: "llm.example.com") == .works)
    #expect(try await search("claude-sonnet-5-6", at: "llm.example.com") == .works)
    #expect(try await search("gpt-6-luna", at: "llm.example.com") == .fails("It answered without searching."))
    // An address with no search endpoint is a plain no, with the reason.
    guard case .fails(let reason) = try await search("llama-4", at: "chat.example.com") else { Issue.record("no verdict"); return }
    #expect(reason == "The address has nothing that answers a search.")
    _ = try await AIModelCheck.answer(route: AIRoute(provider: .custom, model: "llama-4", apiKey: "k", address: "chat.example.com"))
    // A refused key says nothing about the model.
    await #expect(throws: AIServiceError.self) {
        try await AIModelCheck.search(route: AIRoute(provider: .anthropic, model: "claude-sonnet-5-6", apiKey: "k"))
    }
}

@Test func searchSupportFollowsTheRoute() async throws {
    let routes = [AIRoute(provider: .custom, model: "a", apiKey: "k", address: "llm.example.com", searchesWeb: true)]
    #expect(try await AIRouteRunner.run(routes) { _ in AICompletionClient.searchesWeb })
    #expect(!AICompletionClient.searchesWeb)
}
