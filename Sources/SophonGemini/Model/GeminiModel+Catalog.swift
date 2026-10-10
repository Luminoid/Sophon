//
//  GeminiModel+Catalog.swift
//  SophonGemini
//
//  Gemini API model catalog. The union of every preset the consuming apps have
//  ever shipped, so stored storage keys keep resolving; per-app availability is
//  scoped by `GeminiClientConfiguration.availableModels` via `GeminiModelStore`.
//
//  Metadata verified against Google's models, deprecations, pricing, and
//  changelog pages on 2026-10-10. Re-verify there before promoting a preset to
//  `recommendedDefault`; `GeminiCatalogTests` locks the free-tier rule. Since
//  2026-09-18 the 2.5 family is served only to projects that already used it
//  (Google calls it "limited access", not deprecated, with no shutdown date);
//  a new key cannot call it, so the catalog carries it as deprecated with no
//  shutdown so `current` leaves it out and stored selections walk on. On
//  2026-10-08 Google deprecated 3.5 Flash and 3.7 Flash with no shutdown date:
//  requests to them are routed to 3.6 Flash and 3.8 Flash, and the pricing
//  page no longer lists them (their recorded prices are the last published).
//
//  No successor edge leaves the free tier. Google's deprecations page names no
//  replacement for gemini-2.5-pro (3.1 Pro is named only for the retired 2.5
//  Pro preview IDs), so 2.5 Pro walks to 3.8 Flash, the newest free model,
//  rather than to the paid-only 3.1 Pro; `GeminiCatalogTests` pins the empty
//  list of free-to-paid edges.
//
//  Since 3.6 Flash and 3.5 Flash-Lite, Google documents `temperature`,
//  `top_p`, and `top_k` as deprecated and ignored "for these models and all
//  future Gemini model releases", and says supplying them in future model
//  generations returns an HTTP 400, so those presets (3.5 Flash too, which is
//  now served by 3.6 Flash) record `supportsTemperature: false`.
//

import Foundation
import SophonCore

public extension GeminiModel {
    /// All predefined cases (excludes `.custom`).
    static let allStandardCases: [Self] = [
        .gemini25FlashLite, .gemini25Flash, .gemini25Pro,
        .gemini3Flash, .gemini31FlashLite, .gemini31Pro,
        .gemini35FlashLite, .gemini35Flash, .gemini36Flash, .gemini37Flash, .gemini38Flash,
    ]

    /// The day this catalog was last checked against the provider's pages.
    static let verifiedOn = LLMModelInfo.day(2026, 10, 10)
    /// Newest GA Flash model with a free tier.
    static let recommendedDefault: Self = .gemini38Flash
    /// GA Flash-Lite model with a free tier and no shutdown announced.
    static let recommendedFallback: Self = .gemini35FlashLite

    static let freeAccess: LLMProviderFreeAccess = .permanentTier(
        note: "Google AI Studio keys call the 3.x Flash and Flash-Lite models with no billing account (rate-limited); "
            + "3.1 Pro is paid-only, and the 2.5 models answer only projects that used them before 2026-09-18."
    )

    private static let contextWindow = 1_048_576

    private static let introductoryPricingEnd = LLMModelInfo.day(2026, 12, 31)

    var info: LLMModelInfo {
        switch self {
        // The 2.5 family: limited access since 2026-09-18 (prior users only), no shutdown date.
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
                pricing: LLMModelPricing(input: 0.30, output: 2.50), contextWindow: Self.contextWindow
            )
        case .gemini25Pro:
            LLMModelInfo(
                modelID: "gemini-2.5-pro", displayName: "Gemini 2.5 Pro", storageKey: "gemini25Pro",
                lifecycle: .deprecated(shutdown: nil), tier: .free, generation: 2.5, releaseDate: LLMModelInfo.day(2025, 6, 17),
                pricing: LLMModelPricing(input: 1.25, output: 10.00), contextWindow: Self.contextWindow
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
                pricing: LLMModelPricing(input: 0.30, output: 2.50), supportsTemperature: false, contextWindow: Self.contextWindow
            )
        case .gemini35Flash:
            // Deprecated 2026-10-08 with no shutdown date; requests are routed to 3.6 Flash.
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
                pricing: LLMModelPricing(input: 0.75, output: 3.75, validThrough: Self.introductoryPricingEnd),
                supportsTemperature: false, contextWindow: Self.contextWindow
            )
        case .gemini37Flash:
            // Deprecated 2026-10-08 with no shutdown date; requests are routed to 3.8 Flash.
            LLMModelInfo(
                modelID: "gemini-3.7-flash", displayName: "Gemini 3.7 Flash", storageKey: "gemini37Flash",
                lifecycle: .deprecated(shutdown: nil), tier: .free, generation: 3.7, releaseDate: LLMModelInfo.day(2026, 8, 13),
                pricing: LLMModelPricing(input: 0.75, output: 3.75, validThrough: Self.introductoryPricingEnd),
                supportsTemperature: false, contextWindow: Self.contextWindow
            )
        case .gemini38Flash:
            LLMModelInfo(
                modelID: "gemini-3.8-flash", displayName: "Gemini 3.8 Flash", storageKey: "gemini38Flash",
                lifecycle: .current, tier: .free, generation: 3.8, releaseDate: LLMModelInfo.day(2026, 9, 2),
                pricing: LLMModelPricing(input: 0.75, output: 3.75, validThrough: Self.introductoryPricingEnd),
                supportsTemperature: false, contextWindow: Self.contextWindow
            )
        case let .custom(id):
            LLMModelInfo.custom(Self.requestID(forCustom: id))
        }
    }

    /// Google's documented replacement for a deprecated preset, or the closest
    /// same-tier upgrade where Google names none. The 2.5 family answers only
    /// projects that used it before 2026-09-18 (no shutdown date, no named
    /// replacement), so each walks to the closest current free model; 3 Flash
    /// Preview is deprecated with 3.6 Flash as its documented replacement; 3.1
    /// Flash-Lite shuts down 2027-05-07 with 3.5 Flash-Lite as its documented
    /// replacement; 3.5 Flash and 3.7 Flash (deprecated 2026-10-08) walk to
    /// the models Google routes them to, 3.6 Flash and 3.8 Flash. No edge
    /// leaves the free tier. Live GA presets deliberately carry no successor:
    /// an edge is added only when Google deprecates a preset or an app prunes
    /// it. `GeminiModelStore` walks this chain when a stored model is outside
    /// the app's catalog, so existing users land on the closest successor, not
    /// the fallback.
    var successor: Self? {
        switch self {
        case .gemini25FlashLite: .gemini31FlashLite
        case .gemini25Flash: .gemini36Flash
        case .gemini25Pro: .gemini38Flash
        case .gemini3Flash: .gemini36Flash
        case .gemini31FlashLite: .gemini35FlashLite
        case .gemini35Flash: .gemini36Flash
        case .gemini37Flash: .gemini38Flash
        default: nil
        }
    }
}
