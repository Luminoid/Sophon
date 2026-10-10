//
//  AnthropicGenerateTests.swift
//  SophonAnthropicTests
//
//  The one-call conveniences and the structured `send` through the mock
//  transport. The conveniences are reached through their explicit-key forms:
//  the public ones read the Keychain, which the test hosts cannot.
//

import Foundation
import Security
import SophonCore
import SophonTestSupport
import Testing
@testable import SophonAnthropic

@MainActor @Suite(.serialized)
struct AnthropicGenerateTests {
    private static let host = "anthropic-generate.test.invalid"
    private static let reply = #"{"content":[{"type":"text","text":"{\"name\":\"Fern\"}"}],"stop_reason":"end_turn"}"#

    private struct Plant: Decodable, Equatable {
        let name: String
    }

    private func makeClient(
        effort: AnthropicEffort? = nil,
        defaultModel: AnthropicModel = .recommendedDefault,
        fallbackModel: AnthropicModel = .recommendedFallback,
        availableModels: [AnthropicModel] = AnthropicModel.current
    ) -> AnthropicAPIClient {
        let configuration = AnthropicClientConfiguration(
            keychainAccount: "com.sophon.tests.anthropic.generate",
            defaults: LLMTestSupport.makeDefaults(),
            defaultModel: defaultModel,
            fallbackModel: fallbackModel,
            availableModels: availableModels,
            apiBaseURL: "https://\(Self.host)/v1",
            effort: effort,
            retryPolicy: LLMRetryPolicy(maxAttempts: 3, baseDelay: 0.001, maxDelay: 0.002, usesJitter: false)
        )
        return AnthropicAPIClient(configuration: configuration, session: LLMMockURLProtocol.makeSession())
    }

    private func generate(_ client: AnthropicAPIClient, parts: [LLMPart] = [], schema: LLMSchema? = nil) async throws -> Plant {
        try await client.generateStructured(Plant.self, label: "plant", prompt: "Name the plant.", parts: parts, schema: schema, temperature: 0.1, retryPolicy: nil, apiKey: "test-key")
    }

    private func sentBody() throws -> [String: Any] {
        try #require(LLMTestSupport.jsonObject(LLMMockURLProtocol.requests(for: Self.host).first?.httpBody))
    }

    @Test
    func `A missing key and an unreadable one are different errors`() throws {
        #expect(try AnthropicAPIClient.apiKey(from: .stored("abc")) == "abc")
        do {
            _ = try AnthropicAPIClient.apiKey(from: .missing)
            Issue.record("Expected apiKeyMissing")
        } catch AnthropicError.apiKeyMissing {
            // expected
        }
        do {
            _ = try AnthropicAPIClient.apiKey(from: .inaccessible(errSecInteractionNotAllowed))
            Issue.record("Expected apiKeyInaccessible")
        } catch let AnthropicError.apiKeyInaccessible(status) {
            #expect(status == errSecInteractionNotAllowed)
        }
    }

    /// The recommended default rejects a prefilled reply with a 400.
    @Test
    func `generateText refuses a conversation that ends on an assistant turn without sending it`() async {
        LLMMockURLProtocol.setStubs([.init(statusCode: 200, json: Self.reply)], for: Self.host)
        let contents = [LLMMessage(parts: [.text("name a fern")], role: .user), LLMMessage(parts: [.text("Boston")], role: .assistant)]

        do {
            _ = try await makeClient().generateText(label: "chat", contents: contents, temperature: 0.3, retryPolicy: nil, apiKey: "test-key")
            Issue.record("Expected invalidRequest")
        } catch AnthropicError.invalidRequest {
            // expected
        } catch {
            Issue.record("Expected invalidRequest, got \(error)")
        }
        #expect(LLMMockURLProtocol.requestCount(for: Self.host) == 0)
    }

    @Test
    func `generateStructured fails at once on a 413`() async {
        // The parts are pre-encoded: a second attempt would send the identical body.
        LLMMockURLProtocol.setStubs([.init(statusCode: 413, json: "{}"), .init(statusCode: 200, json: Self.reply)], for: Self.host)

        do {
            _ = try await generate(makeClient())
            Issue.record("Expected requestTooLarge")
        } catch AnthropicError.requestTooLarge {
            // expected
        } catch {
            Issue.record("Expected requestTooLarge, got \(error)")
        }
        #expect(LLMMockURLProtocol.requestCount(for: Self.host) == 1)
    }

    @Test
    func `generateStructured sends media before the prompt and carries the key in a header`() async throws {
        LLMMockURLProtocol.setStubs([.init(statusCode: 200, json: Self.reply)], for: Self.host)
        let schema = LLMSchema.object(properties: ["name": .string()], required: ["name"])

        let plant = try await generate(makeClient(), parts: [.inlineData(mimeType: "image/jpeg", data: "QUJD")], schema: schema)
        #expect(plant == Plant(name: "Fern"))

        let request = try #require(LLMMockURLProtocol.requests(for: Self.host).first)
        #expect(request.url?.absoluteString == "https://\(Self.host)/v1/messages")
        #expect(request.value(forHTTPHeaderField: "x-api-key") == "test-key")

        let body = try sentBody()
        let messages = try #require(body["messages"] as? [[String: Any]])
        try #require(messages.count == 1)
        let blocks = try #require(messages[0]["content"] as? [[String: Any]])
        #expect(blocks.map { $0["type"] as? String } == ["image", "text"], "media first, and no JSON instruction beside a schema")
        #expect(((body["output_config"] as? [String: Any])?["format"] as? [String: Any])?["type"] as? String == "json_schema")
    }

