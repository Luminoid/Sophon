//
//  GroqModel+Catalog.swift
//  SophonOpenAI
//
//  Groq catalog. Verified against console.groq.com/docs (models, rate
//  limits, deprecations) on 2026-12-17: the two gpt-oss production models are
//  on the free plan (gpt-oss-120b at 10 RPM, 100 RPD, 200K TPD). The Llama
//  pair was shut down for free and developer keys on 2026-08-16 (enterprise
//  contracts excepted) and stays only so stored selections walk to gpt-oss;
//  the models page still lists it, marked Enterprise / Contact Sales, which a
//  bring-your-own-key user cannot reach.
//  No production model accepts image input. The preview qwen/qwen3.8-27b is
//  not a preset: Groq marks preview models for evaluation only.
//

import Foundation
import SophonCore

public extension GroqModel {
    static let allStandardCases: [Self] = [.gptOSS120B, .gptOSS20B, .llama3370BVersatile, .llama318BInstant]
    /// The day this catalog was last checked against the provider's pages.
    static let verifiedOn = LLMModelInfo.day(2026, 12, 17)
    static let recommendedDefault: Self = .gptOSS120B
    static let recommendedFallback: Self = .gptOSS20B

    static let freeAccess: LLMProviderFreeAccess = .permanentTier(
        note: "Free plan on every production model (for example gpt-oss-120b at 10 requests and 8K tokens per minute, 100 requests and 200K tokens per day); "
            + "a payment method is needed only to upgrade to the Developer tier."
    )

    private static let contextWindow = 131_072
    /// Free and developer keys lost the Llama models on this date.
    private static let llamaShutdown = LLMModelInfo.day(2026, 8, 16)

    var info: LLMModelInfo {
        switch self {
        case .gptOSS120B:
            LLMModelInfo(
                modelID: "openai/gpt-oss-120b", displayName: "GPT-OSS 120B", storageKey: "gptOSS120B", tier: .free,
                pricing: LLMModelPricing(input: 0.33, output: 0.71), supportsImageInput: false, contextWindow: Self.contextWindow
            )
        case .gptOSS20B:
            LLMModelInfo(
                modelID: "openai/gpt-oss-20b", displayName: "GPT-OSS 20B", storageKey: "gptOSS20B", tier: .free,
                pricing: LLMModelPricing(input: 0.17, output: 0.36), supportsImageInput: false, contextWindow: Self.contextWindow
            )
        case .llama3370BVersatile:
            LLMModelInfo(
                modelID: "llama-3.3-70b-versatile",
                displayName: "Llama 3.3 70B Versatile",
                storageKey: "llama3370BVersatile",
                lifecycle: .retired(Self.llamaShutdown),
                supportsImageInput: false,
                contextWindow: Self.contextWindow
            )
        case .llama318BInstant:
            LLMModelInfo(
                modelID: "llama-3.1-8b-instant",
                displayName: "Llama 3.1 8B Instant",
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
    var successor: Self? {
        switch self {
        case .llama3370BVersatile: .gptOSS120B
        case .llama318BInstant: .gptOSS20B
        default: nil
        }
    }
}
