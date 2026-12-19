//
//  LLMSupportedProviderTests.swift
//  SophonOpenAITests
//

import Foundation
import SophonGemini
import SophonOpenAI
import Testing

struct LLMSupportedProviderTests {
    private static let mixedFeed = """
    {
      "schemaVersion": 1, "revision": 1,
      "providers": {
        "gemini": ["gemini-3.8-flash", "gemini-2.5-pro", "gemini-new", "models/gemini-other", "gemini-wrong:generateContent", "gpt-new"],
        "openAI": ["gpt-new", "gpt-5", "gpt-4o", "openai/gpt-other", "gpt-oss-other", "gemini-new"],
        "groq": ["openai/gpt-oss-new", "openai/gpt-oss-", "openai/gpt-oss-other:free", "openai/gpt-oss-other/extra", "openai/gpt-other", "qwen/qwen-other", "gpt-new"],
        "deepSeek": ["deepseek-flash", "deepseek-chat", "deepseek-new", "gpt-new", "deepseek-", "deepseek-ai/chat"],
        "glm.china": ["glm-4.5-flash", "glm-new-cn", "kimi-injected"],
        "glm.international": ["glm-new-global"],
        "kimi.china": ["kimi-k2.6", "kimi-new-cn"],
        "kimi.international": ["kimi-new-global"],
        "qwen.china": ["qwen-new"],
        "openRouter": ["z-ai/glm-new"],
        "doubao": ["doubao-new", "ep-private", "doubao-injected/model", "doubao-", "deepseek-other"],
        "other": ["deepseek-other"]
      }
    }
    """

    @Test
    func `Only supported providers and regions are available for app imports`() {
        let keys = ["gemini", "openAI", "groq", "deepSeek", "glm.china", "glm.international", "kimi.china", "kimi.international", "doubao"]
        #expect(LLMSupportedProvider.allCases.map(\.rawValue) == keys)
        #expect(DeepSeekModel.isSupported && GLMModel.isSupported && KimiModel.isSupported)
        #expect(GeminiModel.isSupported && OpenAIModel.isSupported && GroqModel.isSupported && DoubaoModel.isSupported)
        #expect(!QwenModel.isSupported && !MistralModel.isSupported && !OpenRouterModel.isSupported)
        #expect(LLMSupportedProvider.gemini.endpoint == nil)
        #expect(LLMSupportedProvider.openAI.endpoint == OpenAIModel.defaultEndpoint)
        #expect(LLMSupportedProvider.groq.endpoint == GroqModel.defaultEndpoint)
        #expect(LLMSupportedProvider.doubao.endpoint == DoubaoModel.defaultEndpoint)
        #expect(LLMSupportedProvider.deepSeek.endpoint == DeepSeekModel.defaultEndpoint)
        #expect(LLMSupportedProvider.glmChina.endpoint == GLMModel.endpoint(region: .china))
        #expect(LLMSupportedProvider.glmInternational.endpoint == GLMModel.endpoint(region: .international))
        #expect(LLMSupportedProvider.kimiChina.endpoint == KimiModel.endpoint(region: .china))
        #expect(LLMSupportedProvider.kimiInternational.endpoint == KimiModel.endpoint(region: .international))
    }

    @Test
    func `An older all-provider snapshot cannot add unsupported providers or use a different catalog under a supported key`() throws {
        let snapshot = try LLMModelFeed.Snapshot(data: Data(Self.mixedFeed.utf8))
        #expect(snapshot.additions(for: QwenModel.self, provider: "qwen.china").isEmpty)
        #expect(snapshot.additions(for: DoubaoModel.self, provider: "gemini").isEmpty)
        #expect(snapshot.additions(for: GeminiModel.self, provider: "openAI").isEmpty)
        #expect(snapshot.additions(for: OpenAIModel.self, provider: "groq").isEmpty)
        #expect(snapshot.additions(for: GroqModel.self, provider: "doubao").isEmpty)
        #expect(snapshot.additions(for: OpenRouterModel.self, provider: "openRouter").isEmpty)
        #expect(snapshot.additions(for: DeepSeekModel.self, provider: "other").isEmpty)
        #expect(snapshot.additions(for: QwenModel.self, provider: "deepSeek").isEmpty)
        #expect(snapshot.additions(for: KimiModel.self, provider: "glm.china").isEmpty)
        #expect(LLMSupportedProvider.glmChina.models(for: KimiModel.self, from: snapshot).isEmpty)
        #expect(LLMSupportedProvider.deepSeek.models(for: OpenAIModel.self).isEmpty)
    }

