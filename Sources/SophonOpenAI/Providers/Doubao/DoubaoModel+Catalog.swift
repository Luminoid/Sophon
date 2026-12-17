//
//  DoubaoModel+Catalog.swift
//  SophonOpenAI
//
//  ByteDance Doubao (Volcengine Ark) catalog. Verified against
//  docs.volcengine.com/docs/ark (model-list, model-pricing and
//  model-deprecation-notice) on 2026-12-17. The /api/v3 model IDs are dated
//  and hyphenated except the rolling `doubao-seed-evolving` model. The Chat
//  API fixes temperature at 1.0 on Seed 2.2 Turbo. Prices
//  are CNY per million tokens for non-audio input and standard output.
//

import Foundation
import SophonCore

public extension DoubaoModel {
    static let allStandardCases: [Self] = [.seed22Turbo, .seedEvolving, .seed21Pro, .seed21Turbo, .seed21Lite]
    /// The day this catalog was last checked against the provider's pages.
    static let verifiedOn = LLMModelInfo.day(2026, 12, 17)
    /// The Flash-class member of the line: a 1M window at a fraction of Turbo's price.
    static let recommendedDefault: Self = .seed21Lite
    static let recommendedFallback: Self = .seed22Turbo

    static let freeAccess: LLMProviderFreeAccess = .newUserQuota(
        note: "500K free tokens per eligible text model for new Volcengine Ark accounts."
    )

    var info: LLMModelInfo {
        switch self {
        case .seed22Turbo:
            LLMModelInfo(
                modelID: "doubao-seed-2-2-turbo-261215", displayName: "Doubao Seed 2.2 Turbo", storageKey: "seed22Turbo", generation: 2.2,
                pricing: LLMModelPricing(input: 3, output: 15, currency: .cny), supportsTemperature: false, contextWindow: 1_048_576
            )
        case .seedEvolving:
            LLMModelInfo(
                modelID: "doubao-seed-evolving", displayName: "Doubao Seed Evolving", storageKey: "seedEvolving",
                pricing: LLMModelPricing(input: 3, output: 15, currency: .cny), contextWindow: 1_048_576
            )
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
}
