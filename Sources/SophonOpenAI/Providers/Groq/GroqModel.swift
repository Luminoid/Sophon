//
//  GroqModel.swift
//  SophonOpenAI
//
//  Groq catalog and endpoint. Verified against console.groq.com/docs (models,
//  rate limits, deprecations) on 2026-09-23: the two gpt-oss production models
//  are on the free plan (gpt-oss-120b at 30 RPM, 1K RPD, 200K TPD). The Llama
//  pair was shut down for free and developer keys on 2026-08-16 (enterprise
//  contracts excepted) and stays only so stored selections walk to gpt-oss.
//  No production model accepts image input.
//

import Foundation
import SophonCore

public enum GroqModel: OpenAICompatibleModel {
    case gptOSS120B
    case gptOSS20B
    case llama3370BVersatile
    case llama318BInstant
    case custom(String)

    public static let allStandardCases: [Self] = [.gptOSS120B, .gptOSS20B, .llama3370BVersatile, .llama318BInstant]
    public static let recommendedDefault: Self = .gptOSS120B
    public static let recommendedFallback: Self = .gptOSS20B

    public static let freeAccess: LLMProviderFreeAccess = .permanentTier(
        note: "Free plan on every production model (for example gpt-oss-120b at 30 requests and 8K tokens per minute, 1K requests and 200K tokens per day); "
            + "a payment method is needed only to upgrade to the Developer tier."
    )

    public static let defaultEndpoint = OpenAIEndpoint(
        displayName: "Groq",
        keyPrefix: "groq",
        baseURL: OpenAIEndpoint.url("https://api.groq.com/openai/v1"),
        wireFormat: .chatCompletions,
        structuredOutputMode: .jsonSchema,
        freeAccess: freeAccess,
        keyHintURL: URL(string: "https://console.groq.com/keys")
    )

    private static let contextWindow = 131_072
    /// Free and developer keys lost the Llama models on this date.
    private static let llamaShutdown = LLMModelInfo.day(2026, 8, 16)

    public var customModelID: String? {
        if case let .custom(id) = self { return id }
        return nil
    }

    public var info: LLMModelInfo {
        switch self {
        case .gptOSS120B:
            LLMModelInfo(
                modelID: "openai/gpt-oss-120b", displayName: "GPT-OSS 120B", storageKey: "gptOSS120B", tier: .free,
                pricing: LLMModelPricing(input: 0.15, output: 0.60), supportsImageInput: false, contextWindow: Self.contextWindow
            )
        case .gptOSS20B:
            LLMModelInfo(
                modelID: "openai/gpt-oss-20b", displayName: "GPT-OSS 20B", storageKey: "gptOSS20B", tier: .free,
                pricing: LLMModelPricing(input: 0.075, output: 0.30), supportsImageInput: false, contextWindow: Self.contextWindow
            )
        case .llama3370BVersatile:
            LLMModelInfo(
                modelID: "llama-3.3-70b-versatile",
                displayName: "Llama 3.3 70B Versatile (retired)",
                storageKey: "llama3370BVersatile",
                lifecycle: .retired(Self.llamaShutdown),
                supportsImageInput: false,
                contextWindow: Self.contextWindow
            )
        case .llama318BInstant:
            LLMModelInfo(
                modelID: "llama-3.1-8b-instant",
                displayName: "Llama 3.1 8B Instant (retired)",
                storageKey: "llama318BInstant",
                lifecycle: .retired(Self.llamaShutdown),
                supportsImageInput: false,
                contextWindow: Self.contextWindow
            )
        case let .custom(id):
            LLMModelInfo.custom(id)
        }
    }

    /// Groq's documented replacements for the retired Llama pair.
    public var successor: Self? {
        switch self {
        case .llama3370BVersatile: .gptOSS120B
        case .llama318BInstant: .gptOSS20B
        default: nil
        }
    }
}

public typealias GroqClientConfiguration = OpenAICompatibleConfiguration<GroqModel>
public typealias GroqAPIClient = OpenAICompatibleClient<GroqModel>
