//
//  DeepSeekModel+Catalog.swift
//  SophonOpenAI
//
//  DeepSeek catalog. Verified against api-docs.deepseek.com on 2026-10-10:
//  `deepseek-flash` (V4.1 Flash, the only vision model) and `deepseek-v4-pro`
//  (kept in service past 2026-09-14) are current; the `deepseek-chat` /
//  `deepseek-reasoner` aliases retired 2026-07-24 and `deepseek-v4-flash` on
//  2026-09-10 (its ID still answers, served by V4.1 Flash). Prices are the
//  peak-hour list in USD. Peak hours are 01:00-04:00 and 06:00-10:00 UTC,
//  Monday through Friday, excluding Chinese public holidays; every other hour
//  (weekends and those holidays in full) bills at half. The fallback, V4 Pro,
//  has no retirement date posted (checked again on 2026-10-10), and it is the
//  only other current model, so it stays the fallback although it takes no
//  images. JSON mode only (`json_object`), no schema enforcement. The pricing
//  page mentions a granted balance spent before topped-up funds but documents
//  no signup credit, so `freeAccess` does not promise one.
//

import Foundation
import SophonCore

public extension DeepSeekModel {
    static let allStandardCases: [Self] = [.deepseekFlash, .deepseekV4Pro, .deepseekChat, .deepseekReasoner, .deepseekV4Flash]
    /// The day this catalog was last checked against the provider's pages.
    static let verifiedOn = LLMModelInfo.day(2026, 10, 10)
    static let recommendedDefault: Self = .deepseekFlash
    static let recommendedFallback: Self = .deepseekV4Pro

    static let freeAccess: LLMProviderFreeAccess = .trialCredit(
        note: "Billed per token; a granted balance, when an account has one, is spent before topped-up funds (DeepSeek documents no fixed signup credit). "
            + "Off-peak hours bill at half price: peak is 01:00-04:00 and 06:00-10:00 UTC, Monday through Friday, excluding Chinese public holidays."
    )

    private static let contextWindow = 1_000_000

    var info: LLMModelInfo {
        switch self {
        case .deepseekFlash:
            LLMModelInfo(
                modelID: "deepseek-flash", displayName: "DeepSeek V4.1 Flash", storageKey: "deepseekFlash",
                generation: 4.1, pricing: LLMModelPricing(input: 0.30, output: 1.20), contextWindow: Self.contextWindow
            )
        case .deepseekV4Pro:
            LLMModelInfo(
                modelID: "deepseek-v4-pro", displayName: "DeepSeek V4 Pro", storageKey: "deepseekV4Pro",
                generation: 4.0, pricing: LLMModelPricing(input: 1.32, output: 3.96), supportsImageInput: false, contextWindow: Self.contextWindow
            )
        case .deepseekChat:
            LLMModelInfo(
                modelID: "deepseek-chat", displayName: "DeepSeek Chat", storageKey: "deepseekChat",
                lifecycle: .retired(LLMModelInfo.day(2026, 7, 24)), supportsImageInput: false
            )
        case .deepseekReasoner:
            LLMModelInfo(
                modelID: "deepseek-reasoner", displayName: "DeepSeek Reasoner", storageKey: "deepseekReasoner",
                lifecycle: .retired(LLMModelInfo.day(2026, 7, 24)), supportsImageInput: false
            )
        case .deepseekV4Flash:
            LLMModelInfo(
                modelID: "deepseek-v4-flash", displayName: "DeepSeek V4 Flash", storageKey: "deepseekV4Flash",
                lifecycle: .retired(LLMModelInfo.day(2026, 9, 10)), generation: 4.0
            )
        case let .custom(id):
            LLMModelInfo.custom(id)
        }
    }

    var successor: Self? {
        switch self {
        case .deepseekChat, .deepseekV4Flash: .deepseekFlash
        case .deepseekReasoner: .deepseekV4Pro
        default: nil
        }
    }
}
