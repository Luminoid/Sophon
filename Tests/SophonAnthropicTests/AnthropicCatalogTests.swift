//
//  AnthropicCatalogTests.swift
//  SophonAnthropicTests
//
//  Locks the Claude catalog: audit invariants, the Sonnet-over-Opus
//  recommendation, lifecycle and successors, sampling, effort, and prefill
//  flags, and configuration defaults.
//

import Foundation
import SophonAnthropic
import SophonCore
import SophonTestSupport
import Testing

struct AnthropicCatalogTests {
    /// Exhaustive on purpose, with no `default`: a preset added to the enum stops
    /// this file from compiling until it is listed here, which is the moment
    /// to add it to `allStandardCases` and to the storage keys below.
    private static func isPreset(_ model: AnthropicModel) -> Bool {
        switch model {
        case .claudeOpus55, .claudeSonnet55, .claudeHaiku55, .claudeOpus5, .claudeSonnet5,
             .claudeHaiku45, .claudeFable52, .claudeFable51, .claudeFable5, .claudeOpus48, .claudeOpus47,
             .claudeOpus46, .claudeSonnet46, .claudeOpus45, .claudeSonnet45:
            true
        case .custom:
            false
        }
    }

    /// Consumer apps persist these. The list is in the order the keys first
    /// shipped: a key may join its end; none may change or leave. The picker
    /// order is `allStandardCases`' own, so the comparison ignores order.
    @Test
    func `Storage keys are append-only`() {
        let shipped = [
            "claudeOpus55", "claudeOpus5", "claudeSonnet5", "claudeHaiku45", "claudeFable51",
            "claudeFable5", "claudeOpus48", "claudeOpus47", "claudeOpus46", "claudeSonnet46",
            "claudeOpus45", "claudeSonnet45", "claudeSonnet55", "claudeHaiku55", "claudeFable52",
        ]
        #expect(AnthropicModel.allStandardCases.map(\.storageKey).sorted() == shipped.sorted())
        #expect(AnthropicModel.allStandardCases.count == shipped.count)
        #expect(AnthropicModel.allStandardCases.allSatisfy(Self.isPreset))
        #expect(!Self.isPreset(.custom("claude-x")))
    }

    @Test
    func `Effort levels are listed per model line`() {
        let all = Set(AnthropicEffort.allCases)
        for preset in [AnthropicModel.claudeOpus55, .claudeSonnet55, .claudeHaiku55, .claudeOpus5, .claudeSonnet5, .claudeFable52, .claudeFable51, .claudeFable5, .claudeOpus48, .claudeOpus47] {
            #expect(preset.supportedEfforts == all, "\(preset.modelID) takes every level")
        }
        for preset in [AnthropicModel.claudeOpus46, .claudeSonnet46] {
            #expect(preset.supportedEfforts == [.low, .medium, .high, .max], "\(preset.modelID) has no xhigh")
        }
        #expect(AnthropicModel.claudeOpus45.supportedEfforts == [.low, .medium, .high])
        #expect(AnthropicModel.claudeSonnet45.supportedEfforts.isEmpty)
        #expect(AnthropicModel.claudeHaiku45.supportedEfforts.isEmpty)
        #expect(AnthropicModel.recommendedFallback.supportedEfforts == all, "the fallback takes whatever effort the default was sent")
        #expect(AnthropicModel.custom("claude-x").supportedEfforts.isEmpty)
    }

    @Test
    func `Catalog audit is clean and only Opus and Sonnet 4.5 are excluded`() {
        #expect(LLMCatalogAudit.violations(in: AnthropicModel.self) == [])
        #expect(LLMCatalogAudit.freeToPaidSuccessors(in: AnthropicModel.self).isEmpty)
        #expect(AnthropicModel.verifiedOn == LLMModelInfo.day(2026, 12, 17))
        #expect(AnthropicModel.current == AnthropicModel.allStandardCases.filter { $0 != .claudeSonnet45 && $0 != .claudeOpus45 })
        #expect(AnthropicModel.currentFreeTier.isEmpty)
        #expect(AnthropicModel.freeAccess == .none)
    }

    @Test
    func `Recommended presets and IDs`() {
        #expect(AnthropicModel.recommendedDefault == .claudeSonnet55)
        #expect(AnthropicModel.recommendedFallback == .claudeHaiku55)
        #expect(Array(AnthropicModel.allStandardCases.prefix(3)) == [.claudeOpus55, .claudeSonnet55, .claudeHaiku55], "the newest line leads the picker")
        #expect(AnthropicModel.claudeSonnet55.modelID == "claude-sonnet-5-5")
        #expect(AnthropicModel.claudeHaiku55.modelID == "claude-haiku-5-5")
        #expect(AnthropicModel.claudeHaiku55.displayName == "Claude Haiku 5.5")
        #expect(AnthropicModel.claudeSonnet55.info.pricing == LLMModelPricing(input: 2.00, output: 10.00))
        #expect(AnthropicModel.claudeHaiku55.info.pricing == LLMModelPricing(input: 0.10, output: 0.50), "the tier for prompts up to 100K tokens")
        #expect(AnthropicModel.claudeHaiku55.info.contextWindow == 1_000_000)
        #expect(AnthropicModel.claudeHaiku55.info.supportsImageInput)
        #expect(AnthropicModel.claudeHaiku55.info.releaseDate == LLMModelInfo.day(2026, 10, 7))
        #expect(AnthropicModel.claudeSonnet55.info.releaseDate == LLMModelInfo.day(2026, 9, 28))
        #expect(AnthropicModel.claudeSonnet5.modelID == "claude-sonnet-5")
        #expect(AnthropicModel.claudeHaiku45.modelID == "claude-haiku-4-5")
        #expect(AnthropicModel.claudeFable52.modelID == "claude-fable-5-2")
        #expect(AnthropicModel.claudeFable52.info.pricing == LLMModelPricing(input: 8, output: 40))
        #expect(AnthropicModel.claudeFable52.info.contextWindow == 1_000_000)
        #expect(AnthropicModel.claudeFable51.modelID == "claude-fable-5-1")
        #expect(AnthropicModel.claudeOpus55.modelID == "claude-opus-5-5")
        #expect(AnthropicModel.claudeOpus55.info.pricing?.inputPerMillion == 4.00)
        #expect(AnthropicModel.from(storageKey: "claudeOpus5") == .claudeOpus5)
    }

