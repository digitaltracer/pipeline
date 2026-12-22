import Foundation

public enum AIProvider: String, CaseIterable, Identifiable, Sendable {
    case openAI = "OpenAI"
    case anthropic = "Anthropic"
    case gemini = "Google Gemini"
    /// An OpenAI-compatible service at a domain the user supplies; see `AICustomEndpoint`.
    case custom = "Custom"

    public var id: String { providerID }

    public var descriptor: AIProviderDescriptor {
        AIProviderRegistry.descriptor(for: self)
    }

    public var providerID: String { descriptor.providerID }
    public var icon: String { descriptor.icon }
    public var defaultModels: [String] { descriptor.defaultModels }
    public var models: [String] { defaultModels }
    public var keychainKey: String { descriptor.keychainAccount }
    public var aboutText: String { descriptor.aboutText }
    public var apiKeyURL: String { descriptor.apiKeyURL }
}

public struct AIProviderDescriptor: Sendable {
    public let provider: AIProvider
    public let providerID: String
    public let icon: String
    public let keychainAccount: String
    public let aboutText: String
    public let apiKeyURL: String
    public let defaultModels: [String]

    public init(
        provider: AIProvider,
        providerID: String,
        icon: String,
        keychainAccount: String,
        aboutText: String,
        apiKeyURL: String,
        defaultModels: [String]
    ) {
        self.provider = provider
        self.providerID = providerID
        self.icon = icon
        self.keychainAccount = keychainAccount
        self.aboutText = aboutText
        self.apiKeyURL = apiKeyURL
        self.defaultModels = defaultModels
    }
}

/// The built-in model lists stand in until a provider's live list loads; the first is the default. They hold models the
/// providers' own pages listed as available on 22 December 2026.
public enum AIProviderRegistry {
    public static let allDescriptors: [AIProviderDescriptor] = [
        AIProviderDescriptor(
            provider: .openAI,
            providerID: "openai",
            icon: "brain",
            keychainAccount: "com.pipeline.openai-api-key",
            aboutText: "OpenAI provides GPT and reasoning models for job posting parsing.",
            apiKeyURL: "https://platform.openai.com/api-keys",
            defaultModels: [
                "gpt-6.2-sol",
                "gpt-6.3-astra",
                "gpt-6.1-terra",
                "gpt-6-luna"
            ]
        ),
        AIProviderDescriptor(
            provider: .anthropic,
            providerID: "anthropic",
            icon: "sparkles",
            keychainAccount: "com.pipeline.anthropic-api-key",
            aboutText: "Anthropic provides Claude models with strong reasoning and structured output.",
            apiKeyURL: "https://console.anthropic.com/",
            defaultModels: [
                "claude-sonnet-5-6",
                "claude-opus-5-6",
                "claude-fable-5-2",
                "claude-haiku-5-5"
            ]
        ),
        AIProviderDescriptor(
            provider: .gemini,
            providerID: "gemini",
            icon: "wand.and.stars",
            keychainAccount: "com.pipeline.gemini-api-key",
            aboutText: "Google Gemini offers fast and capable multimodal models.",
            apiKeyURL: "https://ai.google.dev/aistudio",
            defaultModels: [
                "gemini-4-neon",
                "gemini-4-carbon",
                "gemini-helium",
                "gemini-3.5-flash-lite"
            ]
        ),
        AIProviderDescriptor(
            provider: .custom,
            providerID: "custom",
            icon: "network",
            keychainAccount: "com.pipeline.custom-api-key",
            aboutText: "Any service that speaks the OpenAI chat completions API at a domain you supply, such as a proxy or a self-hosted gateway. Features that need live web search are unavailable.",
            apiKeyURL: "",
            defaultModels: []
        )
    ]

    public static func descriptor(for provider: AIProvider) -> AIProviderDescriptor {
        allDescriptors.first { $0.provider == provider } ?? allDescriptors[0]
    }
}
