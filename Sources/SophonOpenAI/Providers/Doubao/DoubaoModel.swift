//
//  DoubaoModel.swift
//  SophonOpenAI
//
//  ByteDance Doubao (Volcengine Ark) catalog and endpoint. Verified against
//  docs.volcengine.com (model list, pricing, structured output) on
//  2026-09-23: the Seed 2.1 line is current and Ark names each release with a
//  dated, hyphenated ID (`doubao-seed-2-1-pro-260915`); the undated dotted
//  form is documented nowhere, so the presets carry the dated IDs. New
//  accounts get 500K free tokens per model. China-only endpoint, billed in
//  CNY. `response_format: json_schema` is supported but marked beta by Ark.
//

import Foundation
import SophonCore

public enum DoubaoModel: OpenAICompatibleModel {
    case seed21Pro
    case seed21Turbo
    case seed21Lite
    case custom(String)

    public static let allStandardCases: [Self] = [.seed21Pro, .seed21Turbo, .seed21Lite]
    /// The Flash-class member of the line: a 1M window at a fraction of Turbo's price.
    public static let recommendedDefault: Self = .seed21Lite
    public static let recommendedFallback: Self = .seed21Turbo

    public static let freeAccess: LLMProviderFreeAccess = .newUserQuota(
        note: "500K free tokens per model for new Volcengine Ark accounts (promotional daily allowances run on top from time to time)."
    )

    public static let defaultEndpoint = OpenAIEndpoint(
        displayName: "Doubao",
        keyPrefix: "doubao",
        baseURL: OpenAIEndpoint.url("https://ark.cn-beijing.volces.com/api/v3"),
        wireFormat: .chatCompletions,
        structuredOutputMode: .jsonSchema,
        freeAccess: freeAccess,
        keyHintURL: URL(string: "https://console.volcengine.com/ark/region:ark+cn-beijing/apiKey")
    )

    public var customModelID: String? {
        if case let .custom(id) = self { return id }
        return nil
    }

    public var info: LLMModelInfo {
        switch self {
        case .seed21Pro:
            LLMModelInfo(
                modelID: "doubao-seed-2-1-pro-260915",
                displayName: "Doubao Seed 2.1 Pro",
                storageKey: "seed21Pro",
                generation: 2.1,
                pricing: LLMModelPricing(input: 6, output: 30, currency: .cny),
                contextWindow: 1_048_576
            )
        case .seed21Turbo:
            LLMModelInfo(
                modelID: "doubao-seed-2-1-turbo-260628",
                displayName: "Doubao Seed 2.1 Turbo",
                storageKey: "seed21Turbo",
                generation: 2.1,
                pricing: LLMModelPricing(input: 3, output: 15, currency: .cny),
                contextWindow: 262_144
            )
        case .seed21Lite:
            LLMModelInfo(
                modelID: "doubao-seed-2-1-lite-260915",
                displayName: "Doubao Seed 2.1 Lite",
                storageKey: "seed21Lite",
                generation: 2.1,
                pricing: LLMModelPricing(input: 0.8, output: 2.7, currency: .cny),
                contextWindow: 1_048_576
            )
        case let .custom(id):
            LLMModelInfo.custom(id)
        }
    }

    public var successor: Self? { nil }
}

public typealias DoubaoClientConfiguration = OpenAICompatibleConfiguration<DoubaoModel>
public typealias DoubaoAPIClient = OpenAICompatibleClient<DoubaoModel>
