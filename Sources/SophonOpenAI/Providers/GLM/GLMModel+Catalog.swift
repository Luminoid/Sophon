//
//  GLMModel+Catalog.swift
//  SophonOpenAI
//
//  Zhipu / Z.ai GLM catalog. Verified against docs.z.ai and docs.bigmodel.cn
//  on 2026-12-17: glm-4.7-flash and the vision glm-4.6v-flash are free of
//  charge on both sites at a low, undocumented concurrency; glm-4.5-flash is
//  still listed free on Z.ai but was retired on the China site on 2026-01-30
//  (requests route to glm-4.7-flash), so it is deprecated here. The GLM-5
//  line is paid. The China site (open.bigmodel.cn) and the international site
//  (api.z.ai) are separate accounts and keys. Prices are the international
//  list in USD, for both endpoints: the catalog records one price list per
//  provider, and the China site bills its own rates in CNY. JSON mode only
//  (`json_object`). GLM-5.4 adds native image input at the same international
//  list price as the text-only GLM-5.3.
//
//  Both sites document `response_format` support starting with GLM-5.3.
//  Earlier models, including the two free recommendations, receive the
//  schema or JSON instruction in the prompt alone.
//

import Foundation
import SophonCore

public extension GLMModel {
    static let allStandardCases: [Self] = [
        .glm54, .glm53, .glm53Flash, .glm53FlashX, .glm52, .glm47, .glm47FlashX, .glm47Flash, .glm45Flash, .glm46V, .glm46VFlashX, .glm46VFlash,
    ]
    /// The day this catalog was last checked against the provider's pages.
    static let verifiedOn = LLMModelInfo.day(2026, 12, 17)
    static let recommendedDefault: Self = .glm47Flash
    /// Free on both sites, unlike glm-4.5-flash, and the only free vision preset.
    static let recommendedFallback: Self = .glm46VFlash

    static let freeAccess: LLMProviderFreeAccess = .permanentTier(
        note: "glm-4.7-flash and glm-4.6v-flash are free of charge at a low, undocumented concurrency; no card required."
    )

    var info: LLMModelInfo {
        switch self {
        case .glm54:
            LLMModelInfo(
                modelID: "glm-5.4", displayName: "GLM-5.4", storageKey: "glm54", generation: 5.4,
                pricing: LLMModelPricing(input: 1.40, output: 4.40), contextWindow: 1_000_000
            )
        case .glm53:
            LLMModelInfo(
                modelID: "glm-5.3", displayName: "GLM-5.3", storageKey: "glm53", generation: 5.3,
                pricing: LLMModelPricing(input: 1.40, output: 4.40), supportsImageInput: false, contextWindow: 1_000_000
            )
        case .glm53Flash:
            LLMModelInfo(
                modelID: "glm-5.3-flash", displayName: "GLM-5.3 Flash", storageKey: "glm53Flash", generation: 5.3,
                pricing: LLMModelPricing(input: 0.15, output: 0.50), contextWindow: 1_000_000
            )
        case .glm53FlashX:
            LLMModelInfo(
                modelID: "glm-5.3-flashx", displayName: "GLM-5.3 FlashX", storageKey: "glm53FlashX", generation: 5.3,
                pricing: LLMModelPricing(input: 0.37, output: 1.25), contextWindow: 1_000_000
            )
        case .glm52:
            LLMModelInfo(
                modelID: "glm-5.2",
                displayName: "GLM-5.2",
                storageKey: "glm52",
                generation: 5.2,
                pricing: LLMModelPricing(input: 1.40, output: 4.40),
                supportsImageInput: false,
                contextWindow: 1_000_000
            )
        case .glm47:
            LLMModelInfo(
                modelID: "glm-4.7",
                displayName: "GLM-4.7",
                storageKey: "glm47",
                generation: 4.7,
                pricing: LLMModelPricing(input: 0.60, output: 2.20),
                supportsImageInput: false,
                contextWindow: 200_000
            )
        case .glm47FlashX:
            LLMModelInfo(
                modelID: "glm-4.7-flashx",
                displayName: "GLM-4.7 FlashX",
                storageKey: "glm47FlashX",
                generation: 4.7,
                pricing: LLMModelPricing(input: 0.07, output: 0.40),
                supportsImageInput: false, contextWindow: 200_000
            )
        case .glm47Flash:
            LLMModelInfo(modelID: "glm-4.7-flash", displayName: "GLM-4.7 Flash", storageKey: "glm47Flash", tier: .free, generation: 4.7, supportsImageInput: false, contextWindow: 200_000)
        case .glm45Flash:
            // Retired on the China site 2026-01-30 (routed to glm-4.7-flash); still listed on Z.ai.
            LLMModelInfo(
                modelID: "glm-4.5-flash", displayName: "GLM-4.5 Flash", storageKey: "glm45Flash",
                lifecycle: .deprecated(shutdown: nil), tier: .free, generation: 4.5, supportsImageInput: false
            )
        case .glm46V:
            LLMModelInfo(modelID: "glm-4.6v", displayName: "GLM-4.6V", storageKey: "glm46V", generation: 4.6, pricing: LLMModelPricing(input: 0.30, output: 0.90), contextWindow: 128_000)
        case .glm46VFlashX:
            LLMModelInfo(
                modelID: "glm-4.6v-flashx",
                displayName: "GLM-4.6V FlashX",
                storageKey: "glm46VFlashX",
                generation: 4.6,
                pricing: LLMModelPricing(input: 0.04, output: 0.40),
                contextWindow: 128_000
            )
        case .glm46VFlash:
            LLMModelInfo(modelID: "glm-4.6v-flash", displayName: "GLM-4.6V Flash", storageKey: "glm46VFlash", tier: .free, generation: 4.6, contextWindow: 128_000)
        case let .custom(id):
            LLMModelInfo.custom(id)
        }
    }

    /// Where the China site already routes glm-4.5-flash.
    var successor: Self? {
        switch self {
        case .glm45Flash: .glm47Flash
        default: nil
        }
    }
}
