//
//  OpenAIModel+Catalog.swift
//  SophonOpenAI
//
//  OpenAI API catalog. Checked against developers.openai.com (models,
//  pricing, deprecations and changelog) on 2026-12-17. Rates are Standard
//  prices for short prompts. Use the API shutdown schedule for each alias,
//  since ChatGPT retirement dates can differ. The January 2027 EU processing
//  change for GPT-5.4 applies only to fast/priority requests.
//

import Foundation
import SophonCore

public extension OpenAIModel {
    static let allStandardCases: [Self] = [
        .gpt63Astra, .gpt62Astra, .gpt62Sol, .gpt61Terra,
        .gpt6Astra, .gpt61Sol, .gpt6Sol, .gpt6Luna, .gpt56Sol, .gpt56Terra, .gpt56Luna,
        .gpt55, .gpt54, .gpt54Mini, .gpt54Nano,
        .gpt5, .gpt5Mini, .gpt5Nano,
        .gpt41, .gpt41Mini, .gpt41Nano, .gpt4o, .gpt4oMini,
    ]

    /// The day this catalog was last checked against the provider's pages.
    static let verifiedOn = LLMModelInfo.day(2026, 12, 17)
    /// Cheapest current multimodal model of the flagship line.
    static let recommendedDefault: Self = .gpt6Luna
    /// The previous generation's Luna: same shape and window, so a GPT-6 rollback lands somewhere familiar.
    static let recommendedFallback: Self = .gpt56Luna

    /// New accounts use prepaid billing. Credit grants and subscription benefits depend on eligibility.
    static let freeAccess: LLMProviderFreeAccess = .none

    private static let shutdownGPT5 = LLMModelInfo.day(2026, 12, 11)
    private static let shutdownGPT41Nano = LLMModelInfo.day(2026, 10, 23)
    private static let shutdownGPT4 = LLMModelInfo.day(2027, 1, 14)
    private static let shutdownGPT54Nano = LLMModelInfo.day(2027, 4, 1)