    @Test
    func `Without a schema, generateStructured asks for JSON in the prompt`() async throws {
        LLMMockURLProtocol.setStubs([.init(statusCode: 200, json: Self.reply)], for: Self.host)

        _ = try await generate(makeClient())

        let body = try sentBody()
        #expect(body["output_config"] == nil)
        let blocks = try #require((body["messages"] as? [[String: Any]])?.first?["content"] as? [[String: Any]])
        #expect(blocks.compactMap { $0["text"] as? String } == ["Name the plant.", "Respond only with a JSON object."])
    }

    @Test
    func `generateText asks for nothing but text`() async throws {
        LLMMockURLProtocol.setStubs([.init(statusCode: 200, json: #"{"content":[{"type":"text","text":"hello"}],"stop_reason":"end_turn"}"#)], for: Self.host)
        let contents = [LLMMessage(parts: [.text("Be brief.")], role: .system), LLMMessage(parts: [.text("hi")], role: .user)]

        let reply = try await makeClient().generateText(label: "chat", contents: contents, temperature: 0.3, retryPolicy: nil, apiKey: "test-key")

        #expect(reply == "hello")
        let body = try sentBody()
        #expect(body["system"] as? String == "Be brief.")
        let blocks = try #require((body["messages"] as? [[String: Any]])?.first?["content"] as? [[String: Any]])
        #expect(blocks.compactMap { $0["text"] as? String } == ["hi"])
    }

    @Test
    func `send decodes a structured result after an overload`() async throws {
        LLMMockURLProtocol.setStubs([
            .init(statusCode: 529, json: #"{"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#),
            .init(statusCode: 200, json: Self.reply),
        ], for: Self.host)
        let recorder = LLMLogRecorder()
        let client = makeClient()

        let plant = try await recorder.record {
            try await client.send(Plant.self, label: "plant") { variant in
                try client.buildRequest(promptText: "Name the plant.", apiKey: "test-key", modelID: variant.modelID)
            }
        }

        #expect(plant == Plant(name: "Fern"))
        #expect(LLMMockURLProtocol.requestCount(for: Self.host) == 2)
        let success = recorder.entries(at: .notice).filter { $0.message.contains("succeeded") }
        #expect(success.count == 1)
        #expect(success.first?.category == "Anthropic")
        #expect(success.first?.message.contains("(HTTP 200) after 2 attempts") == true)
    }

    @Test
    func `The success line carries the request ID header and the token counts`() async throws {
        let body = #"{"id":"msg_9","content":[{"type":"text","text":"{\"name\":\"Fern\"}"}],"stop_reason":"end_turn","usage":{"input_tokens":21,"output_tokens":7}}"#
        LLMMockURLProtocol.setStubs([.init(statusCode: 200, json: body, headers: ["request-id": "req_011CXYZ"])], for: Self.host)
        let recorder = LLMLogRecorder()

        let plant = try await recorder.record { try await generate(makeClient()) }

        #expect(plant == Plant(name: "Fern"))
        let line = try #require(recorder.messages(at: .notice).first)
        #expect(line.hasSuffix("(HTTP 200); request req_011CXYZ; tokens 21 in, 7 out"))
    }

    /// The scenario effort gating exists for: the selected model is retired,
    /// and the fallback is a model that takes no effort.
    @Test
    func `A fallback to a model without effort still answers`() async throws {
        LLMMockURLProtocol.setStubs([
            .init(statusCode: 404, json: #"{"type":"error","error":{"type":"not_found_error","message":"model: claude-sonnet-5"}}"#),
            .init(statusCode: 200, json: Self.reply),
        ], for: Self.host, repeatingLast: false)

        let plant = try await generate(makeClient(effort: .high, defaultModel: .claudeSonnet5, fallbackModel: .claudeHaiku45, availableModels: AnthropicModel.allStandardCases))
        #expect(plant == Plant(name: "Fern"))

        let requests = LLMMockURLProtocol.requests(for: Self.host)
        try #require(requests.count == 2)
        let first = try #require(LLMTestSupport.jsonObject(requests[0].httpBody))
        let second = try #require(LLMTestSupport.jsonObject(requests[1].httpBody))
        #expect(first["model"] as? String == "claude-sonnet-5")
        #expect((first["output_config"] as? [String: Any])?["effort"] as? String == "high")
        #expect(second["model"] as? String == "claude-haiku-4-5")
        #expect(second["output_config"] == nil, "Haiku 4.5 answers an effort with a 400")
    }
}
