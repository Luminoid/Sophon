//
//  OpenAIModel+Catalog.swift
//  SophonOpenAI
//
//  OpenAI catalog. Verified against developers.openai.com (models, pricing,
//  deprecations, changelog) on 2026-10-10: GPT-6 Astra, GPT-6.1 Sol (released
//  2026-09-29), GPT-6 Sol and Luna (2026-09-22), and the GPT-5.6 line are
//  current. Shutdowns: gpt-4.1-nano on 2026-10-23, the GPT-5 line on
//  2026-12-11 (the deprecations page names the dated GPT-5 snapshots; the
//  catalog applies the date to the undated aliases that point at them), and
//  gpt-5.4-nano on 2027-04-01 (announced 2026-10-01, with gpt-6-luna as the
//  replacement). Reasoning models (GPT-5 and later) reject sampling
//  parameters. Prompts above 272K input tokens on the 1M-window models bill
//  at a surcharge (on GPT-6.1 Sol: 2x input and cache rates, 1.5x output, for
//  the whole request); `pricing` records the base rates.
//

import Foundation
import SophonCore

public extension OpenAIModel {
    static let allStandardCases: [Self] = [
        .gpt6Astra, .gpt61Sol, .gpt6Sol, .gpt6Luna, .gpt56Sol, .gpt56Terra, .gpt56Luna,
        .gpt55, .gpt54, .gpt54Mini, .gpt54Nano,
        .gpt5, .gpt5Mini, .gpt5Nano,
        .gpt41, .gpt41Mini, .gpt41Nano, .gpt4o, .gpt4oMini,
    ]

    /// The day this catalog was last checked against the provider's pages.
    static let verifiedOn = LLMModelInfo.day(2026, 10, 10)
    /// Cheapest current multimodal model of the flagship line.
    static let recommendedDefault: Self = .gpt6Luna
    /// The previous generation's Luna: same shape and window, so a GPT-6 rollback lands somewhere familiar.
    static let recommendedFallback: Self = .gpt56Luna

    static let freeAccess: LLMProviderFreeAccess = .trialCredit(
        note: "A rate-limited free trial tier for new accounts (no published dollar amount); "
            + "complimentary daily tokens for organizations that opt into data sharing, documented for GPT-5 and older models."
    )

    private static let shutdownGPT5 = LLMModelInfo.day(2026, 12, 11)
    private static let shutdownGPT41Nano = LLMModelInfo.day(2026, 10, 23)
    private static let shutdownGPT54Nano = LLMModelInfo.day(2027, 4, 1)

