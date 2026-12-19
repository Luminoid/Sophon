//
//  GeminiCatalogTests.swift
//  SophonGeminiTests
//
//  Locks the catalog metadata rules: the free-tier rule for the recommended
//  presets, the audit invariants, what `current` and its filters contain, and
//  the "Sophon decides" configuration defaults.
//

import Foundation
import SophonCore
import SophonGemini
import SophonTestSupport
import Testing

struct GeminiCatalogTests {
    /// Exhaustive on purpose, with no `default`: a preset added to the enum stops
    /// this file from compiling until it is listed here, which is the moment
    /// to add it to `allStandardCases` and to the storage keys below.
    private static func isPreset(_ model: GeminiModel) -> Bool {
        switch model {
        case .gemini25FlashLite, .gemini25Flash, .gemini25Pro, .gemini3Flash, .gemini31FlashLite,
             .gemini31Pro, .gemini35FlashLite, .gemini35Flash, .gemini36Flash, .gemini37Flash,
             .gemini38Flash, .gemini4Carbon, .gemini4Hydrogen, .gemini4Neon, .geminiHelium:
            true
        case .custom:
            false
        }
    }

    @Test
    func `Catalog audit is clean`() {
        #expect(LLMCatalogAudit.violations(in: GeminiModel.self) == [])
        #expect(GeminiModel.verifiedOn == LLMModelInfo.day(2026, 12, 19))
    }

