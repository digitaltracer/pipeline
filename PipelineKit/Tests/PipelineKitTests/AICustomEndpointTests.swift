import Foundation
import Testing
@testable import PipelineKit

@Test func customEndpointFillsInSchemeAndVersionSegment() {
    #expect(AICustomEndpoint.normalizedBase("example.com/llm/") == "https://example.com/llm/v1")
    #expect(AICustomEndpoint.normalizedBase("  example.com  ") == "https://example.com/v1")
    #expect(AICustomEndpoint.normalizedBase("https://example.com/v1/") == "https://example.com/v1")
    #expect(AICustomEndpoint.normalizedBase("HTTPS://Example.com/api/V1") == "HTTPS://Example.com/api/V1")
}

@Test func customEndpointRejectsPlainHTTPAndEmptyInput() {
    #expect(AICustomEndpoint.normalizedBase("http://localhost:11434") == nil)
    #expect(AICustomEndpoint.normalizedBase("") == nil)
    #expect(AICustomEndpoint.normalizedBase("   ") == nil)
    #expect(AICustomEndpoint.normalizedBase("https://") == nil)
}

@Test func customEndpointBuildsRequestURLs() throws {
    let url = try AICustomEndpoint.url(path: "/chat/completions", domain: "example.com/llm")
    #expect(url.absoluteString == "https://example.com/llm/v1/chat/completions")
}

@Test func customEndpointExplainsAMissingOrInvalidDomain() {
    #expect(throws: AIServiceError.self) {
        try AICustomEndpoint.url(path: "/models", domain: "  ")
    }
    #expect(throws: AIServiceError.self) {
        try AICustomEndpoint.url(path: "/models", domain: "http://example.com")
    }
}

@Test func customProviderIsRegisteredWithoutWebSearch() {
    #expect(AIProvider.allCases.contains(.custom))
    #expect(AIProvider.custom.providerID == "custom")
    #expect(AIProvider.custom.defaultModels.isEmpty)
    #expect(!AICompletionClient.supportsWebSearch(provider: .custom, model: "gpt-5"))
}

@Test func customModelListDropsNonChatModelsByName() {
    let ids = ["text-embedding-3-large", "gpt-5", "whisper-1", "claude-sonnet-4-5", " gpt-5 ", "dall-e-3"]
    #expect(ModelCatalogService.customChatModelIDs(from: ids) == ["claude-sonnet-4-5", "gpt-5"])
}

@Test func customModelListKeepsEverythingWhenTheFilterWouldEmptyIt() {
    #expect(ModelCatalogService.customChatModelIDs(from: ["embed-a", "embed-b"]) == ["embed-a", "embed-b"])
}

@Test func chatCompletionReadsPlainContentAndUsage() throws {
    let json: [String: Any] = [
        "choices": [["message": ["content": " {\"ok\":true} "], "finish_reason": "stop"]],
        "usage": ["prompt_tokens": 10, "completion_tokens": 5, "total_tokens": 15]
    ]
    let response = try AICompletionClient.chatCompletionResponse(from: json, model: "m", providerName: "Custom")
    #expect(response.text == "{\"ok\":true}")
    #expect(response.usage?.totalTokens == 15)
}

@Test func chatCompletionFallsBackToJSONInsideReasoning() throws {
    let json: [String: Any] = [
        "choices": [["message": ["content": "", "reasoning_content": "thinking... {\"ok\":true}"], "finish_reason": "length"]]
    ]
    let response = try AICompletionClient.chatCompletionResponse(from: json, model: "m", providerName: "Custom")
    #expect(response.text.contains("{\"ok\":true}"))
}

@Test func chatCompletionRejectsReasoningWithoutAnAnswer() {
    let json: [String: Any] = [
        "choices": [["message": ["content": "", "reasoning_content": "still thinking"], "finish_reason": "length"]]
    ]
    #expect(throws: AIServiceError.self) {
        try AICompletionClient.chatCompletionResponse(from: json, model: "m", providerName: "Custom")
    }
}
