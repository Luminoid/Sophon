//
//  MistralModel+Catalog.swift
//  SophonOpenAI
//
//  Verified 2026-12-17 against docs.mistral.ai/models, /inference/pricing
//  and /admin/billing-usage/usage-limits. Free mode excludes API calls.
//  Large 4 is generally available. Use its published ID for the Large line.
//  Mistral recommends it for Medium 3.5, which retires on 2027-04-30.
//

import Foundation
import SophonCore

public extension MistralModel {
    static let allStandardCases: [Self] = [.mistralMedium, .mistralSmall, .mistralLarge, .ministral14B, .ministral8B, .ministral3B]
    /// The day this catalog was last checked against the provider's pages.
    static let verifiedOn = LLMModelInfo.day(2026, 12, 17)
    static let recommendedDefault: Self = .mistralSmall
    static let recommendedFallback: Self = .ministral8B

    static let freeAccess: LLMProviderFreeAccess = .none

    private static let contextWindow = 262_144

    var info: LLMModelInfo {
        switch self {
        case .mistralMedium:
            LLMModelInfo(
                modelID: "mistral-medium-latest", displayName: "Mistral Medium 3.5", storageKey: "mistralMedium",
                lifecycle: .deprecated(shutdown: LLMModelInfo.day(2027, 4, 30)), generation: 3.5,
                pricing: LLMModelPricing(input: 1.50, output: 7.50), contextWindow: Self.contextWindow
            )
        case .mistralSmall:
            LLMModelInfo(
                modelID: "mistral-small-latest", displayName: "Mistral Small 4", storageKey: "mistralSmall", generation: 4.0,
                pricing: LLMModelPricing(input: 0.15, output: 0.60), contextWindow: Self.contextWindow
            )
        case .mistralLarge:
            LLMModelInfo(
                modelID: "mistral-large-4-0", displayName: "Mistral Large 4", storageKey: "mistralLarge", generation: 4.0,
                pricing: LLMModelPricing(input: 0.70, output: 2.10), contextWindow: 1_000_000
            )
        case .ministral14B:
            LLMModelInfo(
                modelID: "ministral-14b-latest", displayName: "Ministral 3 14B", storageKey: "ministral14B", generation: 3.0,
                pricing: LLMModelPricing(input: 0.20, output: 0.20), contextWindow: Self.contextWindow
            )
        case .ministral8B:
            LLMModelInfo(
                modelID: "ministral-8b-latest", displayName: "Ministral 3 8B", storageKey: "ministral8B", generation: 3.0,
                pricing: LLMModelPricing(input: 0.15, output: 0.15), contextWindow: Self.contextWindow
            )
        case .ministral3B:
            LLMModelInfo(
                modelID: "ministral-3b-latest", displayName: "Ministral 3 3B", storageKey: "ministral3B", generation: 3.0,
                pricing: LLMModelPricing(input: 0.10, output: 0.10), contextWindow: Self.contextWindow
            )
        case let .custom(id):
            LLMModelInfo.custom(id)
        }
    }

    var successor: Self? { self == .mistralMedium ? .mistralLarge : nil }
}