    @Test
    func `Sampling parameters are flagged per model line`() {
        for preset in [AnthropicModel.claudeOpus55, .claudeSonnet55, .claudeHaiku55, .claudeOpus5, .claudeSonnet5, .claudeFable52, .claudeFable51, .claudeFable5, .claudeOpus48, .claudeOpus47] {
            #expect(!preset.info.supportsTemperature, "\(preset.modelID) rejects sampling parameters")
        }
        for preset in [AnthropicModel.claudeHaiku45, .claudeOpus46, .claudeSonnet46, .claudeOpus45, .claudeSonnet45] {
            #expect(preset.info.supportsTemperature, "\(preset.modelID) accepts sampling parameters")
        }
        #expect(AnthropicModel.current(minimumGeneration: 5) == [.claudeOpus55, .claudeSonnet55, .claudeHaiku55, .claudeOpus5, .claudeSonnet5, .claudeFable52, .claudeFable51, .claudeFable5])
    }

    /// Prefill (a conversation ending on an assistant turn) is a 400 on Claude
    /// 4.6 and later, Haiku 5.5 included; only the 4.5 line takes it, and a
    /// custom ID is left to the server.
    @Test
    func `Only the 4.5 line accepts prefill`() {
        let accepting = AnthropicModel.allStandardCases.filter(\.acceptsPrefill)
        #expect(accepting == [.claudeHaiku45, .claudeOpus45, .claudeSonnet45])
        #expect(!AnthropicModel.recommendedDefault.acceptsPrefill)
        #expect(!AnthropicModel.recommendedFallback.acceptsPrefill)
        #expect(AnthropicModel.custom("claude-x").acceptsPrefill)
    }

    @Test
    func `Sonnet and Opus 4.5 walk to their 5.5 replacements`() {
        #expect(AnthropicModel.claudeSonnet45.info.lifecycle == .retired(LLMModelInfo.day(2026, 11, 30)))
        #expect(AnthropicModel.claudeOpus45.info.lifecycle == .deprecated(shutdown: LLMModelInfo.day(2027, 1, 22)))
        #expect(AnthropicModel.allStandardCases.filter { $0.successor != nil } == [.claudeOpus45, .claudeSonnet45])
        #expect(AnthropicModel.claudeHaiku45.info.lifecycle == .current)
        let upcoming = LLMCatalogAudit.upcomingChanges(in: AnthropicModel.self, asOf: AnthropicModel.verifiedOn)
        #expect(upcoming == ["claude-opus-4-5: shuts down on 2027-01-22"])

        let defaults = LLMTestSupport.makeDefaults()
        let configuration = AnthropicClientConfiguration(keychainAccount: "com.sophon.tests.anthropic", defaults: defaults)
        for (old, replacement) in [(AnthropicModel.claudeSonnet45, AnthropicModel.claudeSonnet55), (.claudeOpus45, .claudeOpus55)] {
            #expect(old.successor == replacement)
            defaults.set(old.storageKey, forKey: "ai.anthropicModel")
            #expect(configuration.modelStore.current == replacement)
        }
    }

    @Test
    func `A keychain-only configuration lets Sophon pick the models`() {
        let configuration = AnthropicClientConfiguration(keychainAccount: "com.sophon.tests.anthropic", defaults: LLMTestSupport.makeDefaults())
        #expect(configuration.defaultModel == .claudeSonnet55)
        #expect(configuration.fallbackModel == .claudeHaiku55)
        #expect(configuration.availableModels == AnthropicModel.current)
        #expect(configuration.enabledDefaultsKey == "ai.anthropicEnabled")
        #expect(configuration.modelDefaultsKey == "ai.anthropicModel")
        #expect(configuration.maxOutputTokens == 16000)
        #expect(configuration.effort == nil)
        #expect(configuration.extraHeaders.isEmpty)
    }
}

/// Compares the catalog with today's date, so it runs only where that is
/// wanted: `make catalog-check` and the scheduled workflow set the variable.
/// What needs an edit fails the run; what is merely coming is a warning.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SOPHON_CATALOG_CLOCK"] == "1"))
struct AnthropicCatalogStalenessTests {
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
    func `The Claude catalog is fresh today`() {
        check(AnthropicModel.self, named: "Claude")
    }
}
