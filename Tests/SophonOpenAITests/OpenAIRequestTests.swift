//
//  OpenAIRequestTests.swift
//  SophonOpenAITests
//
//  Request building for both wire formats and both structured-output modes:
//  headers (key never in the URL), body shape, media-before-text ordering,
//  temperature gating by model, system-message hoisting, text-only system and
//  assistant turns (`output_text` on the Responses API), and attribution
//  headers.
//

import Foundation
import SophonCore
import SophonOpenAI
import SophonTestSupport
import Testing

@MainActor
struct OpenAIRequestTests {
    private let schema = LLMSchema.object(properties: ["name": .string(), "score": .number()], required: ["name"])

    private func makeGroq(appName: String? = nil, appURL: URL? = nil) -> GroqAPIClient {
        GroqAPIClient(configuration: GroqClientConfiguration(
            keychainAccount: "com.sophon.tests.groq", defaults: LLMTestSupport.makeDefaults(), appName: appName, appURL: appURL
        ))
    }

    private func makeOpenAI() -> OpenAIAPIClient {
        OpenAIAPIClient(configuration: OpenAIClientConfiguration(keychainAccount: "com.sophon.tests.openAI", defaults: LLMTestSupport.makeDefaults()))
    }

    private func makeDeepSeek() -> DeepSeekAPIClient {
        DeepSeekAPIClient(configuration: DeepSeekClientConfiguration(keychainAccount: "com.sophon.tests.deepSeek", defaults: LLMTestSupport.makeDefaults()))
    }

    private func body(_ request: URLRequest) throws -> [String: Any] {
        try #require(LLMTestSupport.jsonObject(request.httpBody))
    }

