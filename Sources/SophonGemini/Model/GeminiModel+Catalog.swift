//
//  GeminiModel+Catalog.swift
//  SophonGemini
//
//  Gemini API model catalog. The union of every preset the consuming apps have
//  ever shipped, so stored storage keys keep resolving; per-app availability is
//  scoped by `GeminiClientConfiguration.availableModels` via `GeminiModelStore`.
//
//  Verified against Google AI Studio's models, deprecations, pricing and
//  changelog pages on 2026-12-19. Helium belongs to Gemini 4 despite the
//  unnumbered model ID. Both Helium and Hydrogen have a free tier. Through
//  December 2026 their paid rates are twice those of the default 3.8 Flash.
//
//  Since December 1, Google serves 2.5 Flash as 3.5 Flash-Lite and 2.5 Pro
//  as 3.8 Flash, at the replacement models' rates. Keep the aliases callable
//  on explicit rosters and apply the replacements' sampling restrictions.
//  Only prior 2.5 users can call 2.5 Flash-Lite, so omit it from `current`.
//  The 3.5 and 3.7 Flash aliases route to 3.6 and 3.8 Flash respectively.
//  Argon now routes to Carbon for existing projects and rejects new ones.
//

import Foundation
import SophonCore

public extension GeminiModel {
    /// All predefined cases (excludes `.custom`).
    static let allStandardCases: [Self] = [
        .gemini25FlashLite, .gemini25Flash, .gemini25Pro,
        .gemini3Flash, .gemini31FlashLite, .gemini31Pro,
        .gemini35FlashLite, .gemini35Flash, .gemini36Flash, .gemini37Flash, .gemini38Flash,
        .gemini4Carbon, .gemini4Hydrogen, .gemini4Neon, .geminiHelium,
    ]

    /// The day this catalog was last checked against the provider's pages.
    static let verifiedOn = LLMModelInfo.day(2026, 12, 19)
    /// Newest GA Flash model with a free tier.
    static let recommendedDefault: Self = .gemini38Flash
    /// GA Flash-Lite model with a free tier and no shutdown announced.
    static let recommendedFallback: Self = .gemini35FlashLite

    static let freeAccess: LLMProviderFreeAccess = .permanentTier(
        note: "Gemini Helium, Gemini 4 Hydrogen and the 3.x Flash and Flash-Lite models have a rate-limited free tier. "
            + "Gemini 4 Carbon, Gemini 4 Neon and Gemini 3.1 Pro require billing."
    )

    private static let contextWindow = 1_048_576

    private static let flashPricing = LLMModelPricing(input: 0.75, output: 3.75, validThrough: LLMModelInfo.day(2026, 12, 31))
    private static let flashLitePricing = LLMModelPricing(input: 0.30, output: 2.50)

