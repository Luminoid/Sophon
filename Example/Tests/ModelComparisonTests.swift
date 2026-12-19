//
//  ModelComparisonTests.swift
//  SophonExampleTests
//

import Foundation
import SophonAnthropic
import SophonCore
import SophonGemini
import SophonOpenAI
import Testing
@testable import SophonExample

@MainActor
struct ModelComparisonTests {
    @Test
    func `Each provider contributes every current preset once across regions`() {
        let expected: [String: [LLMModelInfo]] = [
            "Gemini": GeminiModel.current.map(\.info),
            "OpenAI": OpenAIModel.current.map(\.info),
            "Groq": GroqModel.current.map(\.info),
            "Mistral": MistralModel.current.map(\.info),
            "OpenRouter": OpenRouterModel.current.map(\.info),
            "DeepSeek": DeepSeekModel.current.map(\.info),
            "Qwen": QwenModel.current.map(\.info),
            "GLM": GLMModel.current.map(\.info),
            "Kimi": KimiModel.current.map(\.info),
            "Doubao": DoubaoModel.current.map(\.info),
            "Claude": AnthropicModel.current.map(\.info),
        ]
        let models = ComparisonModel.catalog()
        let groups = Dictionary(grouping: models, by: \.provider)
        #expect(Set(models.map(\.id)).count == models.count)
        #expect(Set(groups.keys) == Set(expected.keys))
        for (provider, presets) in expected {
            #expect(Set(groups[provider, default: []].map(\.info)) == Set(presets), "\(provider)")
        }
    }

    @Test
    func `Provider, free and image filters combine with model ID search`() {
        let models = ComparisonModel.catalog()
        var query = ComparisonQuery()
        query.provider = "GLM"
        query.freeOnly = true
        query.imagesOnly = true
        #expect(query.sections(in: models).flatMap(\.models).map(\.info) == [GLMModel.glm46VFlash.info])

        query.search = "  GLM-4.6V-FLASH  "
        #expect(query.sections(in: models).flatMap(\.models).map(\.info) == [GLMModel.glm46VFlash.info])
        query.search = "glm-4.7-flash"
        #expect(query.sections(in: models).isEmpty)
    }

    @Test(arguments: [true, false])
    func `Input and output prices sort within currencies and unpriced models come last`(ascending: Bool) {
        let models = ComparisonModel.catalog()
        var query = ComparisonQuery()
        query.ascending = ascending
        for metric in [ComparisonQuery.Metric.input, .output] {
            query.metric = metric
            let sections = query.sections(in: models)
            #expect(sections.map(\.currency) == [.cny, .usd, nil])
            for section in sections {
                let matching = models.filter { $0.info.pricing?.currency == section.currency }
                #expect(Set(section.models.map(\.id)) == Set(matching.map(\.id)))
                let prices = section.models.compactMap(\.info.pricing)
                let values = metric == .input ? prices.map(\.inputPerMillion) : prices.map(\.outputPerMillion)
                #expect(values == values.sorted { ascending ? $0 < $1 : $0 > $1 })
            }
        }
    }

    private func catalogWithAdditions() throws -> [ComparisonModel] {
        let snapshot = try LLMModelFeed.Snapshot(data: Data("""
        {
          "schemaVersion": 1, "revision": 1,
          "providers": {"glm.international": ["glm-shared"], "glm.china": ["glm-shared", "glm-local"]},
          "displayNames": {"glm.china": {"glm-local": "New regional model", "glm-shared": "Shared model"}}
        }
        """.utf8))
        return ComparisonModel.catalog(from: snapshot)
    }

    @Test
    func `Regional feed additions keep their names and unknown capabilities`() throws {
        let models = try catalogWithAdditions()
        let additions = models.filter(\.isAddition)
        #expect(additions.map(\.info.modelID).sorted() == ["glm-local", "glm-shared"])
        #expect(additions.first { $0.info.modelID == "glm-shared" }?.info.displayName == "Shared model")
        let local = try #require(additions.first { $0.info.modelID == "glm-local" })
        #expect(local.info.displayName == "New regional model")
        #expect(local.unlistedPrice == "Unknown")
        #expect(local.verifiedOn == nil)
        #expect(local.info.pricing == nil)
        #expect(local.info.contextWindow == nil)

        var query = ComparisonQuery()
        query.search = "regional"
        #expect(query.sections(in: models).flatMap(\.models).map(\.id) == [local.id])
        query.imagesOnly = true
        #expect(query.sections(in: models).isEmpty)
        query.imagesOnly = false
        query.freeOnly = true
        #expect(query.sections(in: models).isEmpty)
    }

    @Test
    func `Show only positive differences between published rates in the same currency`() {
        func model(_ price: LLMModelPricing?) -> ComparisonModel {
            let info = LLMModelInfo(modelID: "demo", displayName: "Demo", storageKey: "demo", pricing: price)
            return ComparisonModel(provider: "Test", catalogKey: "test", info: info, verifiedOn: LLMModelInfo.day(2026, 12, 19))
        }

        let first = model(LLMModelPricing(input: 0.75, output: 5))
        let second = model(LLMModelPricing(input: 1.50, output: 4))
        let otherCurrency = model(LLMModelPricing(input: 3, output: 15, currency: .cny))
        #expect(first.savingsPerMillion(comparedTo: second, rate: \.inputPerMillion) == 0.75)
        #expect(first.savingsPerMillion(comparedTo: second, rate: \.outputPerMillion) == nil)
        #expect(second.savingsPerMillion(comparedTo: first, rate: \.outputPerMillion) == 1)
        #expect(first.savingsPerMillion(comparedTo: first, rate: \.inputPerMillion) == nil)
        #expect(first.savingsPerMillion(comparedTo: otherCurrency, rate: \.inputPerMillion) == nil)
        #expect(first.savingsPerMillion(comparedTo: model(nil), rate: \.inputPerMillion) == nil)
    }

    @Test(arguments: [true, false])
    func `Context ignores currency and always puts unknown windows last`(ascending: Bool) throws {
        let models = try catalogWithAdditions()
        var query = ComparisonQuery()
        query.metric = .context
        query.ascending = ascending
        let sections = query.sections(in: models)
        #expect(sections.count == 1)
        let section = try #require(sections.first)
        #expect(section.currency == nil)
        let known = models.compactMap(\.info.contextWindow).sorted { ascending ? $0 < $1 : $0 > $1 }
        let expected = known.map(Optional.some) + Array(repeating: nil, count: models.count - known.count)
        #expect(section.models.map(\.info.contextWindow) == expected)
    }
}
