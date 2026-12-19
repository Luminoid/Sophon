//
//  QwenModel+Catalog.swift
//  SophonOpenAI
//
//  Alibaba Model Studio (Qwen) catalog. Verified against the international
//  site (alibabacloud.com/help/en/model-studio: model pricing, text generation
//  models, regions and endpoints, notices) and help.aliyun.com/zh/model-studio
//  on 2026-12-19. The China site (dashscope.aliyuncs.com, Beijing region) and
//  the international site (dashscope-intl.aliyuncs.com, Singapore region) are
//  separate accounts and keys. Both grant a 90-day quota for eligible models
//  in those regions only. Prices are the international site's
//  base tier in USD, the default endpoint's currency; the China site bills
//  its own CNY rates. Larger prompts bill in higher tiers (qwen3.7-flash's
//  base tier ends at 32K tokens, the others' at 256K or 1M).
//
//  The `qwen-plus` and `qwen-flash` aliases pin 2025 snapshots (text-only)
//  rather than tracking the 3.x releases, so they carry no generation and a
//  roster built with `current(minimumGeneration:)` leaves them out.
//  Alibaba's model-depreciation page announces shutdowns for both aliases
//  and the 3.5 presets. Legacy models with no shutdown notice stay current.
//  The endpoint stays on JSON mode (`json_object`) with the schema in the
//  prompt because support for strict schemas varies by model.
//
//  The DashScope hosts both endpoints use get no new features after
//  2026-09-30; Alibaba recommends per-workspace hosts
//  (`{WorkspaceId}.{region}.maas.aliyuncs.com`) for production, and the
//  existing hosts keep working.
//

import Foundation
import SophonCore

public extension QwenModel {
    static let allStandardCases: [Self] = [
        .qwen4Max, .qwen4_35BA3B, .qwen38Max, .qwen37Max, .qwen37Plus, .qwen35Plus, .qwenPlus,
        .qwen38Flash, .qwen37Flash, .qwen35Flash, .qwenFlash, .qwenTurbo,
    ]

    /// The day this catalog was last checked against the provider's pages.
    static let verifiedOn = LLMModelInfo.day(2026, 12, 19)
    /// The lowest-priced non-legacy vision model with a new-user quota on
    /// both endpoints. Singapore no longer offers a quota for 3.7 Flash.
    static let recommendedDefault: Self = .qwen4_35BA3B
    static let recommendedFallback: Self = .qwen38Flash

    static let freeAccess: LLMProviderFreeAccess = .newUserQuota(
        note: "1M free tokens per eligible model for 90 days (Beijing on the China site, Singapore on the international site)."
    )

    var info: LLMModelInfo {
        switch self {
        case .qwen4Max:
            LLMModelInfo(
                modelID: "qwen4-max", displayName: "Qwen 4 Max", storageKey: "qwen4Max", generation: 4.0,
                pricing: LLMModelPricing(input: 1.5, output: 4.5), contextWindow: 1_000_000
            )
        case .qwen4_35BA3B:
            LLMModelInfo(
                modelID: "qwen4-35b-a3b", displayName: "Qwen 4 35B A3B", storageKey: "qwen4_35BA3B", generation: 4.0,
                pricing: LLMModelPricing(input: 0.06, output: 0.36), contextWindow: 1_000_000
            )
        case .qwen38Max:
            LLMModelInfo(
                modelID: "qwen3.8-max",
                displayName: "Qwen 3.8 Max",
                storageKey: "qwen38Max",
                generation: 3.8,
                pricing: LLMModelPricing(input: 2, output: 6),
                contextWindow: 1_000_000
            )
        case .qwen37Max:
            LLMModelInfo(
                modelID: "qwen3.7-max", displayName: "Qwen 3.7 Max", storageKey: "qwen37Max", generation: 3.7,
                pricing: LLMModelPricing(input: 2.5, output: 7.5), supportsImageInput: false, contextWindow: 1_000_000
            )
        case .qwen37Plus:
            LLMModelInfo(
                modelID: "qwen3.7-plus",
                displayName: "Qwen 3.7 Plus",
                storageKey: "qwen37Plus",
                generation: 3.7,
                pricing: LLMModelPricing(input: 0.4, output: 1.6),
                contextWindow: 1_000_000
            )
        case .qwen35Plus:
            LLMModelInfo(
                modelID: "qwen3.5-plus",
                displayName: "Qwen 3.5 Plus",
                storageKey: "qwen35Plus",
                lifecycle: .deprecated(shutdown: LLMModelInfo.day(2027, 1, 19)),
                generation: 3.5,
                pricing: LLMModelPricing(input: 0.4, output: 2.4),
                contextWindow: 1_000_000
            )
        case .qwenPlus:
            LLMModelInfo(
                modelID: "qwen-plus", displayName: "Qwen Plus", storageKey: "qwenPlus",
                lifecycle: .deprecated(shutdown: LLMModelInfo.day(2027, 3, 1)),
                pricing: LLMModelPricing(input: 0.4, output: 1.2), supportsImageInput: false, contextWindow: 1_000_000
            )
        case .qwen38Flash:
            LLMModelInfo(
                modelID: "qwen3.8-flash", displayName: "Qwen 3.8 Flash", storageKey: "qwen38Flash", generation: 3.8,
                pricing: LLMModelPricing(input: 0.15, output: 0.47), contextWindow: 1_000_000
            )
        case .qwen37Flash:
            LLMModelInfo(
                modelID: "qwen3.7-flash",
                displayName: "Qwen 3.7 Flash",
                storageKey: "qwen37Flash",
                generation: 3.7,
                pricing: LLMModelPricing(input: 0.03, output: 0.13),
                contextWindow: 1_000_000
            )
        case .qwen35Flash:
            LLMModelInfo(
                modelID: "qwen3.5-flash",
                displayName: "Qwen 3.5 Flash",
                storageKey: "qwen35Flash",
                lifecycle: .deprecated(shutdown: LLMModelInfo.day(2027, 3, 1)),
                generation: 3.5,
                pricing: LLMModelPricing(input: 0.1, output: 0.4),
                contextWindow: 1_000_000
            )
        case .qwenFlash:
            LLMModelInfo(
                modelID: "qwen-flash", displayName: "Qwen Flash", storageKey: "qwenFlash",
                lifecycle: .deprecated(shutdown: LLMModelInfo.day(2027, 3, 1)),
                pricing: LLMModelPricing(input: 0.05, output: 0.4), supportsImageInput: false, contextWindow: 1_000_000
            )
        case .qwenTurbo:
            LLMModelInfo(
                modelID: "qwen-turbo", displayName: "Qwen Turbo", storageKey: "qwenTurbo", lifecycle: .retired(LLMModelInfo.day(2026, 10, 10)),
                pricing: LLMModelPricing(input: 0.05, output: 0.2), supportsImageInput: false
            )
        case let .custom(id):
            LLMModelInfo.custom(id)
        }
    }

    /// QwenCloud recommends 3.8 Flash for 3.5 Plus in the January notice
    /// and 3.7 Plus for the unversioned Plus alias in the March notice.
    /// `qwen-turbo` was retired on 2026-10-10. Alibaba points to the Qwen3.6
    /// and 3.7 series; 3.7 Flash is the cheapest current model there.
    var successor: Self? {
        switch self {
        case .qwenPlus: .qwen37Plus
        case .qwen35Plus, .qwen35Flash, .qwenFlash: .qwen38Flash
        case .qwenTurbo: .qwen37Flash
        default: nil
        }
    }
}
