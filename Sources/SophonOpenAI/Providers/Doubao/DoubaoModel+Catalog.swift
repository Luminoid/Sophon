//
//  DoubaoModel+Catalog.swift
//  SophonOpenAI
//
//  ByteDance Doubao (Volcengine Ark) catalog. Verified against
//  docs.volcengine.com (model list, pricing, structured output, the
//  collaboration reward plan) on 2026-10-10: the Seed 2.1 line is current and
//  Ark names each release with a dated, hyphenated ID
//  (`doubao-seed-2-1-pro-260915`). The undated dotted form is not documented
//  as a Model ID on /api/v3 (the dotted names are pricing-table names and
//  Coding/Agent Plan IDs on other base URLs), so the presets carry the dated
//  IDs; the rolling `doubao-seed-evolving` ID is the documented exception and
//  is not a preset. New accounts get 500K free tokens per model. Ark's
//  collaboration reward plan (协作奖励计划: daily free token packs in exchange
//  for the inference data of authorized endpoints) stopped issuing packs for
//  Doubao-Seed-2.1-pro and Doubao-Seed-2.1-turbo on 2026-10-08. China-only
//  endpoint, billed in CNY. `response_format: json_schema` is supported but
//  marked beta by Ark.
//

import Foundation
import SophonCore

public extension DoubaoModel {
    static let allStandardCases: [Self] = [.seed21Pro, .seed21Turbo, .seed21Lite]
    /// The day this catalog was last checked against the provider's pages.
    static let verifiedOn = LLMModelInfo.day(2026, 10, 10)
    /// The Flash-class member of the line: a 1M window at a fraction of Turbo's price.
    static let recommendedDefault: Self = .seed21Lite
    static let recommendedFallback: Self = .seed21Turbo

    static let freeAccess: LLMProviderFreeAccess = .newUserQuota(
        note: "500K free tokens per model for new Volcengine Ark accounts. Ark's collaboration reward plan (daily free token packs for sharing inference data) "
            + "stopped issuing packs for Doubao-Seed-2.1-pro and -turbo on 2026-10-08."
    )

    var info: LLMModelInfo {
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
}
