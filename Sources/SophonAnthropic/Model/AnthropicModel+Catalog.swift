//
//  AnthropicModel+Catalog.swift
//  SophonAnthropic
//
//  Anthropic (Claude) catalog. Verified against platform.claude.com (models
//  overview, each model's page, deprecations, pricing) on 2026-10-10. Opus
//  5.5 (2026-09-22), Sonnet 5.5 (2026-09-28), Haiku 5.5 (2026-10-07), and
//  Fable 5.1 are the latest models; Opus 5, Sonnet 5, Fable 5, and the 4.x
//  line carry a "legacy" label and are still served. Sonnet 4.5 was
//  deprecated on 2026-09-30 and retires 2026-11-30, with Sonnet 5.5 as the
//  documented replacement. Every other model is active with a "not sooner
//  than" retirement date; the nearest are Haiku 4.5 (2026-10-15) and Opus 4.5
//  (2026-11-24), so a deprecation notice for either can come at any time
//  (Anthropic gives at least 60 days' notice).
//
//  Haiku 5.5 bills by prompt length: $0.10 / $0.50 per 1M tokens for prompts
//  up to 100K tokens, $0.50 / $2.50 above; `pricing` records the lower tier.
//  A non-default temperature is a 400 on Claude 4.7 and later (Sonnet 5.5 and
//  Haiku 5.5 included); the 4.6 and 4.5 lines and Haiku 4.5 still accept one.
//  A conversation that ends on an assistant turn (prefill) is a 400 on Claude
//  4.6 and later (`acceptsPrefill`). Reasoning effort is accepted by Opus 4.5
//  and later except Sonnet 4.5 and Haiku 4.5, with `xhigh` from 4.7 on and
//  `max` from 4.6 on; Sonnet 5.5 and Haiku 5.5 take all five levels
//  (`supportedEfforts`); with none sent, Opus 5.5 and Haiku 5.5 run at
//  `medium` and the other models that take effort at `high`. Before 4.6 a
//  dateless ID is an alias of a dated snapshot; from 4.6 on the dateless ID
//  is itself the pinned snapshot.
//

import Foundation
import SophonCore

public extension AnthropicModel {
    static let allStandardCases: [Self] = [
        .claudeOpus55, .claudeSonnet55, .claudeHaiku55, .claudeOpus5, .claudeSonnet5, .claudeHaiku45, .claudeFable51, .claudeFable5,
        .claudeOpus48, .claudeOpus47, .claudeOpus46, .claudeSonnet46, .claudeOpus45, .claudeSonnet45,
    ]

    /// The day this catalog was last checked against the provider's pages.
    static let verifiedOn = LLMModelInfo.day(2026, 10, 10)
    /// Sonnet over Opus for the same reason Gemini defaults to Flash over Pro:
    /// end users pay per token on their own key.
    static let recommendedDefault: Self = .claudeSonnet55
    /// The Haiku-class safety net: the cheapest current model, with the same
    /// window, image input, and effort levels as the default.
    static let recommendedFallback: Self = .claudeHaiku55

    static let freeAccess: LLMProviderFreeAccess = .trialCredit(
        note: "A small free credit for new Console accounts (may require phone verification); afterwards usage is prepaid in the Console."
    )