    @Test
    func `Imports preserve current presets and add only new IDs from the matching provider and region`() throws {
        let snapshot = try LLMModelFeed.Snapshot(data: Data(Self.mixedFeed.utf8))
        func check(_ provider: LLMSupportedProvider, _ type: (some LLMModelPreset).Type, _ newID: String) {
            let expected = type.current + [.custom(newID)]
            #expect(provider.models(for: type) == type.current)
            #expect(provider.models(for: type, from: snapshot) == expected)
            #expect(provider.models(from: snapshot) == expected.map(\.info))
            #expect(snapshot.additions(for: type, provider: provider.rawValue) == [.custom(newID)])
        }
        check(.gemini, GeminiModel.self, "gemini-new")
        check(.openAI, OpenAIModel.self, "gpt-new")
        check(.groq, GroqModel.self, "openai/gpt-oss-new")
        check(.doubao, DoubaoModel.self, "doubao-new")
        check(.deepSeek, DeepSeekModel.self, "deepseek-new")
        check(.glmChina, GLMModel.self, "glm-new-cn")
        check(.glmInternational, GLMModel.self, "glm-new-global")
        check(.kimiChina, KimiModel.self, "kimi-new-cn")
        check(.kimiInternational, KimiModel.self, "kimi-new-global")
    }

    @Test
    func `Feed names only label eligible new IDs and leave typed selections unchanged`() throws {
        let snapshot = try LLMModelFeed.Snapshot(data: Data("""
        {
          "schemaVersion": 1, "revision": 2,
          "providers": {"gemini": ["gemini-helium", "gemini-2.5-pro", "gpt-wrong", "gemini-new", "gemini-unnamed"]},
          "displayNames": {"gemini": {
            "gemini-helium": "Override", "gemini-2.5-pro": "Retired", "gpt-wrong": "Wrong provider", "gemini-new": "Gemini New"
          }}
        }
        """.utf8))
        let provider = LLMSupportedProvider.gemini
        let models = provider.models(from: snapshot)
        #expect(provider.models(for: GeminiModel.self, from: snapshot) == GeminiModel.current + [.custom("gemini-new"), .custom("gemini-unnamed")])
        #expect(models.dropLast(2) == GeminiModel.current.map(\.info)[...])
        let added = try #require(models.first { $0.modelID == "gemini-new" })
        #expect(added.displayName == "Gemini New")
        #expect(added.storageKey == "custom")
        #expect(!added.supportsTemperature)
        #expect(added.pricing == nil)
        #expect(models.last == LLMModelInfo.custom("gemini-unnamed"))
    }

    @Test
    func `The same ID can have different names in each region`() throws {
        let snapshot = try LLMModelFeed.Snapshot(data: Data("""
        {
          "schemaVersion": 1, "revision": 2,
          "providers": {"glm.china": ["glm-new"], "glm.international": ["glm-new"]},
          "displayNames": {"glm.china": {"glm-new": "新模型"}, "glm.international": {"glm-new": "New Model"}}
        }
        """.utf8))
        #expect(LLMSupportedProvider.glmChina.models(from: snapshot).last?.displayName == "新模型")
        #expect(LLMSupportedProvider.glmInternational.models(from: snapshot).last?.displayName == "New Model")
    }

    #if os(macOS)
        @Test
        func `The distributed JSON contains only importable providers and models`() throws {
            // A reader predating display names must still decode the entire ID list.
            struct LegacyFile: Decodable {
                let schemaVersion: Int
                let revision: Int
                let providers: [String: [String]]
            }
            let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            let data = try Data(contentsOf: root.appending(path: "Catalog/models.json"))
            let file = try JSONDecoder().decode(LegacyFile.self, from: data)
            let snapshot = try LLMModelFeed.Snapshot(data: data)
            #expect(file.schemaVersion == 1)
            #expect(file.revision == snapshot.revision)
            #expect(Set(file.providers.keys) == Set(LLMSupportedProvider.allCases.map(\.rawValue)))
            for provider in LLMSupportedProvider.allCases {
                let listed = try #require(file.providers[provider.rawValue])
                #expect(Set(listed) == Set(provider.models(from: snapshot).map(\.modelID)))
                let names = try #require(snapshot.displayNames[provider.rawValue])
                for model in provider.models() {
                    #expect(names[model.modelID] == model.displayName, "\(provider.rawValue) / \(model.modelID)")
                }
            }
        }
    #endif
}