    var info: LLMModelInfo {
        switch self {
        case .gpt63Astra:
            LLMModelInfo(
                modelID: "gpt-6.3-astra", displayName: "GPT-6.3 Astra", storageKey: "gpt63Astra",
                generation: 6.3, releaseDate: LLMModelInfo.day(2026, 12, 11), pricing: LLMModelPricing(input: 8.00, output: 40.00),
                supportsTemperature: false, contextWindow: 1_050_000
            )
        case .gpt62Astra:
            LLMModelInfo(
                modelID: "gpt-6.2-astra", displayName: "GPT-6.2 Astra", storageKey: "gpt62Astra",
                generation: 6.2, releaseDate: LLMModelInfo.day(2026, 11, 17), pricing: LLMModelPricing(input: 8.00, output: 40.00),
                supportsTemperature: false, contextWindow: 1_050_000
            )
        case .gpt62Sol:
            LLMModelInfo(
                modelID: "gpt-6.2-sol", displayName: "GPT-6.2 Sol", storageKey: "gpt62Sol",
                generation: 6.2, releaseDate: LLMModelInfo.day(2026, 11, 17), pricing: LLMModelPricing(input: 2.00, output: 10.00),
                supportsTemperature: false, contextWindow: 1_050_000
            )
        case .gpt61Terra:
            LLMModelInfo(
                modelID: "gpt-6.1-terra", displayName: "GPT-6.1 Terra", storageKey: "gpt61Terra",
                generation: 6.1, releaseDate: LLMModelInfo.day(2026, 10, 26), pricing: LLMModelPricing(input: 1.00, output: 5.00),
                supportsTemperature: false, contextWindow: 1_050_000
            )
        case .gpt6Astra:
            LLMModelInfo(
                modelID: "gpt-6-astra", displayName: "GPT-6 Astra", storageKey: "gpt6Astra",
                generation: 6.0, releaseDate: LLMModelInfo.day(2026, 9, 3), pricing: LLMModelPricing(input: 10.00, output: 50.00),
                supportsTemperature: false, contextWindow: 1_050_000
            )
        case .gpt61Sol:
            LLMModelInfo(
                modelID: "gpt-6.1-sol", displayName: "GPT-6.1 Sol", storageKey: "gpt61Sol",
                generation: 6.1, releaseDate: LLMModelInfo.day(2026, 9, 29), pricing: LLMModelPricing(input: 2.00, output: 10.00),
                supportsTemperature: false, contextWindow: 1_050_000
            )
        case .gpt6Sol:
            LLMModelInfo(
                modelID: "gpt-6-sol", displayName: "GPT-6 Sol", storageKey: "gpt6Sol",
                generation: 6.0, releaseDate: LLMModelInfo.day(2026, 9, 22), pricing: LLMModelPricing(input: 2.00, output: 10.00),
                supportsTemperature: false, contextWindow: 1_050_000
            )
        case .gpt6Luna:
            LLMModelInfo(
                modelID: "gpt-6-luna", displayName: "GPT-6 Luna", storageKey: "gpt6Luna",
                generation: 6.0, releaseDate: LLMModelInfo.day(2026, 9, 22), pricing: LLMModelPricing(input: 0.10, output: 0.50),
                supportsTemperature: false, contextWindow: 1_050_000
            )
        case .gpt56Sol:
            LLMModelInfo(
                modelID: "gpt-5.6-sol", displayName: "GPT-5.6 Sol", storageKey: "gpt56Sol",
                generation: 5.6, releaseDate: LLMModelInfo.day(2026, 7, 9),
                pricing: LLMModelPricing(input: 5.00, output: 30.00), supportsTemperature: false, contextWindow: 1_050_000
            )
        case .gpt56Terra:
            LLMModelInfo(
                modelID: "gpt-5.6-terra", displayName: "GPT-5.6 Terra", storageKey: "gpt56Terra",
                generation: 5.6, releaseDate: LLMModelInfo.day(2026, 7, 9),
                pricing: LLMModelPricing(input: 2.00, output: 12.00), supportsTemperature: false, contextWindow: 1_050_000
            )
        case .gpt56Luna:
            LLMModelInfo(
                modelID: "gpt-5.6-luna", displayName: "GPT-5.6 Luna", storageKey: "gpt56Luna",
                generation: 5.6, releaseDate: LLMModelInfo.day(2026, 7, 9),
                pricing: LLMModelPricing(input: 0.20, output: 1.20), supportsTemperature: false, contextWindow: 1_050_000
            )
        case .gpt55:
            LLMModelInfo(
                modelID: "gpt-5.5", displayName: "GPT-5.5", storageKey: "gpt55",
                generation: 5.5, releaseDate: LLMModelInfo.day(2026, 4, 24),
                pricing: LLMModelPricing(input: 5.00, output: 30.00), supportsTemperature: false, contextWindow: 1_050_000
            )
        case .gpt54:
            LLMModelInfo(
                modelID: "gpt-5.4", displayName: "GPT-5.4", storageKey: "gpt54",
                generation: 5.4, releaseDate: LLMModelInfo.day(2026, 3, 5),
                pricing: LLMModelPricing(input: 2.50, output: 15.00), supportsTemperature: false, contextWindow: 1_050_000
            )
        case .gpt54Mini:
            LLMModelInfo(
                modelID: "gpt-5.4-mini", displayName: "GPT-5.4 mini", storageKey: "gpt54Mini",
                generation: 5.4, releaseDate: LLMModelInfo.day(2026, 3, 17),
                pricing: LLMModelPricing(input: 0.75, output: 4.50), supportsTemperature: false, contextWindow: 400_000
            )
        case .gpt54Nano:
            LLMModelInfo(
                modelID: "gpt-5.4-nano", displayName: "GPT-5.4 nano", storageKey: "gpt54Nano",
                lifecycle: .deprecated(shutdown: Self.shutdownGPT54Nano), generation: 5.4, releaseDate: LLMModelInfo.day(2026, 3, 17),
                pricing: LLMModelPricing(input: 0.20, output: 1.25), supportsTemperature: false, contextWindow: 400_000
            )
        case .gpt5:
            LLMModelInfo(
                modelID: "gpt-5", displayName: "GPT-5", storageKey: "gpt5",
                lifecycle: .retired(Self.shutdownGPT5), generation: 5.0, releaseDate: LLMModelInfo.day(2025, 8, 7),
                pricing: LLMModelPricing(input: 1.25, output: 10.00), supportsTemperature: false, contextWindow: 400_000
            )
        case .gpt5Mini:
            LLMModelInfo(
                modelID: "gpt-5-mini", displayName: "GPT-5 mini", storageKey: "gpt5Mini",
                lifecycle: .retired(Self.shutdownGPT5), generation: 5.0, releaseDate: LLMModelInfo.day(2025, 8, 7),
                pricing: LLMModelPricing(input: 0.25, output: 2.00), supportsTemperature: false, contextWindow: 400_000
            )
        case .gpt5Nano:
            LLMModelInfo(
                modelID: "gpt-5-nano", displayName: "GPT-5 nano", storageKey: "gpt5Nano",
                lifecycle: .retired(Self.shutdownGPT5), generation: 5.0, releaseDate: LLMModelInfo.day(2025, 8, 7),
                pricing: LLMModelPricing(input: 0.05, output: 0.40), supportsTemperature: false, contextWindow: 400_000
            )
        case .gpt41:
            LLMModelInfo(
                modelID: "gpt-4.1", displayName: "GPT-4.1", storageKey: "gpt41",
                lifecycle: .deprecated(shutdown: Self.shutdownGPT4), generation: 4.1, releaseDate: LLMModelInfo.day(2025, 4, 14),
                pricing: LLMModelPricing(input: 2.00, output: 8.00), contextWindow: 1_047_576
            )
        case .gpt41Mini:
            LLMModelInfo(
                modelID: "gpt-4.1-mini", displayName: "GPT-4.1 mini", storageKey: "gpt41Mini",
                lifecycle: .deprecated(shutdown: Self.shutdownGPT4), generation: 4.1, releaseDate: LLMModelInfo.day(2025, 4, 14),
                pricing: LLMModelPricing(input: 0.40, output: 1.60), contextWindow: 1_047_576
            )
        case .gpt41Nano:
            LLMModelInfo(
                modelID: "gpt-4.1-nano", displayName: "GPT-4.1 nano", storageKey: "gpt41Nano",
                lifecycle: .retired(Self.shutdownGPT41Nano), generation: 4.1, releaseDate: LLMModelInfo.day(2025, 4, 14),
                pricing: LLMModelPricing(input: 0.10, output: 0.40), contextWindow: 1_047_576
            )
        case .gpt4o:
            LLMModelInfo(
                modelID: "gpt-4o", displayName: "GPT-4o", storageKey: "gpt4o",
                lifecycle: .deprecated(shutdown: Self.shutdownGPT4), generation: 4.0, releaseDate: LLMModelInfo.day(2024, 5, 13),
                pricing: LLMModelPricing(input: 2.50, output: 10.00), contextWindow: 128_000
            )
        case .gpt4oMini:
            LLMModelInfo(
                modelID: "gpt-4o-mini", displayName: "GPT-4o mini", storageKey: "gpt4oMini",
                lifecycle: .deprecated(shutdown: Self.shutdownGPT4), generation: 4.0, releaseDate: LLMModelInfo.day(2024, 7, 18),
                pricing: LLMModelPricing(input: 0.15, output: 0.60), contextWindow: 128_000
            )
        case let .custom(id):
            LLMModelInfo.custom(id)
        }
    }

    /// OpenAI's recommended API migrations, including aliases already shut down.
    var successor: Self? {
        switch self {
        case .gpt5: .gpt62Sol
        case .gpt5Mini: .gpt61Terra
        case .gpt41Nano: .gpt56Luna
        case .gpt4o, .gpt4oMini, .gpt41, .gpt41Mini, .gpt5Nano, .gpt54Nano: .gpt6Luna
        default: nil
        }
    }
}
