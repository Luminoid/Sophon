//
//  KimiModel+Catalog.swift
//  SophonOpenAI
//
//  Moonshot Kimi catalog. Verified against platform.kimi.ai and
//  platform.kimi.com on 2026-10-10: Kimi K3 (1M context) and K2.6 are the
//  general models, the K2.7 Code pair is tuned for coding; all four take
//  images. The China site (api.moonshot.cn, billed in CNY) and the
//  international site (api.moonshot.ai, USD) are separate accounts and keys.
//  Prices are the international list in USD, for both endpoints: the catalog
//  records one price list per provider. Free credit differs by site, so the
//  two endpoints carry their own `freeAccess`: the China platform gives a ¥15
//  voucher after real-name verification (mainland phone sign-ups only, valid
//  three months, not usable on K3); the international platform gives no
//  signup credit (a $1 minimum top-up to start, then a one-time $5 voucher
//  once cumulative top-ups reach $5). Keys come from platform.kimi.com (China;
//  the older platform.moonshot.cn address redirects there) and
//  platform.kimi.ai (international), checked on 2026-09-28.
//
//  Sampling is fixed on every preset: K3 and the K2.7 Code pair take only
//  temperature 1.0, K2.6 only 1.0 with thinking and 0.6 without, and any other
//  value returns an error; Moonshot's advice is not to pass temperature at
//  all, so every preset records `supportsTemperature: false`. Moonshot also
//  accepts strict `json_schema` (K2.6 is documented as occasionally unstable
//  on it), but the endpoint stays on JSON mode (`json_object`) until a live
//  run on both regions confirms the strict path.
//

import Foundation
import SophonCore

public extension KimiModel {
    static let allStandardCases: [Self] = [.kimiK3, .kimiK26, .kimiK27Code, .kimiK27CodeHighSpeed]
    /// The day this catalog was last checked against the provider's pages.
    static let verifiedOn = LLMModelInfo.day(2026, 10, 10)
    static let recommendedDefault: Self = .kimiK26
    static let recommendedFallback: Self = .kimiK3

    static let freeAccess: LLMProviderFreeAccess = .trialCredit(
        note: "¥15 voucher on the China platform after real-name verification (mainland phone sign-ups, valid three months, not usable on kimi-k3); "
            + "the international platform has no signup credit (a $1 minimum top-up, then a one-time $5 voucher once top-ups reach $5)."
    )

    var info: LLMModelInfo {
        switch self {
        case .kimiK3:
            LLMModelInfo(
                modelID: "kimi-k3", displayName: "Kimi K3", storageKey: "kimiK3", generation: 3.0,
                pricing: LLMModelPricing(input: 3.00, output: 15.00), supportsTemperature: false, contextWindow: 1_048_576
            )
        case .kimiK26:
            LLMModelInfo(
                modelID: "kimi-k2.6", displayName: "Kimi K2.6", storageKey: "kimiK26", generation: 2.6,
                pricing: LLMModelPricing(input: 0.95, output: 4.00), supportsTemperature: false, contextWindow: 262_144
            )
        case .kimiK27Code:
            LLMModelInfo(
                modelID: "kimi-k2.7-code",
                displayName: "Kimi K2.7 Code",
                storageKey: "kimiK27Code",
                generation: 2.7,
                pricing: LLMModelPricing(input: 0.95, output: 4.00),
                supportsTemperature: false,
                contextWindow: 262_144
            )
        case .kimiK27CodeHighSpeed:
            LLMModelInfo(
                modelID: "kimi-k2.7-code-highspeed",
                displayName: "Kimi K2.7 Code (high speed)",
                storageKey: "kimiK27CodeHighSpeed",
                generation: 2.7,
                pricing: LLMModelPricing(input: 1.90, output: 8.00),
                supportsTemperature: false,
                contextWindow: 262_144
            )
        case let .custom(id):
            LLMModelInfo.custom(id)
        }
    }
}
