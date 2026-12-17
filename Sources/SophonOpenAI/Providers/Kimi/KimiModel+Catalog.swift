//
//  KimiModel+Catalog.swift
//  SophonOpenAI
//
//  Moonshot Kimi catalog. Verified against platform.kimi.ai/docs/models,
//  platform.kimi.com/docs/guide/account-and-payments and
//  kimi.ai/resources/model-api on 2026-12-17. The K3 series accepts images
//  and 1M tokens. Moonshot stopped offering K2 to new users in October and
//  plans to retire it in late December 2026 without naming the day.
//  These are the international USD prices for uncached input and output.
//  The China endpoint bills in CNY and requires a separate key. Both sites
//  require a top-up. The ¥15 first-payment voucher in China is eligible for
//  K3 and K3.1 Pro but excludes the high-speed variant.
//
//  Sampling is fixed on every preset: K3, K3.1 Pro and the K2.7 Code pair take only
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
    static let allStandardCases: [Self] = [.kimiK31Pro, .kimiK31ProHighSpeed, .kimiK3, .kimiK26, .kimiK27Code, .kimiK27CodeHighSpeed]
    /// The day this catalog was last checked against the provider's pages.
    static let verifiedOn = LLMModelInfo.day(2026, 12, 17)
    static let recommendedDefault: Self = .kimiK31Pro
    static let recommendedFallback: Self = .kimiK3

    static let freeAccess: LLMProviderFreeAccess = .none

    var info: LLMModelInfo {
        switch self {
        case .kimiK31Pro:
            LLMModelInfo(
                modelID: "kimi-k3.1-pro", displayName: "Kimi K3.1 Pro", storageKey: "kimiK31Pro", generation: 3.1,
                pricing: LLMModelPricing(input: 2.00, output: 10.00), supportsTemperature: false, contextWindow: 1_048_576
            )
        case .kimiK31ProHighSpeed:
            LLMModelInfo(
                modelID: "kimi-k3.1-pro-highspeed", displayName: "Kimi K3.1 Pro (high speed)", storageKey: "kimiK31ProHighSpeed", generation: 3.1,
                pricing: LLMModelPricing(input: 4.00, output: 20.00), supportsTemperature: false, contextWindow: 1_048_576
            )
        case .kimiK3:
            LLMModelInfo(
                modelID: "kimi-k3", displayName: "Kimi K3", storageKey: "kimiK3", generation: 3.0,
                pricing: LLMModelPricing(input: 3.00, output: 15.00), supportsTemperature: false, contextWindow: 1_048_576
            )
        case .kimiK26:
            LLMModelInfo(
                modelID: "kimi-k2.6", displayName: "Kimi K2.6", storageKey: "kimiK26", lifecycle: .deprecated(shutdown: nil), generation: 2.6,
                pricing: LLMModelPricing(input: 0.95, output: 4.00), supportsTemperature: false, contextWindow: 262_144
            )
        case .kimiK27Code:
            LLMModelInfo(
                modelID: "kimi-k2.7-code",
                displayName: "Kimi K2.7 Code",
                storageKey: "kimiK27Code",
                lifecycle: .deprecated(shutdown: nil),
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
                lifecycle: .deprecated(shutdown: nil),
                generation: 2.7,
                pricing: LLMModelPricing(input: 1.90, output: 8.00),
                supportsTemperature: false,
                contextWindow: 262_144
            )
        case let .custom(id):
            LLMModelInfo.custom(id)
        }
    }

    var successor: Self? {
        switch self {
        case .kimiK26, .kimiK27Code, .kimiK27CodeHighSpeed: .kimiK31Pro
        default: nil
        }
    }
}
