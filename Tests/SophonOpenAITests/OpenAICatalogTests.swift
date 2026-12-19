//
//  OpenAICatalogTests.swift
//  SophonOpenAITests
//
//  Locks the nine OpenAI-compatible catalogs: audit invariants, recommended
//  presets, free-tier membership where a provider has a permanent tier,
//  endpoint presets (URLs, wire format, structured-output mode, derived
//  defaults keys), and the regional splits.
//

import Foundation
import SophonCore
import SophonOpenAI
import SophonTestSupport
import Testing

struct OpenAICatalogTests {
    /// Exhaustive on purpose, with no `default`: a preset added to an enum stops
    /// this file from compiling until it is listed here, which is the moment to
    /// add it to `allStandardCases` and to the storage keys below.
    private static func isPreset(_ model: OpenAIModel) -> Bool {
        switch model {
        case .gpt63Astra, .gpt62Astra, .gpt62Sol, .gpt61Terra,
             .gpt6Astra, .gpt61Sol, .gpt6Sol, .gpt6Luna, .gpt56Sol,
             .gpt56Terra, .gpt56Luna, .gpt55, .gpt54, .gpt54Mini,
             .gpt54Nano, .gpt5, .gpt5Mini, .gpt5Nano, .gpt41,
             .gpt41Mini, .gpt41Nano, .gpt4o, .gpt4oMini:
            true
        case .custom:
            false
        }
    }

    private static func isPreset(_ model: GroqModel) -> Bool {
        switch model {
        case .gptOSS120B, .gptOSS20B, .llama3370BVersatile, .llama318BInstant:
            true
        case .custom:
            false
        }
    }

    private static func isPreset(_ model: MistralModel) -> Bool {
        switch model {
        case .mistral5Nano, .mistral5Flash, .mistralMedium, .mistralSmall, .mistralLarge,
             .ministral14B, .ministral8B, .ministral3B:
            true
        case .custom:
            false
        }
    }

    private static func isPreset(_ model: OpenRouterModel) -> Bool {
        switch model {
        case .auto, .freeRouter, .nemotron35LightningFree, .nexN25ProFree, .qwen38Free, .nemotron35SuperVLFree, .glm53Free:
            true
        case .custom:
            false
        }
    }

    private static func isPreset(_ model: DeepSeekModel) -> Bool {
        switch model {
        case .deepseekFlash, .deepseekV4Pro, .deepseekChat, .deepseekReasoner, .deepseekV4Flash:
            true
        case .custom:
            false
        }
    }

    private static func isPreset(_ model: QwenModel) -> Bool {
        switch model {
        case .qwen38Max, .qwen37Max, .qwen37Plus, .qwen35Plus, .qwenPlus,
             .qwen38Flash, .qwen37Flash, .qwen35Flash, .qwenFlash, .qwenTurbo, .qwen4Max, .qwen4_35BA3B:
            true
        case .custom:
            false
        }
    }

    private static func isPreset(_ model: GLMModel) -> Bool {
        switch model {
        case .glm53, .glm53Flash, .glm53FlashX, .glm52, .glm47,
             .glm47FlashX, .glm47Flash, .glm45Flash, .glm46V, .glm46VFlashX,
             .glm46VFlash, .glm54:
            true
        case .custom:
            false
        }
    }

    private static func isPreset(_ model: KimiModel) -> Bool {
        switch model {
        case .kimiK3, .kimiK26, .kimiK27Code, .kimiK27CodeHighSpeed, .kimiK31Pro, .kimiK31ProHighSpeed:
            true
        case .custom:
            false
        }
    }

    private static func isPreset(_ model: DoubaoModel) -> Bool {
        switch model {
        case .seed21Pro, .seed21Turbo, .seed21Lite, .seed22Turbo, .seedEvolving:
            true
        case .custom:
            false
        }
    }

    private static func audit<Model: LLMModelPreset>(_: Model.Type) -> [String] {
        LLMCatalogAudit.violations(in: Model.self) + LLMCatalogAudit.freeToPaidSuccessors(in: Model.self)
    }

