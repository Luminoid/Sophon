//
//  MistralModel.swift
//  SophonOpenAI
//
//  Mistral catalog and endpoint. Verified against docs.mistral.ai and
//  mistral.ai/pricing on 2026-09-23: Medium 3.5, Small 4, Large 3, and the
//  Ministral 3 line are current, every one of them multimodal with a 256K
//  window. Mistral Studio's Free mode (the default for a new account) calls
//  every model free of charge within limits shown only in the console, and may
//  use the data for training unless the account opts out. The `-latest`
//  aliases track each line's newest release. Prices are USD per 1M tokens.
//

import Foundation
import SophonCore

public enum MistralModel: OpenAICompatibleModel {
    case mistralMedium
    case mistralSmall
    case mistralLarge
    case ministral14B
    case ministral8B
    case ministral3B
    case custom(String)

    public static let allStandardCases: [Self] = [.mistralMedium, .mistralSmall, .mistralLarge, .ministral14B, .ministral8B, .ministral3B]
    public static let recommendedDefault: Self = .mistralSmall
    public static let recommendedFallback: Self = .ministral8B

    public static let freeAccess: LLMProviderFreeAccess = .permanentTier(
        note: "Free mode (the default for new accounts): every model free of charge within the rate limits shown in the console; inputs and outputs may be used for training unless you opt out."
    )

    public static let defaultEndpoint = OpenAIEndpoint(
        displayName: "Mistral",
        keyPrefix: "mistral",
        baseURL: OpenAIEndpoint.url("https://api.mistral.ai/v1"),
        wireFormat: .chatCompletions,
        structuredOutputMode: .jsonSchema,
        freeAccess: freeAccess,
        keyHintURL: URL(string: "https://console.mistral.ai/api-keys")
    )

    private static let contextWindow = 262_144

    public var customModelID: String? {
        if case let .custom(id) = self { return id }
        return nil
    }

    public var info: LLMModelInfo {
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

    public var successor: Self? { nil }
}

public typealias MistralClientConfiguration = OpenAICompatibleConfiguration<MistralModel>
public typealias MistralAPIClient = OpenAICompatibleClient<MistralModel>
