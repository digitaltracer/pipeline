import Foundation

public enum JobParsingServiceFactory {
    public static func service(
        for provider: AIProvider,
        apiKey: String,
        contentProvider: WebContentProvider
    ) -> AIServiceProtocol {
        switch provider {
        case .openAI:
            return OpenAIService(apiKey: apiKey, contentProvider: contentProvider)
        case .anthropic:
            return AnthropicService(apiKey: apiKey, contentProvider: contentProvider)
        case .gemini:
            return GeminiService(apiKey: apiKey, contentProvider: contentProvider)
        case .custom:
            // An unset or invalid domain yields an empty URL, which the parser reports as invalid.
            let url = (try? AICustomEndpoint.url(path: "/chat/completions").absoluteString) ?? ""
            return OpenAIService(
                apiKey: apiKey,
                contentProvider: contentProvider,
                chatCompletionsURL: url
            )
        }
    }
}