    @Test
    func `Every catalog passes the audit`() {
        #expect(Self.audit(OpenAIModel.self) == [])
        #expect(Self.audit(GroqModel.self) == [])
        #expect(Self.audit(MistralModel.self) == [])
        #expect(Self.audit(OpenRouterModel.self) == [])
        #expect(Self.audit(DeepSeekModel.self) == [])
        #expect(Self.audit(QwenModel.self) == [])
        #expect(Self.audit(GLMModel.self) == [])
        #expect(Self.audit(KimiModel.self) == [])
        #expect(Self.audit(DoubaoModel.self) == [])
    }

    /// Consumer apps persist these. A key may join the end of a list; none
    /// may change or leave. Where a new preset sits higher in the picker than
    /// its key in the list (OpenAI's), the comparison ignores order.
    @Test
    func `Storage keys are append-only`() {
        let openAIKeys = [
            "gpt6Astra", "gpt6Sol", "gpt6Luna", "gpt56Sol", "gpt56Terra",
            "gpt56Luna", "gpt55", "gpt54", "gpt54Mini", "gpt54Nano",
            "gpt5", "gpt5Mini", "gpt5Nano", "gpt41", "gpt41Mini",
            "gpt41Nano", "gpt4o", "gpt4oMini", "gpt61Sol",
            "gpt61Terra", "gpt62Sol", "gpt62Astra", "gpt63Astra",
        ]
        #expect(OpenAIModel.allStandardCases.map(\.storageKey).sorted() == openAIKeys.sorted())
        #expect(OpenAIModel.allStandardCases.count == openAIKeys.count)
        #expect(GroqModel.allStandardCases.map(\.storageKey) == [
            "gptOSS120B", "gptOSS20B", "llama3370BVersatile", "llama318BInstant",
        ])
        let mistralKeys = [
            "mistralMedium", "mistralSmall", "mistralLarge", "ministral14B", "ministral8B",
            "ministral3B", "mistral5Nano", "mistral5Flash",
        ]
        #expect(MistralModel.allStandardCases.map(\.storageKey).sorted() == mistralKeys.sorted())
        let openRouterKeys = [
            "auto", "freeRouter", "nemotron35LightningFree", "nexN25ProFree", "qwen38Free", "nemotron35SuperVLFree", "glm53Free",
        ]
        #expect(OpenRouterModel.allStandardCases.map(\.storageKey).sorted() == openRouterKeys.sorted())
        #expect(DeepSeekModel.allStandardCases.map(\.storageKey) == [
            "deepseekFlash", "deepseekV4Pro", "deepseekChat", "deepseekReasoner", "deepseekV4Flash",
        ])
        let qwenKeys = [
            "qwen38Max", "qwen37Max", "qwen37Plus", "qwen35Plus", "qwenPlus",
            "qwen38Flash", "qwen37Flash", "qwen35Flash", "qwenFlash", "qwenTurbo", "qwen4Max", "qwen4_35BA3B",
        ]
        #expect(QwenModel.allStandardCases.map(\.storageKey).sorted() == qwenKeys.sorted())
        let glmKeys = [
            "glm53", "glm53Flash", "glm53FlashX", "glm52", "glm47",
            "glm47FlashX", "glm47Flash", "glm45Flash", "glm46V", "glm46VFlashX",
            "glm46VFlash", "glm54",
        ]
        #expect(GLMModel.allStandardCases.map(\.storageKey).sorted() == glmKeys.sorted())
        let kimiKeys = [
            "kimiK3", "kimiK26", "kimiK27Code", "kimiK27CodeHighSpeed", "kimiK31Pro", "kimiK31ProHighSpeed",
        ]
        #expect(KimiModel.allStandardCases.map(\.storageKey).sorted() == kimiKeys.sorted())
        let doubaoKeys = [
            "seed21Pro", "seed21Turbo", "seed21Lite", "seed22Turbo", "seedEvolving",
        ]
        #expect(DoubaoModel.allStandardCases.map(\.storageKey).sorted() == doubaoKeys.sorted())
    }

    @Test
    func `Every preset is listed, and a custom ID is not one`() {
        #expect(OpenAIModel.allStandardCases.allSatisfy(Self.isPreset) && !Self.isPreset(OpenAIModel.custom("x")))
        #expect(GroqModel.allStandardCases.allSatisfy(Self.isPreset) && !Self.isPreset(GroqModel.custom("x")))
        #expect(MistralModel.allStandardCases.allSatisfy(Self.isPreset) && !Self.isPreset(MistralModel.custom("x")))
        #expect(OpenRouterModel.allStandardCases.allSatisfy(Self.isPreset) && !Self.isPreset(OpenRouterModel.custom("x")))
        #expect(DeepSeekModel.allStandardCases.allSatisfy(Self.isPreset) && !Self.isPreset(DeepSeekModel.custom("x")))
        #expect(QwenModel.allStandardCases.allSatisfy(Self.isPreset) && !Self.isPreset(QwenModel.custom("x")))
        #expect(GLMModel.allStandardCases.allSatisfy(Self.isPreset) && !Self.isPreset(GLMModel.custom("x")))
        #expect(KimiModel.allStandardCases.allSatisfy(Self.isPreset) && !Self.isPreset(KimiModel.custom("x")))
        #expect(DoubaoModel.allStandardCases.allSatisfy(Self.isPreset) && !Self.isPreset(DoubaoModel.custom("x")))
    }

    @Test
    func `Providers with a permanent free tier recommend free models`() {
        #expect(GroqModel.freeAccess.isPermanent)
        #expect(GroqModel.recommendedDefault.hasFreeTier)
        #expect(GroqModel.recommendedFallback.hasFreeTier)
        #expect(GLMModel.freeAccess.isPermanent)
        #expect(GLMModel.recommendedDefault.hasFreeTier)
        #expect(GLMModel.recommendedFallback.hasFreeTier)
        #expect(OpenRouterModel.recommendedDefault.hasFreeTier)
        #expect(OpenRouterModel.recommendedDefault == .nemotron35SuperVLFree)
        #expect(OpenRouterModel.recommendedDefault.info.supportsImageInput)
        #expect(!OpenRouterModel.auto.hasFreeTier)
    }

    @Test
    func `Paid providers declare their free access honestly`() {
        #expect(OpenAIModel.freeAccess == .none)
        #expect(OpenAIModel.currentFreeTier.isEmpty)
        #expect(MistralModel.freeAccess == .none)
        #expect(MistralModel.currentFreeTier.isEmpty)
        #expect(DeepSeekModel.freeAccess == .none)
        if case .newUserQuota = QwenModel.freeAccess {} else { Issue.record("Qwen should be a new-user quota") }
        if case .newUserQuota = DoubaoModel.freeAccess {} else { Issue.record("Doubao should be a new-user quota") }
        #expect(KimiModel.freeAccess == .none)
    }

    @Test
    func `Each catalog records its last verification date`() {
        let december17 = [
            OpenAIModel.verifiedOn, OpenRouterModel.verifiedOn, DeepSeekModel.verifiedOn,
            GLMModel.verifiedOn, KimiModel.verifiedOn, DoubaoModel.verifiedOn,
        ]
        let december19 = [GroqModel.verifiedOn, MistralModel.verifiedOn, QwenModel.verifiedOn]
        #expect(december17.allSatisfy { $0 == LLMModelInfo.day(2026, 12, 17) })
        #expect(december19.allSatisfy { $0 == LLMModelInfo.day(2026, 12, 19) })
    }

    @Test
    func `OpenAI presets carry lifecycle, successors, and sampling flags`() {
        #expect(OpenAIModel.recommendedDefault == .gpt6Luna)
        #expect(OpenAIModel.recommendedFallback == .gpt56Luna)
        #expect(OpenAIModel.gpt61Sol.modelID == "gpt-6.1-sol")
        #expect(OpenAIModel.gpt61Sol.info.pricing == LLMModelPricing(input: 2.00, output: 10.00))
        #expect(OpenAIModel.gpt61Sol.info.contextWindow == 1_050_000)
        #expect(OpenAIModel.gpt61Sol.info.releaseDate == LLMModelInfo.day(2026, 9, 29))
        #expect(!OpenAIModel.gpt61Sol.info.supportsTemperature)
        #expect(OpenAIModel.gpt56Sol.info.pricing == LLMModelPricing(input: 5.00, output: 30.00))
        for preset in [OpenAIModel.gpt4o, .gpt4oMini, .gpt41, .gpt41Mini] {
            #expect(preset.info.lifecycle == .deprecated(shutdown: LLMModelInfo.day(2027, 1, 14)))
            #expect(preset.successor == .gpt6Luna)
            #expect(!OpenAIModel.current.contains(preset))
        }
        #expect(OpenAIModel.gpt54Nano.info.lifecycle == .deprecated(shutdown: LLMModelInfo.day(2027, 4, 1)))
        #expect(OpenAIModel.gpt54Nano.successor == .gpt6Luna)
        #expect(!OpenAIModel.current.contains(.gpt54Nano))
        for preset in [OpenAIModel.gpt5, .gpt5Mini, .gpt5Nano] {
            #expect(preset.info.lifecycle == .retired(LLMModelInfo.day(2026, 12, 11)))
            #expect(!OpenAIModel.current.contains(preset))
        }
        #expect(OpenAIModel.gpt5.successor == .gpt62Sol)
        #expect(OpenAIModel.gpt5Mini.successor == .gpt61Terra)
        #expect(OpenAIModel.gpt5Nano.successor == .gpt6Luna)
        #expect(OpenAIModel.current(minimumGeneration: 5.6) == [
            .gpt63Astra, .gpt62Astra, .gpt62Sol, .gpt61Terra, .gpt6Astra, .gpt61Sol, .gpt6Sol, .gpt6Luna, .gpt56Sol, .gpt56Terra, .gpt56Luna,
        ])
        #expect(OpenAIModel.gpt41Nano.info.lifecycle == .retired(LLMModelInfo.day(2026, 10, 23)))
        #expect(OpenAIModel.gpt41Nano.successor == .gpt56Luna)
        #expect(!OpenAIModel.current.contains(.gpt41Nano))
        #expect(OpenAIModel.gpt55.info.contextWindow == 1_050_000)
        #expect(!OpenAIModel.gpt56Luna.info.supportsTemperature)
        #expect(OpenAIModel.gpt41.info.supportsTemperature)
        #expect(OpenAIModel.gpt6Astra.modelID == "gpt-6-astra")
    }

    @Test
    func `GPT 6 updates have standard prices and a million token window`() {
        let cases: [(OpenAIModel, String, Double, Double)] = [
            (.gpt63Astra, "gpt-6.3-astra", 8, 40),
            (.gpt62Astra, "gpt-6.2-astra", 8, 40),
            (.gpt62Sol, "gpt-6.2-sol", 2, 10),
            (.gpt61Terra, "gpt-6.1-terra", 1, 5),
        ]
        for (preset, id, input, output) in cases {
            #expect(preset.modelID == id)
            #expect(preset.info.pricing == LLMModelPricing(input: input, output: output))
            #expect(preset.info.contextWindow == 1_050_000)
            #expect(preset.info.supportsImageInput)
            #expect(!preset.info.supportsTemperature)
        }
    }

    @Test
    func `Retired and deprecated presets walk to documented replacements`() {
        #expect(GroqModel.current == [.gptOSS120B, .gptOSS20B], "Groq shut the Llama pair for free and developer keys on 2026-08-16")
        #expect(GroqModel.llama3370BVersatile.successor == .gptOSS120B)
        #expect(GroqModel.llama318BInstant.successor == .gptOSS20B)
        #expect(QwenModel.qwenTurbo.info.lifecycle == .retired(LLMModelInfo.day(2026, 10, 10)))
        #expect(QwenModel.qwenTurbo.successor == .qwen37Flash, "Alibaba points to the Qwen3.6/3.7 series")
        #expect(QwenModel.recommendedDefault == .qwen4_35BA3B)
        #expect(QwenModel.recommendedFallback == .qwen38Flash, "qwen-flash is on Alibaba's legacy list")
        #expect(!QwenModel.current.contains(.qwenTurbo))
        #expect(QwenModel.qwen35Plus.info.lifecycle == .deprecated(shutdown: LLMModelInfo.day(2027, 1, 19)))
        #expect(QwenModel.qwenFlash.info.lifecycle == .deprecated(shutdown: LLMModelInfo.day(2027, 3, 1)))
        #expect(QwenModel.qwen35Plus.successor == .qwen38Flash)
        #expect(QwenModel.qwenPlus.successor == .qwen37Plus)
        #expect(QwenModel.qwenFlash.successor == .qwen38Flash)
        #expect(QwenModel.recommendedDefault.info.supportsImageInput)
        #expect(KimiModel.recommendedDefault == .kimiK31Pro)
        #expect(KimiModel.recommendedFallback == .kimiK3)
        #expect(KimiModel.kimiK26.successor == .kimiK31Pro)
        #expect(!KimiModel.current.contains(.kimiK27Code))
        #expect(GLMModel.glm54.info.supportsImageInput)
        #expect(GLMModel.glm45Flash.successor == .glm47Flash)
        #expect(!GLMModel.current.contains(.glm45Flash))
        #expect(GLMModel.recommendedFallback == .glm46VFlash)
    }

    @Test
    func `Mistral 5 previews are paid multimodal presets with versioned IDs`() {
        let cases: [(MistralModel, String, Double, Double)] = [
            (.mistral5Nano, "mistral-5-0-nano", 0.105, 0.30),
            (.mistral5Flash, "mistral-5-0-flash", 0.21, 0.60),
        ]
        #expect(MistralModel.recommendedDefault == .mistralSmall)
        #expect(MistralModel.recommendedFallback == .ministral8B)
        #expect(MistralModel.current(minimumGeneration: 5) == [.mistral5Nano, .mistral5Flash])
        for (preset, id, input, output) in cases {
            let info = preset.info
            #expect(info.modelID == id)
            #expect(info.tier == .paid)
            #expect(info.generation == 5.0)
            #expect(info.releaseDate == LLMModelInfo.day(2026, 12, 17))
            #expect(info.pricing == LLMModelPricing(input: input, output: output))
            #expect(info.contextWindow == 1_000_000)
            #expect(info.supportsImageInput)
            #expect(info.supportsTemperature)
        }
    }

    @Test
    func `Image input and roster facts follow the provider pages`() {
        #expect(MistralModel.mistralSmall.info.supportsImageInput, "Small 4 is multimodal")
        #expect(MistralModel.mistralMedium.successor == .mistralLarge)
        #expect(MistralModel.mistralLarge.modelID == "mistral-large-4-0")
        #expect(MistralModel.mistralLarge.info.contextWindow == 1_000_000)
        #expect(MistralModel.current.allSatisfy { $0.info.pricing != nil })
        for preset in [MistralModel.mistralSmall, .ministral14B, .ministral8B, .ministral3B] {
            #expect(preset.info.contextWindow == 262_144)
        }
        #expect(GroqModel.gptOSS120B.info.pricing == LLMModelPricing(input: 0.33, output: 0.71))
        #expect(GroqModel.gptOSS20B.info.pricing == LLMModelPricing(input: 0.17, output: 0.36))
        #expect(KimiModel.currentWithImageInput == KimiModel.current, "every Kimi model takes images")
        #expect(QwenModel.currentWithImageInput.contains(.qwen37Flash))
        #expect(!QwenModel.currentWithImageInput.contains(.qwenFlash), "the qwen-flash alias pins a text-only 2025 snapshot")
        #expect(!QwenModel.currentWithImageInput.contains(.qwen37Max))
        #expect(QwenModel.recommendedFallback.info.supportsImageInput, "the fallback takes images, unlike qwen-flash")
        #expect(DoubaoModel.seed21Pro.modelID == "doubao-seed-2-1-pro-260915", "Ark accepts dated, hyphenated IDs")
        #expect(DoubaoModel.recommendedDefault == .seed21Lite)
        #expect(DoubaoModel.recommendedFallback == .seed22Turbo)
        #expect(!DoubaoModel.seed22Turbo.info.supportsTemperature)
        #expect(DoubaoModel.seed22Turbo.modelID == "doubao-seed-2-2-turbo-261215")
        #expect(OpenRouterModel.freeRouter.hasFreeTier)
        #expect(OpenRouterModel.qwen38Free.modelID == "qwen/qwen3.8-27b:free", "the ID stays, so a stored selection still resolves")
        #expect(OpenRouterModel.qwen38Free.displayName == "Qwen 3.8 27B")
        #expect(OpenRouterModel.recommendedFallback == .auto)
    }

    /// The default endpoint is international (Singapore, billed in USD), so
    /// every price is the international site's base tier in USD.
    @Test
    func `Qwen prices are the international list in USD`() {
        let currencies = Set(QwenModel.allStandardCases.compactMap(\.info.pricing?.currency))
        #expect(currencies == [.usd])
        #expect(QwenModel.allStandardCases.allSatisfy { $0.info.pricing != nil })
        #expect(QwenModel.qwen37Flash.info.pricing == LLMModelPricing(input: 0.03, output: 0.13))
        #expect(QwenModel.qwen38Flash.info.pricing == LLMModelPricing(input: 0.15, output: 0.47))
        #expect(QwenModel.qwen38Max.info.pricing == LLMModelPricing(input: 2, output: 6))
    }

    /// Moonshot fixes sampling on every model and answers any other
    /// temperature with an error, so none is ever sent.
    @Test
    func `Kimi presets never send a temperature`() {
        let fixedSampling = KimiModel.allStandardCases.allSatisfy { !$0.info.supportsTemperature }
        #expect(fixedSampling)
    }

    @Test
    func `DeepSeek retired aliases resolve to current models`() {
        #expect(DeepSeekModel.deepseekChat.successor == .deepseekFlash)
        #expect(DeepSeekModel.deepseekReasoner.successor == .deepseekV4Pro)
        #expect(DeepSeekModel.deepseekV4Flash.successor == .deepseekFlash)
        #expect(DeepSeekModel.current == [.deepseekFlash, .deepseekV4Pro])
        #expect(DeepSeekModel.currentWithImageInput == [.deepseekFlash])
        #expect(DeepSeekModel.current.allSatisfy { !$0.info.supportsTemperature })
    }

    /// Base URL, wire format, structured-output mode, and token field of all
    /// twelve endpoints. Kimi and the Qwen 3.7+ series accept `json_schema`,
    /// but neither endpoint switches until a live run confirms it.
    @Test(arguments: [
        ("OpenAI", "https://api.openai.com/v1", "responses", "jsonSchema", "maxCompletionTokens"),
        ("Groq", "https://api.groq.com/openai/v1", "chatCompletions", "jsonSchema", "maxTokens"),
        ("Mistral", "https://api.mistral.ai/v1", "chatCompletions", "jsonSchema", "maxTokens"),
        ("OpenRouter", "https://openrouter.ai/api/v1", "chatCompletions", "jsonObject", "maxTokens"),
        ("DeepSeek", "https://api.deepseek.com", "chatCompletions", "jsonObject", "maxTokens"),
        ("Qwen international", "https://dashscope-intl.aliyuncs.com/compatible-mode/v1", "chatCompletions", "jsonObject", "maxTokens"),
        ("Qwen china", "https://dashscope.aliyuncs.com/compatible-mode/v1", "chatCompletions", "jsonObject", "maxTokens"),
        ("GLM international", "https://api.z.ai/api/paas/v4", "chatCompletions", "jsonObject", "maxTokens"),
        ("GLM china", "https://open.bigmodel.cn/api/paas/v4", "chatCompletions", "jsonObject", "maxTokens"),
        ("Kimi international", "https://api.moonshot.ai/v1", "chatCompletions", "jsonObject", "maxTokens"),
        ("Kimi china", "https://api.moonshot.cn/v1", "chatCompletions", "jsonObject", "maxTokens"),
        ("Doubao", "https://ark.cn-beijing.volces.com/api/v3", "chatCompletions", "jsonSchema", "maxTokens"),
    ])
    func `Endpoint presets carry the verified base URLs and dialects`(name: String, baseURL: String, wire: String, mode: String, tokenField: String) throws {
        let endpoint = try #require(Self.endpoints[name])
        #expect(endpoint.baseURL.absoluteString == baseURL)
        #expect(String(describing: endpoint.wireFormat) == wire)
        #expect(String(describing: endpoint.structuredOutputMode) == mode)
        #expect(String(describing: endpoint.maxTokensField) == tokenField)
        #expect(endpoint.keyHintURL?.scheme == "https")
        #expect(endpoint.authorizationHeaderField == "Authorization")
        #expect(endpoint.authorizationValuePrefix == "Bearer ")
    }

    private static let endpoints: [String: OpenAIEndpoint] = [
        "OpenAI": OpenAIModel.defaultEndpoint,
        "Groq": GroqModel.defaultEndpoint,
        "Mistral": MistralModel.defaultEndpoint,
        "OpenRouter": OpenRouterModel.defaultEndpoint,
        "DeepSeek": DeepSeekModel.defaultEndpoint,
        "Qwen international": QwenModel.endpoint(region: .international),
        "Qwen china": QwenModel.endpoint(region: .china),
        "GLM international": GLMModel.endpoint(region: .international),
        "GLM china": GLMModel.endpoint(region: .china),
        "Kimi international": KimiModel.endpoint(region: .international),
        "Kimi china": KimiModel.endpoint(region: .china),
        "Doubao": DoubaoModel.defaultEndpoint,
    ]

    @Test
    func `A path joins the base URL, whatever it ends in`() throws {
        #expect(GroqModel.defaultEndpoint.url(path: "chat/completions").absoluteString == "https://api.groq.com/openai/v1/chat/completions")
        let slashed = try OpenAIEndpoint(displayName: "Local", keyPrefix: "local", baseURL: #require(URL(string: "http://localhost:11434/v1/")))
        #expect(slashed.url(path: "models").absoluteString == "http://localhost:11434/v1/models")
        #expect(slashed.structuredOutputMode == .jsonObject, "a custom endpoint starts on the mode every provider honors")
        #expect(slashed.freeAccess == .none)
        #expect(slashed.keyHintURL == nil)
    }

    /// The two regions of a provider differ in host and key console, and in
    /// nothing a stored selection depends on.
    @Test
    func `Regional providers split China and international endpoints`() {
        func check<Model: OpenAIRegionalModel>(_: Model.Type) {
            let china = Model.endpoint(region: .china)
            let international = Model.endpoint(region: .international)
            #expect(Model.defaultEndpoint == international)
            #expect(china.keyPrefix == international.keyPrefix, "a stored selection survives a region switch")
            #expect(china.displayName == international.displayName)
            #expect(china.wireFormat == international.wireFormat)
            #expect(china.structuredOutputMode == international.structuredOutputMode)
            #expect(china.maxTokensField == international.maxTokensField)
            #expect(china.baseURL != international.baseURL)
            #expect(china.keyHintURL != international.keyHintURL)
            #expect(china.keyHintURL?.scheme == "https" && international.keyHintURL?.scheme == "https")
        }
        check(QwenModel.self)
        check(GLMModel.self)
        check(KimiModel.self)
        #expect(OpenAIEndpointRegion.allCases == [.international, .china])
    }

    @Test
    func `An endpoint states its own free access where a region's terms differ`() {
        #expect(KimiModel.endpoint(region: .international).freeAccess == .none, "no signup credit on the international platform")
        #expect(KimiModel.endpoint(region: .china).freeAccess == KimiModel.freeAccess)
        #expect(KimiModel.endpoint(region: .china).keyHintURL?.host() == "platform.kimi.com")
        #expect(QwenModel.endpoint(region: .china).freeAccess == QwenModel.freeAccess)
        #expect(QwenModel.endpoint(region: .international).freeAccess == QwenModel.freeAccess)
        #expect(GLMModel.endpoint(region: .china).freeAccess == GLMModel.freeAccess)
        #expect(GroqModel.defaultEndpoint.freeAccess == GroqModel.freeAccess)
    }

    @Test
    func `OpenRouter's routers and roster`() {
        #expect(!OpenRouterModel.auto.info.supportsTemperature)
        #expect(!OpenRouterModel.freeRouter.info.supportsTemperature)
        #expect(OpenRouterModel.freeRouter.info.supportsImageInput, "the free router picks a model that supports what the request needs")
        #expect(OpenRouterModel.auto.info.contextWindow == 2_000_000)
        #expect(OpenRouterModel.nexN25ProFree.info.lifecycle == .retired(nil), "gone from the listing by 2026-09-28")
        #expect(OpenRouterModel.nexN25ProFree.successor == .freeRouter)
        #expect(OpenRouterModel.qwen38Free.info.lifecycle == .retired(nil), "gone from the listing by 2026-10-10")
        #expect(OpenRouterModel.qwen38Free.successor == .freeRouter)
        #expect(OpenRouterModel.current == [.auto, .freeRouter, .nemotron35LightningFree, .nemotron35SuperVLFree, .glm53Free])
        #expect(OpenRouterModel.currentFreeTier == [.freeRouter, .nemotron35LightningFree, .nemotron35SuperVLFree, .glm53Free])
        #expect(OpenRouterModel.freeAccess.isPermanent)
    }

    @Test
    func `Current Qwen and GLM presets carry their context windows`() {
        #expect(QwenModel.current.allSatisfy { $0.info.contextWindow == 1_000_000 })
        #expect(GLMModel.glm52.info.contextWindow == 1_000_000)
        #expect(GLMModel.glm47.info.contextWindow == 200_000)
        #expect(GLMModel.glm46VFlash.info.contextWindow == 128_000)
        #expect(GLMModel.current.allSatisfy { $0.info.contextWindow != nil })
    }

    @Test
    func `Display names carry no lifecycle or tier suffix`() {
        let names = GroqModel.allStandardCases.map(\.displayName) + GLMModel.allStandardCases.map(\.displayName)
            + DeepSeekModel.allStandardCases.map(\.displayName) + OpenRouterModel.allStandardCases.map(\.displayName)
        #expect(names.allSatisfy { !$0.contains("(free)") && !$0.contains("(retired)") }, "lifecycle and tier come from info, not from the name")
    }

    @Test
    func `Defaults keys derive from the endpoint key prefix unless overridden`() {
        let derived = DeepSeekClientConfiguration(keychainAccount: "com.sophon.tests.deepSeek", defaults: LLMTestSupport.makeDefaults())
        #expect(derived.enabledDefaultsKey == "ai.deepSeekEnabled")
        #expect(derived.modelDefaultsKey == "ai.deepSeekModel")
        #expect(derived.customModelDefaultsKey == "ai.deepSeekCustomModel")
        #expect(derived.defaultModel == .deepseekFlash)
        #expect(derived.availableModels == DeepSeekModel.current)

        let overridden = OpenAIClientConfiguration(keychainAccount: "com.sophon.tests.openAI", modelDefaultsKey: "custom.model", defaults: LLMTestSupport.makeDefaults())
        #expect(overridden.enabledDefaultsKey == "ai.openAIEnabled")
        #expect(overridden.modelDefaultsKey == "custom.model")
    }

    @Test
    func `Key prefixes are unique per provider and every catalog carries a key hint`() {
        let endpoints: [OpenAIEndpoint] = [
            OpenAIModel.defaultEndpoint, GroqModel.defaultEndpoint, MistralModel.defaultEndpoint, OpenRouterModel.defaultEndpoint,
            DeepSeekModel.defaultEndpoint, QwenModel.defaultEndpoint, GLMModel.defaultEndpoint, KimiModel.defaultEndpoint, DoubaoModel.defaultEndpoint,
        ]
        let prefixes = endpoints.map(\.keyPrefix)
        #expect(Set(prefixes).count == prefixes.count, "a duplicated keyPrefix would share another provider's selection: \(prefixes)")
        #expect(endpoints.allSatisfy { $0.keyHintURL != nil })

        #expect(OpenAIModel.keyHintURL == OpenAIModel.defaultEndpoint.keyHintURL)
        #expect(QwenModel.keyHintURL != nil)
        #expect(DoubaoModel.keyHintURL != nil)
    }
}

/// Compares the catalog with today's date, so it runs only where that is
/// wanted: `make catalog-check` and the scheduled workflow set the variable.
/// What needs an edit fails the run; what is merely coming is a warning.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SOPHON_CATALOG_CLOCK"] == "1"))
struct OpenAICatalogStalenessTests {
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
    func `The nine OpenAI-compatible catalogs are fresh today`() {
        check(OpenAIModel.self, named: "OpenAI")
        check(GroqModel.self, named: "Groq")
        check(MistralModel.self, named: "Mistral")
        check(OpenRouterModel.self, named: "OpenRouter")
        check(DeepSeekModel.self, named: "DeepSeek")
        check(QwenModel.self, named: "Qwen")
        check(GLMModel.self, named: "GLM")
        check(KimiModel.self, named: "Kimi")
        check(DoubaoModel.self, named: "Doubao")
    }
}
