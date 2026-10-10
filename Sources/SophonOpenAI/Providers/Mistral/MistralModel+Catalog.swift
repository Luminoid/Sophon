//
//  MistralModel+Catalog.swift
//  SophonOpenAI
//
//  Mistral catalog. Verified against docs.mistral.ai (models, and API prices
//  at docs.mistral.ai/inference/pricing; mistral.ai/pricing now shows the
//  consumer plans) on 2026-10-10: Medium 3.5, Small 4, Large 3, and the
//  Ministral 3 line are current, every one of them multimodal with a 256K
//  window. Mistral Studio's Free mode (the default for a new account) gives
//  included monthly usage of every model within the limits shown on the
//  console's Limits page, and may use the data for training unless the
//  account opts out. The `-latest` aliases follow each line's newest release,
//  except that `mistral-large-latest` stays on Large 3 while Large 4 is in
//  Public Preview (since 2026-10-06); when Large 4 reaches GA the alias moves
//  to it with a new price and context window, and the 262_144 check in
//  `OpenAICatalogTests` needs an edit. Prices are USD per 1M tokens (Large 3
//  lists below Medium 3.5). Each line numbers its own releases, so
//  `generation` compares within a line only and `current(minimumGeneration:)`
//  is of little use here.
//

import Foundation
import SophonCore

public extension MistralModel {
    static let allStandardCases: [Self] = [.mistralMedium, .mistralSmall, .mistralLarge, .ministral14B, .ministral8B, .ministral3B]
    /// The day this catalog was last checked against the provider's pages.
    static let verifiedOn = LLMModelInfo.day(2026, 10, 10)
    static let recommendedDefault: Self = .mistralSmall
    static let recommendedFallback: Self = .ministral8B

    static let freeAccess: LLMProviderFreeAccess = .permanentTier(
        note: "Free mode (the default for new accounts): included monthly usage of every model within the limits shown on the console's Limits page; "
            + "inputs and outputs may be used for training unless you opt out."
    )

    private static let contextWindow = 262_144

    var info: LLMModelInfo {
        switch self {
        case .mistralMedium:
            LLMModelInfo(
                modelID: "mistral-medium-latest", displayName: "Mistral Medium 3.5", storageKey: "mistralMedium", tier: .free, generation: 3.5,
                pricing: LLMModelPricing(input: 1.50, output: 7.50), contextWindow: Self.contextWindow
            )
        case .mistralSmall:
            LLMModelInfo(
                modelID: "mistral-small-latest", displayName: "Mistral Small 4", storageKey: "mistralSmall", tier: .free, generation: 4.0,
                pricing: LLMModelPricing(input: 0.15, output: 0.60), contextWindow: Self.contextWindow
            )
        case .mistralLarge:
            LLMModelInfo(
                modelID: "mistral-large-latest", displayName: "Mistral Large 3", storageKey: "mistralLarge", tier: .free, generation: 3.0,
                pricing: LLMModelPricing(input: 0.50, output: 1.50), contextWindow: Self.contextWindow
            )
        case .ministral14B:
            LLMModelInfo(
                modelID: "ministral-14b-latest", displayName: "Ministral 3 14B", storageKey: "ministral14B", tier: .free, generation: 3.0,
                pricing: LLMModelPricing(input: 0.20, output: 0.20), contextWindow: Self.contextWindow
            )
        case .ministral8B:
            LLMModelInfo(
                modelID: "ministral-8b-latest", displayName: "Ministral 3 8B", storageKey: "ministral8B", tier: .free, generation: 3.0,
                pricing: LLMModelPricing(input: 0.15, output: 0.15), contextWindow: Self.contextWindow
            )
        case .ministral3B:
            LLMModelInfo(
                modelID: "ministral-3b-latest", displayName: "Ministral 3 3B", storageKey: "ministral3B", tier: .free, generation: 3.0,
                pricing: LLMModelPricing(input: 0.10, output: 0.10), contextWindow: Self.contextWindow
            )
        case let .custom(id):
            LLMModelInfo.custom(id)
        }
    }
}