    var info: LLMModelInfo {
        switch self {
        case .claudeOpus55:
            LLMModelInfo(
                modelID: "claude-opus-5-5",
                displayName: "Claude Opus 5.5",
                storageKey: "claudeOpus55",
                generation: 5.5,
                releaseDate: LLMModelInfo.day(2026, 9, 22),
                pricing: LLMModelPricing(input: 4.00, output: 20.00),
                supportsTemperature: false,
                contextWindow: 1_000_000
            )
        case .claudeSonnet55:
            LLMModelInfo(
                modelID: "claude-sonnet-5-5",
                displayName: "Claude Sonnet 5.5",
                storageKey: "claudeSonnet55",
                generation: 5.5,
                releaseDate: LLMModelInfo.day(2026, 9, 28),
                pricing: LLMModelPricing(input: 2.00, output: 10.00),
                supportsTemperature: false,
                contextWindow: 1_000_000
            )
        case .claudeHaiku55:
            // Prompts over 100K tokens bill at $0.50 / $2.50.
            LLMModelInfo(
                modelID: "claude-haiku-5-5",
                displayName: "Claude Haiku 5.5",
                storageKey: "claudeHaiku55",
                generation: 5.5,
                releaseDate: LLMModelInfo.day(2026, 10, 7),
                pricing: LLMModelPricing(input: 0.10, output: 0.50),
                supportsTemperature: false,
                contextWindow: 1_000_000
            )
        case .claudeOpus5:
            LLMModelInfo(
                modelID: "claude-opus-5",
                displayName: "Claude Opus 5",
                storageKey: "claudeOpus5",
                generation: 5.0,
                releaseDate: LLMModelInfo.day(2026, 7, 24),
                pricing: LLMModelPricing(input: 5.00, output: 25.00),
                supportsTemperature: false,
                contextWindow: 1_000_000
            )
        case .claudeSonnet5:
            LLMModelInfo(
                modelID: "claude-sonnet-5",
                displayName: "Claude Sonnet 5",
                storageKey: "claudeSonnet5",
                generation: 5.0,
                releaseDate: LLMModelInfo.day(2026, 6, 30),
                pricing: LLMModelPricing(input: 2.00, output: 10.00),
                supportsTemperature: false,
                contextWindow: 1_000_000
            )
        case .claudeHaiku45:
            LLMModelInfo(
                modelID: "claude-haiku-4-5",
                displayName: "Claude Haiku 4.5",
                storageKey: "claudeHaiku45",
                generation: 4.5,
                releaseDate: LLMModelInfo.day(2025, 10, 15),
                pricing: LLMModelPricing(input: 1.00, output: 5.00),
                contextWindow: 200_000
            )
        case .claudeFable51:
            LLMModelInfo(
                modelID: "claude-fable-5-1",
                displayName: "Claude Fable 5.1",
                storageKey: "claudeFable51",
                generation: 5.1,
                releaseDate: LLMModelInfo.day(2026, 9, 1),
                pricing: LLMModelPricing(input: 10.00, output: 50.00),
                supportsTemperature: false,
                contextWindow: 1_000_000
            )
        case .claudeFable5:
            LLMModelInfo(
                modelID: "claude-fable-5",
                displayName: "Claude Fable 5",
                storageKey: "claudeFable5",
                generation: 5.0,
                releaseDate: LLMModelInfo.day(2026, 6, 9),
                pricing: LLMModelPricing(input: 10.00, output: 50.00),
                supportsTemperature: false,
                contextWindow: 1_000_000
            )
        case .claudeOpus48:
            LLMModelInfo(
                modelID: "claude-opus-4-8",
                displayName: "Claude Opus 4.8",
                storageKey: "claudeOpus48",
                generation: 4.8,
                releaseDate: LLMModelInfo.day(2026, 5, 28),
                pricing: LLMModelPricing(input: 5.00, output: 25.00),
                supportsTemperature: false,
                contextWindow: 1_000_000
            )
        case .claudeOpus47:
            LLMModelInfo(
                modelID: "claude-opus-4-7",
                displayName: "Claude Opus 4.7",
                storageKey: "claudeOpus47",
                generation: 4.7,
                releaseDate: LLMModelInfo.day(2026, 4, 16),
                pricing: LLMModelPricing(input: 5.00, output: 25.00),
                supportsTemperature: false,
                contextWindow: 1_000_000
            )
        case .claudeOpus46:
            LLMModelInfo(
                modelID: "claude-opus-4-6",
                displayName: "Claude Opus 4.6",
                storageKey: "claudeOpus46",
                generation: 4.6,
                releaseDate: LLMModelInfo.day(2026, 2, 5),
                pricing: LLMModelPricing(input: 5.00, output: 25.00),
                contextWindow: 1_000_000
            )
        case .claudeSonnet46:
            LLMModelInfo(
                modelID: "claude-sonnet-4-6",
                displayName: "Claude Sonnet 4.6",
                storageKey: "claudeSonnet46",
                generation: 4.6,
                releaseDate: LLMModelInfo.day(2026, 2, 17),
                pricing: LLMModelPricing(input: 3.00, output: 15.00),
                contextWindow: 1_000_000
            )
        case .claudeOpus45:
            LLMModelInfo(
                modelID: "claude-opus-4-5",
                displayName: "Claude Opus 4.5",
                storageKey: "claudeOpus45",
                generation: 4.5,
                releaseDate: LLMModelInfo.day(2025, 11, 24),
                pricing: LLMModelPricing(input: 5.00, output: 25.00),
                contextWindow: 200_000
            )
        case .claudeSonnet45:
            // Deprecated 2026-09-30; Anthropic names Sonnet 5.5 as the replacement.
            LLMModelInfo(
                modelID: "claude-sonnet-4-5",
                displayName: "Claude Sonnet 4.5",
                storageKey: "claudeSonnet45",
                lifecycle: .deprecated(shutdown: LLMModelInfo.day(2026, 11, 30)),
                generation: 4.5,
                releaseDate: LLMModelInfo.day(2025, 9, 29),
                pricing: LLMModelPricing(input: 3.00, output: 15.00),
                contextWindow: 200_000
            )
        case let .custom(id):
            LLMModelInfo.custom(id)
        }
    }

    /// Anthropic's documented replacement for a deprecated preset (Sonnet 4.5,
    /// retiring 2026-11-30). Current presets carry no successor. The store
    /// walks this chain when a stored model is outside the app's roster.
    var successor: Self? {
        switch self {
        case .claudeSonnet45: .claudeSonnet55
        default: nil
        }
    }

    /// The `output_config.effort` levels the model accepts. Sending one it
    /// does not accept is a 400, so the client sends `effort` only when it is
    /// listed here. Empty for Sonnet 4.5 and Haiku 4.5, which take none, and
    /// for a custom ID, about which nothing is known.
    var supportedEfforts: Set<AnthropicEffort> {
        switch self {
        case .claudeOpus55, .claudeSonnet55, .claudeHaiku55, .claudeOpus5, .claudeSonnet5, .claudeFable51, .claudeFable5, .claudeOpus48, .claudeOpus47:
            [.low, .medium, .high, .xhigh, .max]
        case .claudeOpus46, .claudeSonnet46:
            [.low, .medium, .high, .max]
        case .claudeOpus45:
            [.low, .medium, .high]
        case .claudeHaiku45, .claudeSonnet45, .custom:
            []
        }
    }

    /// Whether the model accepts a conversation that ends on an assistant
    /// turn (a prefilled reply). Prefill is a 400 on Claude 4.6 and later
    /// (Haiku 5.5 included, even with thinking off), so only the 4.5 line
    /// takes it. True for a custom ID, about which nothing is known: the
    /// server decides.
    var acceptsPrefill: Bool {
        switch self {
        case .claudeHaiku45, .claudeSonnet45, .claudeOpus45, .custom:
            true
        case .claudeOpus55, .claudeSonnet55, .claudeHaiku55, .claudeOpus5, .claudeSonnet5, .claudeFable51, .claudeFable5,
             .claudeOpus48, .claudeOpus47, .claudeOpus46, .claudeSonnet46:
            false
        }
    }
}
