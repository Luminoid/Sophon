//
//  OpenAIGenerateTests.swift
//  SophonOpenAITests
//
//  The one-call conveniences and the structured `send` through the mock
//  transport, on both wire formats. The conveniences are reached through
//  their explicit-key forms: the public ones read the Keychain, which the
//  test hosts cannot.
//

import Foundation
import SophonCore
import SophonTestSupport
import Testing
@testable import SophonOpenAI

@MainActor @Suite(.serialized)
struct OpenAIGenerateTests {
    private static let chatHost = "openai-chat.test.invalid"
    private static let responsesHost = "openai-responses.test.invalid"
    private static let chatReply = #"{"choices":[{"message":{"role":"assistant","content":"{\"name\":\"Fern\"}"},"finish_reason":"stop"}]}"#
    private static let responsesReply = #"{"status":"completed","output":[{"type":"message","content":[{"type":"output_text","text":"{\"name\":\"Fern\"}"}]}]}"#
    private static let fast = LLMRetryPolicy(maxAttempts: 3, baseDelay: 0.001, maxDelay: 0.002, usesJitter: false)

    private struct Plant: Decodable, Equatable {
        let name: String
    }

    private func endpoint(host: String, wireFormat: OpenAIWireFormat, mode: OpenAIStructuredOutputMode) throws -> OpenAIEndpoint {
        try OpenAIEndpoint(displayName: "Test", keyPrefix: "test", baseURL: #require(URL(string: "https://\(host)/v1")), wireFormat: wireFormat, structuredOutputMode: mode)
    }

    private func makeChat(mode: OpenAIStructuredOutputMode = .jsonSchema) throws -> GroqAPIClient {
        let configuration = try GroqClientConfiguration(
            keychainAccount: "com.sophon.tests.chat",
            endpoint: endpoint(host: Self.chatHost, wireFormat: .chatCompletions, mode: mode),
            defaults: LLMTestSupport.makeDefaults(),
            retryPolicy: Self.fast
        )
        return GroqAPIClient(configuration: configuration, session: LLMMockURLProtocol.makeSession())
    }

    private func makeResponses() throws -> OpenAIAPIClient {
        let configuration = try OpenAIClientConfiguration(
            keychainAccount: "com.sophon.tests.responses",
            endpoint: endpoint(host: Self.responsesHost, wireFormat: .responses, mode: .jsonSchema),
            defaults: LLMTestSupport.makeDefaults(),
            retryPolicy: Self.fast
        )
        return OpenAIAPIClient(configuration: configuration, session: LLMMockURLProtocol.makeSession())
    }

    private func generate(_ client: some LLMClient, parts: [LLMPart] = [], schema: LLMSchema? = nil) async throws -> Plant {
        if let chat = client as? GroqAPIClient {
            return try await chat.generateStructured(Plant.self, label: "plant", prompt: "Name the plant.", parts: parts, schema: schema, temperature: 0.1, retryPolicy: nil, apiKey: "test-key")
        }
        let responses = try #require(client as? OpenAIAPIClient)
        return try await responses.generateStructured(Plant.self, label: "plant", prompt: "Name the plant.", parts: parts, schema: schema, temperature: 0.1, retryPolicy: nil, apiKey: "test-key")
    }

    private func sentBody(host: String) throws -> [String: Any] {
        try #require(LLMTestSupport.jsonObject(LLMMockURLProtocol.requests(for: host).first?.httpBody))
    }

    // MARK: - Chat Completions

    @Test
    func `generateStructured fails at once on a 413`() async throws {
        // The parts are pre-encoded: a second attempt would send the identical body.
        LLMMockURLProtocol.setStubs([.init(statusCode: 413, json: "{}"), .init(statusCode: 200, json: Self.chatReply)], for: Self.chatHost)

        do {
            _ = try await generate(makeChat())
            Issue.record("Expected requestTooLarge")
        } catch OpenAIError.requestTooLarge {
            // expected
        }
        #expect(LLMMockURLProtocol.requestCount(for: Self.chatHost) == 1)
    }

    @Test
    func `generateStructured sends media before the prompt and carries the key in a header`() async throws {
        LLMMockURLProtocol.setStubs([.init(statusCode: 200, json: Self.chatReply)], for: Self.chatHost)
        let schema = LLMSchema.object(properties: ["name": .string()], required: ["name"])

        let plant = try await generate(makeChat(), parts: [.inlineData(mimeType: "image/jpeg", data: "QUJD")], schema: schema)
        #expect(plant == Plant(name: "Fern"))

        let request = try #require(LLMMockURLProtocol.requests(for: Self.chatHost).first)
        #expect(request.url?.absoluteString == "https://\(Self.chatHost)/v1/chat/completions")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-key")

        let body = try sentBody(host: Self.chatHost)
        let messages = try #require(body["messages"] as? [[String: Any]])
        try #require(messages.count == 1)
        let content = try #require(messages[0]["content"] as? [[String: Any]])
        try #require(content.count == 2)
        #expect(content[0]["type"] as? String == "image_url", "media first")
        #expect(content[1]["text"] as? String == "Name the plant.")
        #expect((body["response_format"] as? [String: Any])?["type"] as? String == "json_schema")
    }

    @Test
    func `Without a schema, generateStructured asks for JSON mode and says so in the prompt`() async throws {
        LLMMockURLProtocol.setStubs([.init(statusCode: 200, json: Self.chatReply)], for: Self.chatHost)

        _ = try await generate(makeChat())

        let body = try sentBody(host: Self.chatHost)
        #expect((body["response_format"] as? [String: Any])?["type"] as? String == "json_object")
        let messages = try #require(body["messages"] as? [[String: Any]])
        #expect(messages.first?["content"] as? String == "Name the plant.\n\nRespond only with a JSON object.", "providers reject JSON mode unless the prompt mentions JSON")
    }

    @Test
    func `Without a schema a free GLM prompt still explicitly requests JSON`() async throws {
        LLMMockURLProtocol.setStubs([.init(statusCode: 200, json: Self.chatReply)], for: Self.chatHost)
        let configuration = try GLMClientConfiguration(
            keychainAccount: "com.sophon.tests.glm",
            endpoint: endpoint(host: Self.chatHost, wireFormat: .chatCompletions, mode: .jsonObject),
            defaults: LLMTestSupport.makeDefaults()
        )
        let client = GLMAPIClient(configuration: configuration, session: LLMMockURLProtocol.makeSession())
        _ = try await client.generateStructured(Plant.self, label: "plant", prompt: "Read this JSON.", parts: [], schema: nil, temperature: 0.1, retryPolicy: nil, apiKey: "test-key")

        let body = try sentBody(host: Self.chatHost)
        #expect(body["response_format"] == nil)
        let messages = try #require(body["messages"] as? [[String: Any]])
        #expect(messages.first?["content"] as? String == "Read this JSON.\n\nRespond only with a JSON object.")
    }

    @Test
    func `Without a schema Qwen 3.6 still disables thinking for JSON mode`() async throws {
        LLMMockURLProtocol.setStubs([.init(statusCode: 200, json: Self.chatReply)], for: Self.chatHost)
        let configuration = try QwenClientConfiguration(
            keychainAccount: "com.sophon.tests.qwen",
            endpoint: endpoint(host: Self.chatHost, wireFormat: .chatCompletions, mode: .jsonObject),
            defaults: LLMTestSupport.makeDefaults()
        )
        let client = QwenAPIClient(configuration: configuration, session: LLMMockURLProtocol.makeSession())
        client.modelStore.select(.custom("qwen3.6-plus"))
        _ = try await client.generateStructured(Plant.self, label: "plant", prompt: "Name the plant.", parts: [], schema: nil, temperature: 0.1, retryPolicy: nil, apiKey: "test-key")

        let body = try sentBody(host: Self.chatHost)
        #expect(body["enable_thinking"] as? Bool == false)
        #expect((body["response_format"] as? [String: Any])?["type"] as? String == "json_object")
    }

    @Test
    func `A prompt that already asks for JSON is left as it is`() async throws {
        LLMMockURLProtocol.setStubs([.init(statusCode: 200, json: Self.chatReply)], for: Self.chatHost)
        let client = try makeChat()

        _ = try await client.generateStructured(Plant.self, label: "plant", prompt: "Reply in json: name the plant.", parts: [], schema: nil, temperature: 0.1, retryPolicy: nil, apiKey: "test-key")

        let messages = try #require(sentBody(host: Self.chatHost)["messages"] as? [[String: Any]])
        #expect(messages.first?["content"] as? String == "Reply in json: name the plant.")
    }

    @Test
    func `generateText asks for nothing but text`() async throws {
        LLMMockURLProtocol.setStubs([.init(statusCode: 200, json: #"{"choices":[{"message":{"content":"hello"},"finish_reason":"stop"}]}"#)], for: Self.chatHost)

        let reply = try await makeChat().generateText(label: "chat", contents: [LLMMessage(parts: [.text("hi")], role: .user)], temperature: 0.3, retryPolicy: nil, apiKey: "test-key")

        #expect(reply == "hello")
        let body = try sentBody(host: Self.chatHost)
        #expect(body["response_format"] == nil)
        #expect((body["messages"] as? [[String: Any]])?.first?["content"] as? String == "hi")
    }

    @Test
    func `send decodes a structured result after a 503`() async throws {
        LLMMockURLProtocol.setStubs([.init(statusCode: 503, json: "{}"), .init(statusCode: 200, json: Self.chatReply)], for: Self.chatHost)
        let recorder = LLMLogRecorder()
        let client = try makeChat()

        let plant = try await recorder.record {
            try await client.send(Plant.self, label: "plant") { variant in
                try client.buildRequest(promptText: "Name the plant.", apiKey: "test-key", modelID: variant.modelID)
            }
        }

        #expect(plant == Plant(name: "Fern"))
        #expect(LLMMockURLProtocol.requestCount(for: Self.chatHost) == 2)
        let success = recorder.messages(at: .notice).filter { $0.contains("succeeded") }
        #expect(success.count == 1)
        #expect(success.first?.hasPrefix("Test plant: openai/gpt-oss-120b succeeded in") == true)
        #expect(recorder.messages(at: .error).first?.contains("Test API server error (HTTP 503, no error body)") == true, "the 503 is classified as it lands")
    }

    // MARK: - Responses API

    @Test
    func `On the Responses API, generateStructured fails at once on a 413 and keeps nothing on the server`() async throws {
        LLMMockURLProtocol.setStubs([.init(statusCode: 413, json: "{}"), .init(statusCode: 200, json: Self.responsesReply)], for: Self.responsesHost)
        do {
            _ = try await generate(makeResponses())
            Issue.record("Expected requestTooLarge")
        } catch OpenAIError.requestTooLarge {
            // expected
        }
        #expect(LLMMockURLProtocol.requestCount(for: Self.responsesHost) == 1)

        LLMMockURLProtocol.setStubs([.init(statusCode: 200, json: Self.responsesReply)], for: Self.responsesHost)
        let plant = try await generate(makeResponses())
        #expect(plant == Plant(name: "Fern"))

        let body = try sentBody(host: Self.responsesHost)
        #expect(body["store"] as? Bool == false)
        #expect(((body["text"] as? [String: Any])?["format"] as? [String: Any])?["type"] as? String == "json_object")
        let input = try #require(body["input"] as? [[String: Any]])
        let content = try #require(input.first?["content"] as? [[String: Any]])
        #expect(content.first?["text"] as? String == "Name the plant.\n\nRespond only with a JSON object.")
    }

    @Test
    func `A mention of JSON counts only where the wire format looks for it`() throws {
        let messages = [
            LLMMessage(parts: [.text("Always answer in JSON.")], role: .system),
            LLMMessage(parts: [.text("Name the plant.")], role: .user),
        ]

        // The Responses API reads its input; the system text has left it for `instructions`.
        let responses = try OpenAIRequestPlan(
            endpoint: endpoint(host: Self.responsesHost, wireFormat: .responses, mode: .jsonSchema),
            modelID: "m", messages: messages, temperature: nil, maxOutputTokens: 100, schema: nil, expectsJSON: true
        )
        let sent = try LLMTestSupport.encodeToDictionary(OpenAIRequestMapper.body(for: responses))
        #expect(sent["instructions"] as? String == "Always answer in JSON.")
        let input = try #require(sent["input"] as? [[String: Any]])
        let content = try #require(input.first?["content"] as? [[String: Any]])
        #expect(content.first?["text"] as? String == "Name the plant.\n\nRespond only with a JSON object.")

        // Chat Completions keeps the system message among the messages it reads.
        let chat = try OpenAIRequestPlan(
            endpoint: endpoint(host: Self.chatHost, wireFormat: .chatCompletions, mode: .jsonSchema),
            modelID: "m", messages: messages, temperature: nil, maxOutputTokens: 100, schema: nil, expectsJSON: true
        )
        let chatBody = try LLMTestSupport.encodeToDictionary(OpenAIRequestMapper.body(for: chat))
        let chatMessages = try #require(chatBody["messages"] as? [[String: Any]])
        #expect(chatMessages.last?["content"] as? String == "Name the plant.")
    }
}