    var info: LLMModelInfo {
        switch self {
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
                generation: 5.6, pricing: LLMModelPricing(input: 4.00, output: 20.00),
                supportsTemperature: false, contextWindow: 1_050_000
            )
        case .gpt56Terra:
            LLMModelInfo(
                modelID: "gpt-5.6-terra", displayName: "GPT-5.6 Terra", storageKey: "gpt56Terra",
                generation: 5.6, pricing: LLMModelPricing(input: 2.00, output: 12.00),
                supportsTemperature: false, contextWindow: 1_050_000
            )
        case .gpt56Luna:
            LLMModelInfo(
                modelID: "gpt-5.6-luna", displayName: "GPT-5.6 Luna", storageKey: "gpt56Luna",
                generation: 5.6, pricing: LLMModelPricing(input: 0.20, output: 1.20),
                supportsTemperature: false, contextWindow: 1_050_000
            )
        case .gpt55:
            LLMModelInfo(
                modelID: "gpt-5.5", displayName: "GPT-5.5", storageKey: "gpt55",
                generation: 5.5, pricing: LLMModelPricing(input: 5.00, output: 30.00),
                supportsTemperature: false, contextWindow: 1_050_000
            )
        case .gpt54:
            LLMModelInfo(
                modelID: "gpt-5.4", displayName: "GPT-5.4", storageKey: "gpt54",
                generation: 5.4, pricing: LLMModelPricing(input: 2.50, output: 15.00),
                supportsTemperature: false, contextWindow: 1_050_000
            )
        case .gpt54Mini:
            LLMModelInfo(
                modelID: "gpt-5.4-mini", displayName: "GPT-5.4 mini", storageKey: "gpt54Mini",
                generation: 5.4, pricing: LLMModelPricing(input: 0.75, output: 4.50),
                supportsTemperature: false, contextWindow: 400_000
            )
        case .gpt54Nano:
            LLMModelInfo(
                modelID: "gpt-5.4-nano", displayName: "GPT-5.4 nano", storageKey: "gpt54Nano",
                lifecycle: .deprecated(shutdown: Self.shutdownGPT54Nano), generation: 5.4, pricing: LLMModelPricing(input: 0.20, output: 1.25),
                supportsTemperature: false, contextWindow: 400_000
            )
        case .gpt5:
            LLMModelInfo(
                modelID: "gpt-5", displayName: "GPT-5", storageKey: "gpt5",
                lifecycle: .deprecated(shutdown: Self.shutdownGPT5), generation: 5.0, pricing: LLMModelPricing(input: 1.25, output: 10.00),
                supportsTemperature: false, contextWindow: 400_000
            )
        case .gpt5Mini:
            LLMModelInfo(
                modelID: "gpt-5-mini", displayName: "GPT-5 mini", storageKey: "gpt5Mini",
                lifecycle: .deprecated(shutdown: Self.shutdownGPT5), generation: 5.0, pricing: LLMModelPricing(input: 0.25, output: 2.00),
                supportsTemperature: false, contextWindow: 400_000
            )
        case .gpt5Nano:
            LLMModelInfo(
                modelID: "gpt-5-nano", displayName: "GPT-5 nano", storageKey: "gpt5Nano",
                lifecycle: .deprecated(shutdown: Self.shutdownGPT5), generation: 5.0, pricing: LLMModelPricing(input: 0.05, output: 0.40),
                supportsTemperature: false, contextWindow: 400_000
            )
        case .gpt41:
            LLMModelInfo(
                modelID: "gpt-4.1", displayName: "GPT-4.1", storageKey: "gpt41",
                generation: 4.1, pricing: LLMModelPricing(input: 2.00, output: 8.00), contextWindow: 1_047_576
            )
        case .gpt41Mini:
            LLMModelInfo(
                modelID: "gpt-4.1-mini", displayName: "GPT-4.1 mini", storageKey: "gpt41Mini",
                generation: 4.1, pricing: LLMModelPricing(input: 0.40, output: 1.60), contextWindow: 1_047_576
            )
        case .gpt41Nano:
            LLMModelInfo(
                modelID: "gpt-4.1-nano", displayName: "GPT-4.1 nano", storageKey: "gpt41Nano",
                lifecycle: .deprecated(shutdown: Self.shutdownGPT41Nano), generation: 4.1, pricing: LLMModelPricing(input: 0.10, output: 0.40), contextWindow: 1_047_576
            )
        case .gpt4o:
            LLMModelInfo(
                modelID: "gpt-4o", displayName: "GPT-4o", storageKey: "gpt4o",
                generation: 4.0, pricing: LLMModelPricing(input: 2.50, output: 10.00), contextWindow: 128_000
            )
        case .gpt4oMini:
            LLMModelInfo(
                modelID: "gpt-4o-mini", displayName: "GPT-4o mini", storageKey: "gpt4oMini",
                generation: 4.0, pricing: LLMModelPricing(input: 0.15, output: 0.60), contextWindow: 128_000
            )
        case let .custom(id):
            LLMModelInfo.custom(id)
        }
    }

    /// OpenAI's documented replacements for the GPT-5 line (shutdown 2026-12-11),
    /// gpt-4.1-nano (shutdown 2026-10-23), and gpt-5.4-nano (shutdown
    /// 2027-04-01). GPT-6.1 Sol and the other current presets carry none.
    var successor: Self? {
        switch self {
        case .gpt5: .gpt56Sol
        case .gpt5Mini: .gpt56Terra
        case .gpt5Nano, .gpt41Nano: .gpt56Luna
        case .gpt54Nano: .gpt6Luna
        default: nil
        }
    }
}