    /// Consumer apps persist these. A key may join the end of the list; none
    /// may change or leave.
    @Test
    func `Storage keys are append-only`() {
        #expect(GeminiModel.allStandardCases.map(\.storageKey) == [
            "gemini25FlashLite", "gemini25Flash", "gemini25Pro", "gemini3Flash", "gemini31FlashLite",
            "gemini31Pro", "gemini35FlashLite", "gemini35Flash", "gemini36Flash", "gemini37Flash",
            "gemini38Flash", "gemini4Carbon", "gemini4Hydrogen", "gemini4Neon", "geminiHelium",
        ])
        #expect(GeminiModel.allStandardCases.allSatisfy(Self.isPreset))
        #expect(!Self.isPreset(.custom("gemini-9-ultra")))
    }

    @Test
    func `No successor edge leaves the free tier`() {
        #expect(LLMCatalogAudit.freeToPaidSuccessors(in: GeminiModel.self) == [])
        #expect(GeminiModel.gemini25Pro.successor == .gemini38Flash)
        #expect(GeminiModel.gemini25Pro.info.pricing == GeminiModel.gemini38Flash.info.pricing)
        #expect(GeminiModel.gemini25Flash.info.pricing == GeminiModel.gemini35FlashLite.info.pricing)
    }

    @Test
    func `The introductory Flash price carries its end date`() {
        let end = LLMModelInfo.day(2026, 12, 31)
        for preset in [GeminiModel.gemini25Pro, .gemini36Flash, .gemini37Flash, .gemini38Flash] {
            #expect(preset.info.pricing?.validThrough == end)
        }
        #expect(GeminiModel.gemini35Flash.info.pricing?.validThrough == nil)
        let inNovember = LLMCatalogAudit.upcomingChanges(in: GeminiModel.self, asOf: LLMModelInfo.day(2026, 11, 15))
        #expect(inNovember.contains("gemini-3.8-flash: its price holds through 2026-12-31"))
        #expect(LLMCatalogAudit.staleness(in: GeminiModel.self, asOf: LLMModelInfo.day(2026, 12, 31), maxVerificationAgeDays: 365) == [], "the last day still has the price")
        let inJanuary = LLMCatalogAudit.staleness(in: GeminiModel.self, asOf: LLMModelInfo.day(2027, 1, 2), maxVerificationAgeDays: 365)
        #expect(inJanuary.contains("gemini-3.8-flash: its price held through 2026-12-31; record the new one"))
    }

    /// Users bring their own key, so the out-of-box models must work on a free
    /// key with no billing enabled.
    @Test
    func `Recommended default and fallback are current free-tier models`() {
        for preset in [GeminiModel.recommendedDefault, GeminiModel.recommendedFallback] {
            #expect(preset.hasFreeTier, "\(preset.modelID) must have a free tier")
            #expect(!preset.isDeprecated, "\(preset.modelID) must be current")
        }
        #expect(GeminiModel.recommendedDefault == .gemini38Flash)
        #expect(GeminiModel.recommendedFallback == .gemini35FlashLite)
        #expect(GeminiModel.freeAccess.isPermanent)
    }

    @Test
    func `current excludes deprecated presets and keeps paid ones`() {
        let current = GeminiModel.current
        #expect(!current.contains(.gemini3Flash))
        #expect(!current.contains(.gemini31FlashLite))
        #expect(!current.contains(.gemini35Flash), "deprecated 2026-10-08, routed to 3.6 Flash")
        #expect(!current.contains(.gemini37Flash), "deprecated 2026-10-08, routed to 3.8 Flash")
        #expect(!current.contains(.gemini25Flash), "routed to 3.5 Flash-Lite since 2026-12-01")
        #expect(current.contains(.gemini31Pro))
        #expect(current.contains(.gemini38Flash))
    }

    @Test
    func `Generation and tier filters match the documented rosters`() {
        #expect(GeminiModel.current(minimumGeneration: 3) == [
            .gemini31Pro, .gemini35FlashLite, .gemini36Flash, .gemini38Flash, .gemini4Carbon, .gemini4Hydrogen, .gemini4Neon, .geminiHelium,
        ])
        #expect(GeminiModel.currentFreeTier.filter { $0.info.generation == 4 } == [.gemini4Hydrogen, .geminiHelium])
        #expect(GeminiModel.geminiHelium.info.releaseDate == LLMModelInfo.day(2026, 12, 18))
        #expect(!GeminiModel.currentFreeTier.contains(.gemini31Pro))
        #expect(GeminiModel.currentFreeTier.contains(.gemini38Flash))
    }

    @Test
    func `Deprecated presets carry their documented shutdown dates`() {
        #expect(GeminiModel.gemini31FlashLite.info.lifecycle == .deprecated(shutdown: LLMModelInfo.day(2027, 5, 7)))
        #expect(GeminiModel.gemini3Flash.info.lifecycle == .deprecated(shutdown: nil))
        #expect(GeminiModel.gemini25Pro.info.lifecycle == .deprecated(shutdown: nil))
        #expect(GeminiModel.gemini35Flash.info.lifecycle == .deprecated(shutdown: nil))
        #expect(GeminiModel.gemini37Flash.info.lifecycle == .deprecated(shutdown: nil))
        #expect(GeminiModel.gemini36Flash.info.releaseDate == LLMModelInfo.day(2026, 7, 21))
        #expect(GeminiModel.gemini38Flash.info.lifecycle == .current)
    }

    @Test
    func `Gemini 4 models carry standard pricing and unified context limits`() {
        let cases: [(GeminiModel, Double, Double)] = [
            (.gemini4Carbon, 4, 20),
            (.gemini4Hydrogen, 1.50, 7.50),
            (.gemini4Neon, 3, 15),
            (.geminiHelium, 1.50, 7.50),
        ]
        for (preset, input, output) in cases {
            #expect(preset.info.pricing == LLMModelPricing(input: input, output: output))
            #expect(preset.info.contextWindow == 1_048_576)
            #expect(preset.info.supportsImageInput)
        }
    }

    @Test
    func `Sampling parameters are flagged per model generation`() {
        let ignoring: [GeminiModel] = [
            .gemini25Flash, .gemini25Pro, .gemini35FlashLite, .gemini35Flash, .gemini36Flash, .gemini37Flash, .gemini38Flash,
            .gemini4Carbon, .gemini4Hydrogen, .gemini4Neon, .geminiHelium,
        ]
        for preset in ignoring {
            #expect(!preset.info.supportsTemperature, "\(preset.modelID) ignores sampling parameters")
        }
        for preset in GeminiModel.allStandardCases where !ignoring.contains(preset) {
            #expect(preset.info.supportsTemperature, "\(preset.modelID) still takes a temperature")
        }
        #expect(!GeminiModel.recommendedDefault.info.supportsTemperature)
        #expect(!GeminiModel.recommendedFallback.info.supportsTemperature)
        #expect(!GeminiModel.custom("gemini-9-ultra").info.supportsTemperature, "nothing is known about a custom ID")
    }

    @Test
    func `A keychain-only configuration lets Sophon pick the models`() {
        let configuration = GeminiClientConfiguration(keychainAccount: "com.sophon.tests.catalog", defaults: LLMTestSupport.makeDefaults())
        #expect(configuration.defaultModel == .recommendedDefault)
        #expect(configuration.fallbackModel == .recommendedFallback)
        #expect(configuration.availableModels == GeminiModel.current)
    }

    @Test
    func `Custom models resolve their metadata from the ID`() {
        let custom = GeminiModel.custom("gemini-9-ultra")
        #expect(custom.customModelID == "gemini-9-ultra")
        #expect(custom.modelID == "gemini-9-ultra")
        #expect(custom.storageKey == "custom")
        #expect(!custom.isDeprecated)
    }
}

/// Compares the catalog with today's date, so it runs only where that is
/// wanted: `make catalog-check` and the scheduled workflow set the variable.
/// What needs an edit fails the run; what is merely coming is a warning.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SOPHON_CATALOG_CLOCK"] == "1"))
struct GeminiCatalogStalenessTests {
    private func check<Model: LLMModelPreset>(_: Model.Type, named name: String) {
        let today = Date()
        for finding in LLMCatalogAudit.staleness(in: Model.self, asOf: today) {
            Issue.record("\(name): \(finding)")
        }
        for change in LLMCatalogAudit.upcomingChanges(in: Model.self, asOf: today) {
            Issue.record("\(name): \(change)", severity: .warning)
        }
    }

    @Test
    func `The Gemini catalog is fresh today`() {
        check(GeminiModel.self, named: "Gemini")
    }
}