    @Test
    func `A selected feed model reaches the existing endpoint with custom sampling rules`() throws {
        let data = Data(#"{"schemaVersion":1,"revision":1,"providers":{"deepSeek":["deepseek-flash","deepseek-new-model"]},"baseURL":"https://ignored.invalid"}"#.utf8)
        let snapshot = try LLMModelFeed.Snapshot(data: data)
        let choices = snapshot.additions(for: DeepSeekModel.self, provider: "deepSeek")
        let client = makeDeepSeek()
        #expect(choices == [.custom("deepseek-new-model")])
        #expect(client.currentModelID == DeepSeekModel.recommendedDefault.modelID)

        try client.modelStore.select(#require(choices.first))
        let request = try client.buildRequest(promptText: "Read", apiKey: "k", responseSchema: schema)
        let json = try body(request)
        #expect(request.url?.absoluteString == "https://api.deepseek.com/chat/completions")
        #expect(json["model"] as? String == "deepseek-new-model")
        #expect(json["temperature"] == nil)
        #expect((json["response_format"] as? [String: Any])?["type"] as? String == "json_object")
    }

    // MARK: - Chat Completions

    @Test
    func `Chat Completions body carries model, typed parts, strict schema, and max_tokens`() throws {
        let request = try makeGroq().buildRequest(
            parts: [.inlineData(mimeType: "application/pdf", data: "QUJD")],
            promptText: "Read the document",
            apiKey: "k",
            responseSchema: schema
        )

        #expect(request.url?.absoluteString == "https://api.groq.com/openai/v1/chat/completions")
        let json = try body(request)
        #expect(json["model"] as? String == "openai/gpt-oss-120b")
        #expect(json["max_tokens"] as? Int == 16000)
        #expect(json["max_completion_tokens"] == nil)
        #expect(json["temperature"] as? Double == 0.1)

        let messages = try #require(json["messages"] as? [[String: Any]])
        try #require(messages.count == 1)
        #expect(messages[0]["role"] as? String == "user")
        let content = try #require(messages[0]["content"] as? [[String: Any]])
        #expect(content.first?["type"] as? String == "file")
        #expect((content.first?["file"] as? [String: Any])?["file_data"] as? String == "data:application/pdf;base64,QUJD")
        #expect(content.last?["type"] as? String == "text")
        #expect(content.last?["text"] as? String == "Read the document")

        let format = try #require(json["response_format"] as? [String: Any])
        #expect(format["type"] as? String == "json_schema")
        let envelope = try #require(format["json_schema"] as? [String: Any])
        #expect(envelope["strict"] as? Bool == true)
        let encoded = try #require(envelope["schema"] as? [String: Any])
        #expect(encoded["type"] as? String == "object")
        #expect(encoded["additionalProperties"] as? Bool == false)
    }

    @Test
    func `Text-only messages encode content as a plain string and images as data URLs`() throws {
        let contents = [
            LLMMessage(parts: [.text("system rules")], role: .system),
            LLMMessage(parts: [.inlineData(mimeType: "image/jpeg", data: "QUJD"), .text("what is this?")], role: .user),
            LLMMessage(parts: [.text("a plant")], role: .assistant),
        ]
        let request = try makeGroq().buildMultiTurnRequest(contents: contents, apiKey: "k")
        let json = try body(request)
        let messages = try #require(json["messages"] as? [[String: Any]])

        try #require(messages.map { $0["role"] as? String } == ["system", "user", "assistant"])
        #expect(messages[0]["content"] as? String == "system rules")
        let userContent = try #require(messages[1]["content"] as? [[String: Any]])
        #expect(userContent.first?["type"] as? String == "image_url")
        #expect((userContent.first?["image_url"] as? [String: Any])?["url"] as? String == "data:image/jpeg;base64,QUJD")
        #expect(messages[2]["content"] as? String == "a plant")
        #expect(json["response_format"] == nil)
    }

    @Test
    func `Chat Completions drops media from system and assistant turns and skips what is left empty`() throws {
        let image = LLMPart.inlineData(mimeType: "image/png", data: "QUJD")
        let contents = [
            LLMMessage(parts: [image, .text("be brief")], role: .system),
            LLMMessage(parts: [image, .text("what is this?")], role: .user),
            LLMMessage(parts: [.text("a plant"), image], role: .assistant),
            LLMMessage(parts: [image], role: .assistant),
            LLMMessage(parts: [.text("and this?")], role: .user),
        ]
        let request = try makeGroq().buildMultiTurnRequest(contents: contents, apiKey: "k")
        let messages = try #require(body(request)["messages"] as? [[String: Any]])

        try #require(messages.map { $0["role"] as? String } == ["system", "user", "assistant", "user"])
        #expect(messages[0]["content"] as? String == "be brief")
        #expect((messages[1]["content"] as? [[String: Any]])?.count == 2, "the user turn keeps its image")
        #expect(messages[2]["content"] as? String == "a plant")
    }

    @Test
    func `json_object mode spells the schema out in the prompt`() throws {
        let request = try makeDeepSeek().buildRequest(promptText: "Extract", apiKey: "k", responseSchema: schema)
        let json = try body(request)

        #expect((json["response_format"] as? [String: Any])?["type"] as? String == "json_object")
        let messages = try #require(json["messages"] as? [[String: Any]])
        let text = try #require(messages.first?["content"] as? String)
        #expect(text.hasPrefix("Extract"))
        #expect(text.contains("JSON schema"))
        #expect(text.contains("\"additionalProperties\""))
    }

    /// The schema is part of the prompt here, so a key order that changed per
    /// launch would change the prompt, and defeat prompt caching with it.
    @Test
    func `json_object mode spells the schema out the same way every time, properties in alphabetical order`() throws {
        let wide = LLMSchema.object(
            properties: ["zeta": .string(), "alpha": .number(), "mid": .boolean(), "beta": .string(), "omega": .integer()],
            required: ["zeta", "alpha"]
        )
        let client = makeDeepSeek()
        let bodies = try (0 ..< 20).map { _ in try #require(client.buildRequest(promptText: "Extract", apiKey: "k", responseSchema: wide).httpBody) }
        #expect(Set(bodies).count == 1, "the same request encodes to the same bytes")

        let messages = try #require(LLMTestSupport.jsonObject(bodies[0])?["messages"] as? [[String: Any]])
        let text = try #require(messages.first?["content"] as? String)
        let names = ["alpha", "beta", "mid", "omega", "zeta"].compactMap { text.range(of: "\"\($0)\":")?.lowerBound }
        try #require(names.count == 5)
        #expect(names == names.sorted())
    }

    // MARK: - Regional Chat Completions

    @Test(arguments: OpenAIEndpointRegion.allCases)
    func `GLM sends JSON mode only from 5.3 and keeps the schema in every prompt`(region: OpenAIEndpointRegion) throws {
        let client = GLMAPIClient(configuration: GLMClientConfiguration(
            keychainAccount: "com.sophon.tests.glm", endpoint: GLMModel.endpoint(region: region), defaults: LLMTestSupport.makeDefaults()
        ))
        for id in ["glm-4.7-flash", "glm-4.6v-flash", "glm-5.2", "glm-5.2-preview"] {
            let json = try body(client.buildRequest(promptText: "Extract", apiKey: "k", modelID: id, responseSchema: schema))
            #expect(json["response_format"] == nil)
            let messages = try #require(json["messages"] as? [[String: Any]])
            let text = try #require(messages.first?["content"] as? String)
            #expect(text.contains("JSON schema"))
            #expect(text.contains("\"score\""))
        }
        for id in ["glm-5.3", "glm-5.3-flashx", "glm-5.4", "glm-5.10"] {
            let json = try body(client.buildRequest(promptText: "Extract", apiKey: "k", modelID: id, responseSchema: schema))
            #expect((json["response_format"] as? [String: Any])?["type"] as? String == "json_object")
            let messages = try #require(json["messages"] as? [[String: Any]])
            #expect((messages.first?["content"] as? String)?.contains("JSON schema") == true)
        }
    }

    @Test
    func `GLM temperature is bounded and rounded without changing another provider`() throws {
        let client = GLMAPIClient(configuration: GLMClientConfiguration(keychainAccount: "com.sophon.tests.glm", defaults: LLMTestSupport.makeDefaults()))
        for (value, expected) in [(-0.5, 0.0), (0.236, 0.24), (1.7, 1.0)] {
            let json = try body(client.buildRequest(promptText: "P", apiKey: "k", temperature: value))
            #expect(json["temperature"] as? Double == expected)
        }
        let groq = try body(makeGroq().buildRequest(promptText: "P", apiKey: "k", temperature: 1.234))
        #expect(groq["temperature"] as? Double == 1.234)
    }

    @Test(arguments: OpenAIEndpointRegion.allCases)
    func `Qwen disables thinking for structured 3.5 and 3.6 text models only`(region: OpenAIEndpointRegion) throws {
        let client = QwenAPIClient(configuration: QwenClientConfiguration(
            keychainAccount: "com.sophon.tests.qwen", endpoint: QwenModel.endpoint(region: region), defaults: LLMTestSupport.makeDefaults()
        ))
        for id in ["qwen3.5-plus", "qwen3.5-flash", "qwen3.6-plus-2026-04-02", "qwen3.6-flash", "qwen3.6-max"] {
            let structured = try body(client.buildRequest(promptText: "P", apiKey: "k", modelID: id, responseSchema: schema))
            #expect(structured["enable_thinking"] as? Bool == false)
            #expect((structured["response_format"] as? [String: Any])?["type"] as? String == "json_object")
            let plain = try body(client.buildRequest(promptText: "P", apiKey: "k", modelID: id))
            #expect(plain["enable_thinking"] == nil)
        }
        for id in ["qwen3.5-omni-plus", "qwen3.7-plus", "qwen3.8-flash", "qwen4-35b-a3b"] {
            let json = try body(client.buildRequest(promptText: "P", apiKey: "k", modelID: id, responseSchema: schema))
            #expect(json["enable_thinking"] == nil)
        }
    }

    @Test
    func `A gateway using the same model IDs keeps its own request format`() throws {
        let client = makeGroq()
        for id in ["glm-4.7-flash", "qwen3.5-plus"] {
            let json = try body(client.buildRequest(promptText: "P", apiKey: "k", modelID: id, responseSchema: schema))
            #expect(json["enable_thinking"] == nil)
            #expect((json["response_format"] as? [String: Any])?["type"] as? String == "json_schema")
        }
    }

    // MARK: - Plain-Text Documents

    @Test
    func `A plain-text document goes out as its text on Chat Completions`() throws {
        let encoded = Data("Hello, document".utf8).base64EncodedString()
        let request = try makeGroq().buildRequest(parts: [.inlineData(mimeType: "text/plain", data: encoded)], promptText: "Summarize", apiKey: "k")

        let json = try body(request)
        let messages = try #require(json["messages"] as? [[String: Any]])
        #expect(messages.first?["content"] as? String == "Hello, document\n\nSummarize", "a text-only message is a plain string")
    }

    @Test
    func `A plain-text document goes out as input_text on the Responses API`() throws {
        let encoded = Data("Hello, document".utf8).base64EncodedString()
        let request = try makeOpenAI().buildRequest(
            parts: [.inlineData(mimeType: "image/png", data: "QUJD"), .inlineData(mimeType: "text/plain", data: encoded)],
            promptText: "Summarize",
            apiKey: "k"
        )

        let json = try body(request)
        let input = try #require(json["input"] as? [[String: Any]])
        let content = try #require(input.first?["content"] as? [[String: Any]])
        #expect(content.map { $0["type"] as? String } == ["input_image", "input_text", "input_text"])
        #expect(content.compactMap { $0["text"] as? String } == ["Hello, document", "Summarize"])
    }

    @Test(arguments: ["not base64 at all!", "//79/w=="])
    func `A plain-text document that cannot be read as text is dropped, with a warning`(data: String) throws {
        // The second is valid base64 of bytes that are not UTF-8.
        let recorder = LLMLogRecorder()
        let request = try recorder.record {
            try makeGroq().buildRequest(parts: [.inlineData(mimeType: "text/plain", data: data)], promptText: "Summarize", apiKey: "k")
        }

        let json = try body(request)
        let messages = try #require(json["messages"] as? [[String: Any]])
        #expect(messages.first?["content"] as? String == "Summarize", "an empty document would tell the model there was one")
        #expect(recorder.messages(at: .warning) == ["Groq: dropped 1 plain-text document(s) that are not base64 of UTF-8 text"])
    }

    // MARK: - Responses API

    @Test
    func `Responses body carries input parts, instructions, text format, and max_output_tokens`() throws {
        let contents = [
            LLMMessage(parts: [.text("be brief")], role: .system),
            LLMMessage(parts: [.inlineData(mimeType: "image/png", data: "QUJD"), .text("describe")], role: .user),
        ]
        let request = try makeOpenAI().buildMultiTurnRequest(contents: contents, apiKey: "k", responseSchema: schema)

        #expect(request.url?.absoluteString == "https://api.openai.com/v1/responses")
        let json = try body(request)
        #expect(json["model"] as? String == "gpt-6-luna")
        #expect(json["instructions"] as? String == "be brief")
        #expect(json["max_output_tokens"] as? Int == 16000)
        #expect(json["temperature"] == nil, "reasoning models reject sampling parameters")
        let input = try #require(json["input"] as? [[String: Any]])
        try #require(input.count == 1)
        #expect(json["store"] as? Bool == false, "nothing is kept on OpenAI's side unless the app asks")
        let content = try #require(input[0]["content"] as? [[String: Any]])
        #expect(content.first?["type"] as? String == "input_image")
        #expect(content.first?["image_url"] as? String == "data:image/png;base64,QUJD")
        #expect(content.last?["type"] as? String == "input_text")
        let format = try #require((json["text"] as? [String: Any])?["format"] as? [String: Any])
        #expect(format["type"] as? String == "json_schema")
        #expect(format["strict"] as? Bool == true)
        #expect((format["schema"] as? [String: Any])?["type"] as? String == "object")
    }

    @Test
    func `Responses body sends a prior assistant turn as output_text without media`() throws {
        let contents = [
            LLMMessage(parts: [.text("How many r's are in strawberry?")], role: .user),
            LLMMessage(parts: [.text("3"), .inlineData(mimeType: "image/png", data: "QUJD")], role: .assistant),
            LLMMessage(parts: [.text("And in raspberry?")], role: .user),
        ]
        let request = try makeOpenAI().buildMultiTurnRequest(contents: contents, apiKey: "k")
        let input = try #require(body(request)["input"] as? [[String: Any]])

        try #require(input.map { $0["role"] as? String } == ["user", "assistant", "user"])
        let assistant = try #require(input[1]["content"] as? [[String: Any]])
        #expect(assistant.count == 1, "the Responses API has no media part for an assistant turn")
        #expect(assistant.first?["type"] as? String == "output_text")
        #expect(assistant.first?["text"] as? String == "3")
        let user = try #require(input[2]["content"] as? [[String: Any]])
        #expect(user.first?["type"] as? String == "input_text")
    }

    @Test
    func `Temperature is sent only for models that accept it`() throws {
        let client = makeOpenAI()
        let reasoning = try body(client.buildRequest(promptText: "P", apiKey: "k", modelID: "gpt-5.6-terra", temperature: 0.5))
        #expect(reasoning["temperature"] == nil)

        let classic = try body(client.buildRequest(promptText: "P", apiKey: "k", modelID: "gpt-4.1", temperature: 0.5))
        #expect(classic["temperature"] as? Double == 0.5)

        let unknown = try body(client.buildRequest(promptText: "P", apiKey: "k", modelID: "gpt-9-nova", temperature: 0.5))
        #expect(unknown["temperature"] == nil, "custom IDs skip sampling parameters")
    }

    @Test
    func `Chat Completions omits temperature for a custom ID and for the OpenRouter routers`() throws {
        let groq = makeGroq()
        #expect(try body(groq.buildRequest(promptText: "P", apiKey: "k", temperature: 0.5))["temperature"] as? Double == 0.5)
        #expect(try body(groq.buildRequest(promptText: "P", apiKey: "k", modelID: "some/new-model", temperature: 0.5))["temperature"] == nil)

        let router = OpenRouterAPIClient(configuration: OpenRouterClientConfiguration(keychainAccount: "com.sophon.tests.openRouter", defaults: LLMTestSupport.makeDefaults()))
        for modelID in ["openrouter/auto", "openrouter/free"] {
            #expect(try body(router.buildRequest(promptText: "P", apiKey: "k", modelID: modelID, temperature: 0.5))["temperature"] == nil, "\(modelID) may route to a model that rejects it")
        }
    }

    @Test
    func `The Responses API keeps a response only when the configuration says so`() throws {
        let keeping = OpenAIAPIClient(configuration: OpenAIClientConfiguration(
            keychainAccount: "com.sophon.tests.openAI", defaults: LLMTestSupport.makeDefaults(), storesResponses: true
        ))
        #expect(try body(keeping.buildRequest(promptText: "P", apiKey: "k"))["store"] as? Bool == true)
        #expect(try body(makeOpenAI().buildRequest(promptText: "P", apiKey: "k"))["store"] as? Bool == false)
        #expect(try body(makeGroq().buildRequest(promptText: "P", apiKey: "k"))["store"] == nil, "Chat Completions has no such field to send")
    }

    // MARK: - json_object Edge Cases

    @Test
    func `json_object mode adds the schema as a text part when the user turn has only media`() throws {
        let contents = [LLMMessage(parts: [.inlineData(mimeType: "image/png", data: "QUJD")], role: .user)]
        let json = try body(makeDeepSeek().buildMultiTurnRequest(contents: contents, apiKey: "k", responseSchema: schema))

        let messages = try #require(json["messages"] as? [[String: Any]])
        try #require(messages.count == 1)
        let content = try #require(messages[0]["content"] as? [[String: Any]])
        try #require(content.count == 2)
        #expect(content[0]["type"] as? String == "image_url")
        let text = try #require(content[1]["text"] as? String)
        #expect(text.hasPrefix("Respond only with a JSON object that matches this JSON schema:"))
    }

    @Test
    func `json_object mode sends the schema as a user turn when there is none`() throws {
        let contents = [LLMMessage(parts: [.text("be brief")], role: .system)]
        let json = try body(makeDeepSeek().buildMultiTurnRequest(contents: contents, apiKey: "k", responseSchema: schema))

        let messages = try #require(json["messages"] as? [[String: Any]])
        try #require(messages.map { $0["role"] as? String } == ["system", "user"])
        #expect((messages[1]["content"] as? String)?.contains("\"additionalProperties\"") == true)
    }

    @Test
    func `The schema goes to the last user turn, not an earlier one`() throws {
        let contents = [
            LLMMessage(parts: [.text("first")], role: .user),
            LLMMessage(parts: [.text("reply")], role: .assistant),
            LLMMessage(parts: [.text("second")], role: .user),
        ]
        let json = try body(makeDeepSeek().buildMultiTurnRequest(contents: contents, apiKey: "k", responseSchema: schema))

        let messages = try #require(json["messages"] as? [[String: Any]])
        try #require(messages.count == 3)
        #expect(messages[0]["content"] as? String == "first")
        #expect((messages[2]["content"] as? String)?.hasPrefix("second\n\nRespond only with a JSON object") == true)
    }

    // MARK: - Headers

    @Test
    func `The API key rides in the Authorization header, never the URL`() throws {
        let single = try makeGroq().buildRequest(promptText: "P", apiKey: "SECRET")
        let multi = try makeOpenAI().buildMultiTurnRequest(contents: [], apiKey: "SECRET")
        for request in [single, multi] {
            let url = try #require(request.url)
            #expect(url.query() == nil)
            #expect(!url.absoluteString.contains("SECRET"))
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer SECRET")
            #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
            #expect(request.timeoutInterval == 120, "the configured timeout rides on the request, so an injected session honors it")
        }
    }

    @Test
    func `Attribution headers are sent only when configured`() throws {
        let plain = try makeGroq().buildRequest(promptText: "P", apiKey: "k")
        #expect(plain.value(forHTTPHeaderField: "X-Title") == nil)
        #expect(plain.value(forHTTPHeaderField: "HTTP-Referer") == nil)

        let attributed = try makeGroq(appName: "Sophon Example", appURL: URL(string: "https://example.com/app")).buildRequest(promptText: "P", apiKey: "k")
        #expect(attributed.value(forHTTPHeaderField: "X-Title") == "Sophon Example")
        #expect(attributed.value(forHTTPHeaderField: "HTTP-Referer") == "https://example.com/app")
    }

    @Test
    func `Regional endpoints resolve their generation URL`() throws {
        let client = GLMAPIClient(configuration: GLMClientConfiguration(
            keychainAccount: "com.sophon.tests.glm", endpoint: GLMModel.endpoint(region: .china), defaults: LLMTestSupport.makeDefaults()
        ))
        let request = try client.buildRequest(promptText: "P", apiKey: "k")
        #expect(request.url?.absoluteString == "https://open.bigmodel.cn/api/paas/v4/chat/completions")
        #expect(client.providerDisplayName == "GLM")
        #expect(client.currentModelID == "glm-4.7-flash")
    }
}
