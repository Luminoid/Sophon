//
//  OpenRouterModel+Catalog.swift
//  SophonOpenAI
//
//  OpenRouter catalog. Verified against openrouter.ai and its public
//  `GET /api/v1/models` listing on 2026-12-17: models whose ID ends in
//  `:free` cost nothing (20 RPM, 50 RPD, 1,000 RPD after a $10 lifetime credit
//  purchase), and `openrouter/free` routes each request to one of them. The
//  free roster rotates monthly (Ling 3.0 Flash VL left it before the
//  2026-09-23 check, Nex N2.5 Pro by the listing of 2026-09-28, and Qwen 3.8
//  27B by the listing of 2026-10-10; only their paid IDs remain), so the
//  presets are a snapshot; `listFreeModels()` (in
//  `OpenRouterAPIClient+FreeModels.swift`) is the durable way to offer what
//  is free today. `openrouter/free` claims image input: the listing gives it
//  text and image input, and OpenRouter documents that it picks among the free
//  models that support what the request needs, image understanding included.
//

import Foundation
import SophonCore

public extension OpenRouterModel {
    static let allStandardCases: [Self] = [.auto, .freeRouter, .nemotron35LightningFree, .nemotron35SuperVLFree, .glm53Free, .nexN25ProFree, .qwen38Free]
    /// The day this catalog was last checked against the provider's pages.
    static let verifiedOn = LLMModelInfo.day(2026, 12, 17)
    /// Super VL lists both image input and response_format. Lightning lists neither.
    static let recommendedDefault: Self = .nemotron35SuperVLFree
    static let recommendedFallback: Self = .auto

    static let freeAccess: LLMProviderFreeAccess = .permanentTier(
        note: "Models ending in :free cost nothing: 20 requests per minute and 50 per day, 1,000 per day after a one-time $10 credit purchase. "
            + "The free roster rotates; call listFreeModels() for today's."
    )

    var info: LLMModelInfo {
        switch self {
        case .auto:
            LLMModelInfo(modelID: "openrouter/auto", displayName: "Auto Router", storageKey: "auto", supportsTemperature: false, contextWindow: 2_000_000)
        case .freeRouter:
            LLMModelInfo(
                modelID: "openrouter/free", displayName: "Free Router", storageKey: "freeRouter", tier: .free,
                supportsTemperature: false, contextWindow: 200_000
            )
        case .nemotron35LightningFree:
            LLMModelInfo(
                modelID: "nvidia/nemotron-3.5-lightning:free",
                displayName: "Nemotron 3.5 Lightning",
                storageKey: "nemotron35LightningFree",
                tier: .free,
                supportsImageInput: false,
                contextWindow: 1_000_000
            )
        case .nemotron35SuperVLFree:
            LLMModelInfo(
                modelID: "nvidia/nemotron-3.5-super-vl:free", displayName: "Nemotron 3.5 Super VL", storageKey: "nemotron35SuperVLFree",
                tier: .free, contextWindow: 1_000_000
            )
        case .glm53Free:
            LLMModelInfo(
                modelID: "z-ai/glm-5.3:free", displayName: "GLM-5.3", storageKey: "glm53Free",
                tier: .free, supportsImageInput: false, contextWindow: 1_048_576
            )
        case .nexN25ProFree:
            // Gone from the listing by 2026-09-28; OpenRouter posts no date for a roster change.
            LLMModelInfo(
                modelID: "nex-agi/nex-n2.5-pro:free", displayName: "Nex N2.5 Pro", storageKey: "nexN25ProFree",
                lifecycle: .retired(nil), tier: .free, contextWindow: 262_144
            )
        case .qwen38Free:
            // Gone from the listing by 2026-10-10 (only the paid qwen/qwen3.8-27b remains).
            LLMModelInfo(
                modelID: "qwen/qwen3.8-27b:free", displayName: "Qwen 3.8 27B", storageKey: "qwen38Free",
                lifecycle: .retired(nil), tier: .free, contextWindow: 262_144
            )
        case let .custom(id):
            LLMModelInfo.custom(id)
        }
    }

    /// A free preset that left the roster resolves to the free router, which
    /// follows the roster wherever it goes.
    var successor: Self? {
        switch self {
        case .nexN25ProFree, .qwen38Free: .freeRouter
        default: nil
        }
    }
}