    var info: LLMModelInfo {
        switch self {
        case .gemini25FlashLite:
            LLMModelInfo(
                modelID: "gemini-2.5-flash-lite", displayName: "Gemini 2.5 Flash-Lite", storageKey: "gemini25FlashLite",
                lifecycle: .deprecated(shutdown: nil), tier: .free, generation: 2.5, releaseDate: LLMModelInfo.day(2025, 7, 22),
                pricing: LLMModelPricing(input: 0.10, output: 0.40), contextWindow: Self.contextWindow
            )
        case .gemini25Flash:
            LLMModelInfo(
                modelID: "gemini-2.5-flash", displayName: "Gemini 2.5 Flash", storageKey: "gemini25Flash",
                lifecycle: .deprecated(shutdown: nil), tier: .free, generation: 2.5, releaseDate: LLMModelInfo.day(2025, 6, 17),
                pricing: Self.flashLitePricing, supportsTemperature: false, contextWindow: Self.contextWindow
            )
        case .gemini25Pro:
            LLMModelInfo(
                modelID: "gemini-2.5-pro", displayName: "Gemini 2.5 Pro", storageKey: "gemini25Pro",
                lifecycle: .deprecated(shutdown: nil), tier: .free, generation: 2.5, releaseDate: LLMModelInfo.day(2025, 6, 17),
                pricing: Self.flashPricing, supportsTemperature: false, contextWindow: Self.contextWindow
            )
        case .gemini3Flash:
            // Deprecated with no shutdown date; Google names 3.6 Flash as the replacement.
            LLMModelInfo(
                modelID: "gemini-3-flash-preview", displayName: "Gemini 3 Flash (Preview)", storageKey: "gemini3Flash",
                lifecycle: .deprecated(shutdown: nil), tier: .free, generation: 3.0, releaseDate: LLMModelInfo.day(2025, 12, 17),
                pricing: LLMModelPricing(input: 0.50, output: 3.00), contextWindow: Self.contextWindow
            )
        case .gemini31FlashLite:
            LLMModelInfo(
                modelID: "gemini-3.1-flash-lite", displayName: "Gemini 3.1 Flash-Lite", storageKey: "gemini31FlashLite",
                lifecycle: .deprecated(shutdown: LLMModelInfo.day(2027, 5, 7)), tier: .free, generation: 3.1, releaseDate: LLMModelInfo.day(2026, 5, 7),
                pricing: LLMModelPricing(input: 0.25, output: 1.50), contextWindow: Self.contextWindow
            )
        case .gemini31Pro:
            LLMModelInfo(
                modelID: "gemini-3.1-pro-preview", displayName: "Gemini 3.1 Pro (Preview)", storageKey: "gemini31Pro",
                lifecycle: .current, tier: .paid, generation: 3.1, releaseDate: LLMModelInfo.day(2026, 2, 19),
                pricing: LLMModelPricing(input: 2.00, output: 12.00), contextWindow: Self.contextWindow
            )
        case .gemini35FlashLite:
            LLMModelInfo(
                modelID: "gemini-3.5-flash-lite", displayName: "Gemini 3.5 Flash-Lite", storageKey: "gemini35FlashLite",
                lifecycle: .current, tier: .free, generation: 3.5, releaseDate: LLMModelInfo.day(2026, 7, 21),
                pricing: Self.flashLitePricing, supportsTemperature: false, contextWindow: Self.contextWindow
            )
        case .gemini35Flash:
            // Routed to 3.6 Flash. Google no longer publishes a separate 3.5 Flash rate, so retain its last listed rate.
            LLMModelInfo(
                modelID: "gemini-3.5-flash", displayName: "Gemini 3.5 Flash", storageKey: "gemini35Flash",
                lifecycle: .deprecated(shutdown: nil), tier: .free, generation: 3.5, releaseDate: LLMModelInfo.day(2026, 5, 19),
                pricing: LLMModelPricing(input: 1.50, output: 9.00), supportsTemperature: false, contextWindow: Self.contextWindow
            )
        // 3.6 through 3.8 Flash: introductory $0.75 / $3.75 through 2026-12-31, then $1.50 / $7.50.
        // `validThrough` puts the end of the offer in front of the staleness check.
        case .gemini36Flash:
            LLMModelInfo(
                modelID: "gemini-3.6-flash", displayName: "Gemini 3.6 Flash", storageKey: "gemini36Flash",
                lifecycle: .current, tier: .free, generation: 3.6, releaseDate: LLMModelInfo.day(2026, 7, 21),
                pricing: Self.flashPricing, supportsTemperature: false, contextWindow: Self.contextWindow
            )
        case .gemini37Flash:
            // Deprecated 2026-10-08 with no shutdown date; requests are routed to 3.8 Flash.
            LLMModelInfo(
                modelID: "gemini-3.7-flash", displayName: "Gemini 3.7 Flash", storageKey: "gemini37Flash",
                lifecycle: .deprecated(shutdown: nil), tier: .free, generation: 3.7, releaseDate: LLMModelInfo.day(2026, 8, 13),
                pricing: Self.flashPricing, supportsTemperature: false, contextWindow: Self.contextWindow
            )
        case .gemini38Flash:
            LLMModelInfo(
                modelID: "gemini-3.8-flash", displayName: "Gemini 3.8 Flash", storageKey: "gemini38Flash",
                lifecycle: .current, tier: .free, generation: 3.8, releaseDate: LLMModelInfo.day(2026, 9, 2),
                pricing: Self.flashPricing, supportsTemperature: false, contextWindow: Self.contextWindow
            )
        case .gemini4Carbon:
            LLMModelInfo(
                modelID: "gemini-4-carbon", displayName: "Gemini 4 Carbon", storageKey: "gemini4Carbon",
                tier: .paid, generation: 4.0, releaseDate: LLMModelInfo.day(2026, 11, 10),
                pricing: LLMModelPricing(input: 4.00, output: 20.00), supportsTemperature: false, contextWindow: Self.contextWindow
            )
        case .gemini4Hydrogen:
            LLMModelInfo(
                modelID: "gemini-4-hydrogen", displayName: "Gemini 4 Hydrogen", storageKey: "gemini4Hydrogen",
                tier: .free, generation: 4.0, releaseDate: LLMModelInfo.day(2026, 11, 12),
                pricing: LLMModelPricing(input: 1.50, output: 7.50), supportsTemperature: false, contextWindow: Self.contextWindow
            )
        case .gemini4Neon:
            LLMModelInfo(
                modelID: "gemini-4-neon", displayName: "Gemini 4 Neon", storageKey: "gemini4Neon",
                tier: .paid, generation: 4.0, releaseDate: LLMModelInfo.day(2026, 11, 18),
                pricing: LLMModelPricing(input: 3.00, output: 15.00), supportsTemperature: false, contextWindow: Self.contextWindow
            )
        case .geminiHelium:
            LLMModelInfo(
                modelID: "gemini-helium", displayName: "Gemini Helium", storageKey: "geminiHelium",
                tier: .free, generation: 4.0, releaseDate: LLMModelInfo.day(2026, 12, 18),
                pricing: LLMModelPricing(input: 1.50, output: 7.50), supportsTemperature: false, contextWindow: Self.contextWindow
            )
        case let .custom(id):
            LLMModelInfo.custom(Self.requestID(forCustom: id))
        }
    }

    /// Follow Google's routing for aliases, and preserve the free tier for
    /// stored selections. 2.5 Flash-Lite walks through 3.1 Flash-Lite on
    /// rosters that still offer it.
    var successor: Self? {
        switch self {
        case .gemini25FlashLite: .gemini31FlashLite
        case .gemini25Flash: .gemini35FlashLite
        case .gemini25Pro: .gemini38Flash
        case .gemini3Flash: .gemini36Flash
        case .gemini31FlashLite: .gemini35FlashLite
        case .gemini35Flash: .gemini36Flash
        case .gemini37Flash: .gemini38Flash
        default: nil
        }
    }
}
