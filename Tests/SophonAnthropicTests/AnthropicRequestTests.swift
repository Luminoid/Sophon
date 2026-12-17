//
//  AnthropicRequestTests.swift
//  SophonAnthropicTests
//
//  Request building for the Messages API: headers (key never in the URL),
//  content blocks by MIME type with media before text, system hoisting,
//  text-only assistant turns, merged neighbors, structured output via
//  output_config, effort by model, and temperature gating.
//

import Foundation
import SophonAnthropic
import SophonCore
import SophonTestSupport
import Testing

@MainActor
struct AnthropicRequestTests {
    private let schema = LLMSchema.object(properties: ["name": .string(), "score": .number()], required: ["name"])

    private func makeClient(effort: AnthropicEffort? = nil, extraHeaders: [String: String] = [:]) -> AnthropicAPIClient {
        AnthropicAPIClient(configuration: AnthropicClientConfiguration(
            keychainAccount: "com.sophon.tests.anthropic", defaults: LLMTestSupport.makeDefaults(), effort: effort, extraHeaders: extraHeaders
        ))
    }

    private func body(_ request: URLRequest) throws -> [String: Any] {
        try #require(LLMTestSupport.jsonObject(request.httpBody))
    }

    @Test
    func `Headers carry the key and version and the URL stays clean`() throws {
        let request = try makeClient().buildRequest(promptText: "P", apiKey: "SECRET")
        let url = try #require(request.url)
        #expect(url.absoluteString == "https://api.anthropic.com/v1/messages")
        #expect(!url.absoluteString.contains("SECRET"))
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "x-api-key") == "SECRET")
        #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
        #expect(request.value(forHTTPHeaderField: "content-type") == "application/json")
        #expect(request.timeoutInterval == 120, "the configured timeout rides on the request, so an injected session honors it")
    }

    @Test
    func `Extra headers reach the request, and never replace the key or the version`() throws {
        let headers = ["anthropic-beta": "some-beta-2026-01-01", "x-api-key": "OVERRIDE", "anthropic-version": "1999-01-01"]
        let request = try makeClient(extraHeaders: headers).buildRequest(promptText: "P", apiKey: "SECRET")
        #expect(request.value(forHTTPHeaderField: "anthropic-beta") == "some-beta-2026-01-01")
        #expect(request.value(forHTTPHeaderField: "x-api-key") == "SECRET")
        #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
    }

    @Test
    func `Body carries model, max_tokens, typed blocks with media first, and strict output_config`() throws {
        let request = try makeClient().buildRequest(
            parts: [.inlineData(mimeType: "image/jpeg", data: "QUJD"), .inlineData(mimeType: "application/pdf", data: "REVG")],
            promptText: "Read both",
            apiKey: "k",
            responseSchema: schema
        )
        let json = try body(request)

        #expect(json["model"] as? String == AnthropicModel.recommendedDefault.modelID, "the configuration's default model")
        #expect(json["max_tokens"] as? Int == 16000)
        #expect((json["temperature"] != nil) == AnthropicModel.recommendedDefault.info.supportsTemperature)
        #expect(json["system"] == nil)
        let messages = try #require(json["messages"] as? [[String: Any]])
        try #require(messages.count == 1)
        #expect(messages[0]["role"] as? String == "user")
        let blocks = try #require(messages[0]["content"] as? [[String: Any]])
        try #require(blocks.map { $0["type"] as? String } == ["image", "document", "text"])
        let image = try #require(blocks[0]["source"] as? [String: Any])
        #expect(image["type"] as? String == "base64")
        #expect(image["media_type"] as? String == "image/jpeg")
        #expect(image["data"] as? String == "QUJD")
        #expect((blocks[1]["source"] as? [String: Any])?["media_type"] as? String == "application/pdf")
        #expect(blocks[2]["text"] as? String == "Read both")

        let format = try #require((json["output_config"] as? [String: Any])?["format"] as? [String: Any])
        #expect(format["type"] as? String == "json_schema")
        let encoded = try #require(format["schema"] as? [String: Any])
        #expect(encoded["type"] as? String == "object")
        #expect(encoded["additionalProperties"] as? Bool == false)
        #expect(encoded["required"] as? [String] == ["name", "score"])
    }

    @Test
    func `Plain requests omit output_config unless effort is configured`() throws {
        let plain = try body(makeClient().buildMultiTurnRequest(contents: [LLMMessage(parts: [.text("hi")], role: .user)], apiKey: "k"))
        #expect(plain["output_config"] == nil)

        let withEffort = try body(makeClient(effort: .low).buildMultiTurnRequest(contents: [LLMMessage(parts: [.text("hi")], role: .user)], apiKey: "k"))
        let config = try #require(withEffort["output_config"] as? [String: Any])
        #expect(config["effort"] as? String == "low")
        #expect(config["format"] == nil)
    }

    @Test
    func `System messages are hoisted and provider role names map`() throws {
        let contents = [
            LLMMessage(parts: [.text("be terse")], role: .system),
            LLMMessage(parts: [.text("hello")], role: .user),
            LLMMessage(parts: [.text("hi")], role: .assistant),
            LLMMessage(parts: [.text("and now?")], role: .user),
        ]
        let json = try body(makeClient().buildMultiTurnRequest(contents: contents, apiKey: "k"))

        #expect(json["system"] as? String == "be terse")
        let messages = try #require(json["messages"] as? [[String: Any]])
        #expect(messages.map { $0["role"] as? String } == ["user", "assistant", "user"])
        #expect(json["temperature"] == nil)
    }

    /// Images and documents belong to user turns on the Messages API.
    @Test
    func `Assistant turns keep their text, drop media, and are skipped when emptied`() throws {
        let contents = [
            LLMMessage(parts: [.inlineData(mimeType: "image/jpeg", data: "QUJD"), .text("what is this?")], role: .user),
            LLMMessage(parts: [.inlineData(mimeType: "image/jpeg", data: "QUJD"), .text("a plant")], role: .assistant),
            LLMMessage(parts: [.inlineData(mimeType: "image/jpeg", data: "QUJD")], role: .assistant),
            LLMMessage(parts: [.text("which one?")], role: .user),
        ]
        let json = try body(makeClient().buildMultiTurnRequest(contents: contents, apiKey: "k"))

        let messages = try #require(json["messages"] as? [[String: Any]])
        try #require(messages.map { $0["role"] as? String } == ["user", "assistant", "user"])
        let userBlocks = try #require(messages[0]["content"] as? [[String: Any]])
        #expect(userBlocks.map { $0["type"] as? String } == ["image", "text"])
        let assistantBlocks = try #require(messages[1]["content"] as? [[String: Any]])
        try #require(assistantBlocks.map { $0["type"] as? String } == ["text"])
        #expect(assistantBlocks[0]["text"] as? String == "a plant")
    }

    @Test
    func `Temperature is sent only for models that accept it`() throws {
        let client = makeClient()
        let haiku = try body(client.buildRequest(promptText: "P", apiKey: "k", modelID: "claude-haiku-4-5", temperature: 0.4))
        #expect(haiku["temperature"] as? Double == 0.4)

        let opus = try body(client.buildRequest(promptText: "P", apiKey: "k", modelID: "claude-opus-5", temperature: 0.4))
        #expect(opus["temperature"] == nil)

        let custom = try body(client.buildRequest(promptText: "P", apiKey: "k", modelID: "claude-future-9", temperature: 0.4))
        #expect(custom["temperature"] == nil)
        #expect(custom["model"] as? String == "claude-future-9")
    }

    @Test
    func `The 2026 API version omits temperature even on models that previously accepted it`() throws {
        let client = AnthropicAPIClient(configuration: AnthropicClientConfiguration(
            keychainAccount: "com.sophon.tests.anthropic", defaults: LLMTestSupport.makeDefaults(), apiVersion: "2026-10-21"
        ))
        let request = try client.buildRequest(promptText: "P", apiKey: "k", modelID: "claude-haiku-4-5", temperature: 0.4)
        #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2026-10-21")
        #expect(try body(request)["temperature"] == nil)
    }

    @Test
    func `Temperature is kept within the range the API takes`() throws {
        let client = makeClient()
        #expect(try body(client.buildRequest(promptText: "P", apiKey: "k", modelID: "claude-haiku-4-5", temperature: 1.5))["temperature"] as? Double == 1)
        #expect(try body(client.buildRequest(promptText: "P", apiKey: "k", modelID: "claude-haiku-4-5", temperature: -0.2))["temperature"] as? Double == 0)
    }

    // MARK: - Effort

    @Test(arguments: [
        ("claude-sonnet-5", "xhigh", true), ("claude-opus-5-5", "max", true), ("claude-opus-4-7", "xhigh", true),
        ("claude-opus-4-6", "xhigh", false), ("claude-opus-4-6", "max", true), ("claude-sonnet-4-6", "high", true),
        ("claude-opus-4-5", "high", true), ("claude-opus-4-5", "max", false), ("claude-opus-4-5", "xhigh", false),
        ("claude-sonnet-4-5", "low", false), ("claude-haiku-4-5", "low", false), ("claude-future-9", "low", false),
    ])
    func `Effort is sent only to models that accept the level`(modelID: String, level: String, sent: Bool) throws {
        let effort = try #require(AnthropicEffort(rawValue: level))
        // Custom IDs share a single warning per level.
        let logModelID = modelID == "claude-future-9" ? "custom" : modelID
        SophonLog.resetOnce("anthropic.effort.\(logModelID).\(level)")
        let recorder = LLMLogRecorder()
        let client = makeClient(effort: effort)
        let json = try body(recorder.record { try client.buildRequest(promptText: "P", apiKey: "k", modelID: modelID) })
        _ = try recorder.record { try client.buildRequest(promptText: "P", apiKey: "k", modelID: modelID) }

        #expect(json["model"] as? String == modelID)
        if logModelID == "custom" { #expect(!recorder.containsAnywhere(modelID)) }
        let config = json["output_config"] as? [String: Any]
        if sent {
            #expect(config?["effort"] as? String == level)
            #expect(recorder.entries.isEmpty)
        } else {
            #expect(config == nil, "a level the model does not take is a 400")
            #expect(recorder.messages(at: .warning) == ["Claude: \(logModelID) does not take effort '\(level)'; requests to it leave it out"], "once, not per request")
        }
    }

    @Test
    func `A schema is sent without an effort the model does not take`() throws {
        let json = try body(makeClient(effort: .high).buildRequest(promptText: "P", apiKey: "k", modelID: "claude-haiku-4-5", responseSchema: schema))
        let config = try #require(json["output_config"] as? [String: Any])
        #expect(config["format"] != nil)
        #expect(config["effort"] == nil)
    }

    // MARK: - Turns

    /// Two turns in a row from one role are a 400, and dropping an emptied
    /// assistant turn is one way to get them.
    @Test
    func `Neighboring turns of one role are merged`() throws {
        let image = LLMPart.inlineData(mimeType: "image/jpeg", data: "QUJD")
        let contents = [
            LLMMessage(parts: [.text("what is this?")], role: .user),
            LLMMessage(parts: [image], role: .assistant),
            LLMMessage(parts: [image, .text("and this?")], role: .user),
            LLMMessage(parts: [.text("a fern")], role: .assistant),
            LLMMessage(parts: [.text("with fronds")], role: .assistant),
            LLMMessage(parts: [.text("how big?")], role: .user),
        ]
        let json = try body(makeClient().buildMultiTurnRequest(contents: contents, apiKey: "k"))

        let messages = try #require(json["messages"] as? [[String: Any]])
        try #require(messages.map { $0["role"] as? String } == ["user", "assistant", "user"])
        let user = try #require(messages[0]["content"] as? [[String: Any]])
        #expect(user.map { $0["type"] as? String } == ["text", "image", "text"])
        #expect(user.compactMap { $0["text"] as? String } == ["what is this?", "and this?"])
        let assistant = try #require(messages[1]["content"] as? [[String: Any]])
        #expect(assistant.compactMap { $0["text"] as? String } == ["a fern", "with fronds"])
    }

    // MARK: - Prefill

    /// Claude 4.6 and later answer a conversation that ends on an assistant
    /// turn (a prefilled reply) with a 400, so it never leaves the device.
    @Test
    func `A conversation that ends on an assistant turn is refused for a model that rejects prefill`() {
        let contents = [
            LLMMessage(parts: [.text("name a fern")], role: .user),
            LLMMessage(parts: [.text("Boston")], role: .assistant),
        ]
        let recorder = LLMLogRecorder()
        do {
            _ = try recorder.record { try makeClient().buildMultiTurnRequest(contents: contents, apiKey: "k", modelID: "claude-sonnet-5") }
            Issue.record("Expected invalidRequest")
        } catch let AnthropicError.invalidRequest(message) {
            #expect(message == "The conversation ends on an assistant turn, which claude-sonnet-5 does not accept; end it on a user turn")
        } catch {
            Issue.record("Expected invalidRequest, got \(error)")
        }
        #expect(recorder.messages(at: .warning).first?.hasPrefix("Claude: claude-sonnet-5 does not accept a conversation that ends on an assistant turn") == true)
    }

    /// The trailing assistant turn is Sophon's doing when the caller's last
    /// user turn had nothing to send, so the caller hears about the empty turn.
    @Test(arguments: [[LLMPart](), [.inlineData(mimeType: "text/plain", data: "//79/w==")]])
    func `A last user turn with nothing to send is empty input, not a prefill`(lastParts: [LLMPart]) {
        let contents = [
            LLMMessage(parts: [.text("name a fern")], role: .user),
            LLMMessage(parts: [.text("Boston")], role: .assistant),
            LLMMessage(parts: lastParts, role: .user),
        ]
        do {
            _ = try makeClient().buildMultiTurnRequest(contents: contents, apiKey: "k", modelID: "claude-opus-5-5")
            Issue.record("Expected emptyInput")
        } catch AnthropicError.emptyInput {
            // expected
        } catch {
            Issue.record("Expected emptyInput, got \(error)")
        }
    }

    @Test(arguments: ["claude-haiku-4-5", "claude-sonnet-4-5", "claude-opus-4-5", "claude-future-9"])
    func `A model that takes a prefill still gets a conversation that ends on the assistant`(modelID: String) throws {
        let contents = [
            LLMMessage(parts: [.text("name a fern")], role: .user),
            LLMMessage(parts: [.text("Boston")], role: .assistant),
        ]
        let json = try body(makeClient().buildMultiTurnRequest(contents: contents, apiKey: "k", modelID: modelID))
        let messages = try #require(json["messages"] as? [[String: Any]])
        #expect(messages.map { $0["role"] as? String } == ["user", "assistant"])
    }

    @Test
    func `A message with no role is a user turn`() throws {
        let json = try body(makeClient().buildMultiTurnRequest(contents: [LLMMessage(parts: [.text("hi")])], apiKey: "k"))
        let messages = try #require(json["messages"] as? [[String: Any]])
        #expect(messages.map { $0["role"] as? String } == ["user"])
    }
}
