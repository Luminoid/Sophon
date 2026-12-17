//
//  GeminiGenerateTests.swift
//  SophonGeminiTests
//
//  The one-call conveniences and the structured `send` through the mock
//  transport. The conveniences are reached through their explicit-key forms:
//  the public ones read the Keychain, which the test hosts cannot.
//

import Foundation
import SophonTestSupport
import Testing
@testable import SophonGemini

@MainActor @Suite(.serialized)
struct GeminiGenerateTests {
    private static let host = "gemini-generate.test.invalid"

    private struct Plant: Decodable, Equatable {
        let name: String
    }

    private func makeClient(policy: GeminiRetryPolicy = .default, maxOutputTokens: Int? = nil) -> GeminiAPIClient {
        let configuration = GeminiTestSupport.makeConfiguration(
            defaultModel: .gemini38Flash,
            fallbackModel: .gemini35FlashLite,
            apiBaseURL: "https://\(Self.host)/v1beta/models",
            maxOutputTokens: maxOutputTokens,
            retryPolicy: GeminiTestSupport.fast(policy)
        )
        return GeminiAPIClient(configuration: configuration, session: LLMMockURLProtocol.makeSession())
    }

    private func generate(_ client: GeminiAPIClient, parts: [GeminiPart] = [], schema: GeminiSchema? = nil) async throws -> Plant {
        try await client.generateStructured(Plant.self, label: "plant", prompt: "Name the plant.", parts: parts, schema: schema, temperature: 0.1, retryPolicy: nil, apiKey: "test-key")
    }

    @Test
    func `generateStructured fails at once on a 413`() async {
        // The parts are pre-encoded: a second attempt would send the identical body.
        LLMMockURLProtocol.setStubs([.init(statusCode: 413, json: "{}"), .init(statusCode: 200, body: GeminiTestSupport.responseBody(text: #"{"name":"Fern"}"#))], for: Self.host)

        do {
            _ = try await generate(makeClient())
            Issue.record("Expected requestTooLarge")
        } catch GeminiError.requestTooLarge {
            // expected
        } catch {
            Issue.record("Expected requestTooLarge, got \(error)")
        }
        #expect(LLMMockURLProtocol.requestCount(for: Self.host) == 1)
    }

    @Test
    func `generateStructured sends media before the prompt, asks for JSON, and carries the key in a header`() async throws {
        LLMMockURLProtocol.setStubs([.init(statusCode: 200, body: GeminiTestSupport.responseBody(text: #"{"name":"Fern"}"#))], for: Self.host)
        let schema = GeminiSchema.object(properties: ["name": .string()], required: ["name"])

        let plant = try await generate(makeClient(maxOutputTokens: 2048), parts: [.inlineData(mimeType: "image/jpeg", data: "QUJD")], schema: schema)
        #expect(plant == Plant(name: "Fern"))

        let request = try #require(LLMMockURLProtocol.requests(for: Self.host).first)
        #expect(request.url?.absoluteString == "https://\(Self.host)/v1beta/models/gemini-3.8-flash:generateContent")
        #expect(request.value(forHTTPHeaderField: "x-goog-api-key") == "test-key")
        #expect(request.timeoutInterval == 120, "the configured timeout rides on the request, so an injected session honors it")

        let body = try #require(LLMTestSupport.jsonObject(request.httpBody))
        let contents = try #require(body["contents"] as? [[String: Any]])
        try #require(contents.count == 1)
        let parts = try #require(contents[0]["parts"] as? [[String: Any]])
        try #require(parts.count == 2)
        #expect(parts[0]["inlineData"] != nil, "media first")
        #expect(parts[1]["text"] as? String == "Name the plant.")
        let config = try #require(body["generationConfig"] as? [String: Any])
        #expect(config["response_mime_type"] as? String == "application/json")
        #expect(config["response_schema"] != nil)
        #expect(config["max_output_tokens"] as? Int == 2048)
    }

    @Test
    func `generateText sends the conversation as plain text`() async throws {
        LLMMockURLProtocol.setStubs([.init(statusCode: 200, body: GeminiTestSupport.responseBody(text: "hello"))], for: Self.host)
        let contents = [
            GeminiContent(parts: [.text("Be brief.")], role: .system),
            GeminiContent(parts: [.text("hi")], role: "user"),
        ]

        let reply = try await makeClient().generateText(label: "chat", contents: contents, temperature: 0.3, retryPolicy: nil, apiKey: "test-key")
        #expect(reply == "hello")

        let body = try #require(LLMTestSupport.jsonObject(LLMMockURLProtocol.requests(for: Self.host).first?.httpBody))
        let config = try #require(body["generationConfig"] as? [String: Any])
        #expect(config["response_mime_type"] as? String == "text/plain")
        #expect(config["max_output_tokens"] == nil, "no ceiling unless the configuration names one")
        #expect(body["system_instruction"] != nil)
    }

    @Test
    func `send decodes a structured result after a 503`() async throws {
        LLMMockURLProtocol.setStubs([.init(statusCode: 503, json: "{}"), .init(statusCode: 200, body: GeminiTestSupport.responseBody(text: #"{"name":"Fern"}"#))], for: Self.host)
        let client = makeClient()
        let recorder = LLMLogRecorder()

        let plant = try await recorder.record {
            try await client.send(Plant.self, label: "plant") { variant in
                try client.buildRequest(promptText: "Name the plant.", apiKey: "test-key", modelID: variant.modelID)
            }
        }

        #expect(plant == Plant(name: "Fern"))
        #expect(LLMMockURLProtocol.requestCount(for: Self.host) == 2)
        let success = recorder.entries(at: .notice).filter { $0.message.contains("succeeded") }
        #expect(success.count == 1)
        #expect(success.first?.category == "Gemini")
        #expect(success.first?.message.contains("(HTTP 200) after 2 attempts") == true)
    }

    @Test
    func `The success line carries the response ID and the token counts, thinking included`() async throws {
        let body = #"{"responseId":"resp-77","candidates":[{"content":{"parts":[{"text":"{\"name\":\"Fern\"}"}]},"finishReason":"STOP"}],"#
            + #""usageMetadata":{"promptTokenCount":120,"candidatesTokenCount":30,"thoughtsTokenCount":12}}"#
        LLMMockURLProtocol.setStubs([.init(statusCode: 200, json: body)], for: Self.host)
        let recorder = LLMLogRecorder()

        let plant = try await recorder.record { try await generate(makeClient()) }

        #expect(plant == Plant(name: "Fern"))
        let line = try #require(recorder.messages(at: .notice).first)
        #expect(line.hasPrefix("Gemini plant: gemini-3.8-flash succeeded in "))
        #expect(line.hasSuffix("(HTTP 200); request resp-77; tokens 120 in, 42 out"))
    }

    @Test
    func `A truncated response names the token limit and the usage`() async {
        let body = #"{"responseId":"resp-9","candidates":[{"content":{"parts":[{"text":"{\"na"}]},"finishReason":"MAX_TOKENS"}],"#
            + #""usageMetadata":{"promptTokenCount":50,"candidatesTokenCount":2048}}"#
        LLMMockURLProtocol.setStubs([.init(statusCode: 200, json: body)], for: Self.host)
        let recorder = LLMLogRecorder()

        await #expect(throws: GeminiError.self) {
            _ = try await recorder.record { try await generate(makeClient(maxOutputTokens: 2048)) }
        }
        #expect(recorder.messages(at: .warning) == ["Gemini response truncated (MAX_TOKENS) at maxOutputTokens 2048; request resp-9; tokens 50 in, 2048 out"])
        let summary = recorder.messages(at: .error)
        #expect(summary.count == 1)
        #expect(summary.first?.contains("gemini-3.8-flash failed after 1 attempt in ") == true)
        #expect(summary.first?.contains(": responseTruncated (HTTP 200, ") == true)
        #expect(summary.first?.contains("; request resp-9; tokens 50 in, 2048 out") == true)
    }

    @Test
    func `A cancelled request leaves as CancellationError, logs at info, and is not retried`() async {
        LLMMockURLProtocol.setStubs([.failure(.cancelled), .init(statusCode: 200, body: GeminiTestSupport.responseBody(text: "hello"))], for: Self.host)
        let recorder = LLMLogRecorder()

        await #expect(throws: CancellationError.self) {
            _ = try await recorder.record {
                try await makeClient().generateText(label: "chat", contents: [GeminiContent(parts: [.text("hi")])], temperature: 0.3, retryPolicy: nil, apiKey: "test-key")
            }
        }
        #expect(LLMMockURLProtocol.requestCount(for: Self.host) == 1)
        #expect(recorder.messages(at: .info) == ["Gemini API request cancelled"])
        #expect(recorder.messages(at: .error).isEmpty)
    }

    @Test
    func `A transport failure is retried with compressed images`() async throws {
        LLMMockURLProtocol.setStubs([.failure(.timedOut), .init(statusCode: 200, body: GeminiTestSupport.responseBody(text: "hello"))], for: Self.host)
        let client = makeClient()

        var compressed: [Bool] = []
        let reply = try await client.sendPlainText(label: "chat") { variant in
            compressed.append(variant.useCompressedImages)
            return try client.buildMultiTurnRequest(contents: [GeminiContent(parts: [.text("hi")])], apiKey: "test-key", modelID: variant.modelID)
        }

        #expect(reply == "hello")
        #expect(compressed == [false, true])
    }

    /// What a free-tier key meets most often: a 429 whose body names the wait.
    @Test
    func `A rate limit that names a long wait fails at once`() async {
        let body = #"{"error":{"code":429,"message":"Quota exceeded.","status":"RESOURCE_EXHAUSTED","details":[{"@type":"type.googleapis.com/google.rpc.RetryInfo","retryDelay":"37s"}]}}"#
        LLMMockURLProtocol.setStubs([.init(statusCode: 429, json: body), .init(statusCode: 200, body: GeminiTestSupport.responseBody(text: #"{"name":"Fern"}"#))], for: Self.host)
        let recorder = LLMLogRecorder()

        do {
            _ = try await recorder.record { try await generate(makeClient()) }
            Issue.record("Expected rateLimited")
        } catch let GeminiError.rateLimited(detail) {
            #expect(detail.retryAfter == 37, "the body's RetryInfo travels with the error")
            #expect(detail.providerMessage == "Quota exceeded.")
        } catch {
            Issue.record("Expected rateLimited, got \(error)")
        }
        #expect(LLMMockURLProtocol.requestCount(for: Self.host) == 1, "a retry before the time the API named is refused again")
        #expect(recorder.messages(at: .notice).contains { $0.contains("the server asks for 37s") })
        #expect(recorder.messages(at: .error).first?.contains("rateLimited (HTTP 429, ") == true)
        #expect(recorder.messages(at: .error).first?.contains("server asked to wait 37s") == true)
    }

    /// Gemini names the wait in the body of any error, not only a 429.
    @Test
    func `A server error that names a long wait in its body fails at once`() async {
        let body = #"{"error":{"code":503,"message":"Overloaded.","status":"UNAVAILABLE","details":[{"@type":"type.googleapis.com/google.rpc.RetryInfo","retryDelay":"37s"}]}}"#
        LLMMockURLProtocol.setStubs([.init(statusCode: 503, json: body), .init(statusCode: 200, body: GeminiTestSupport.responseBody(text: #"{"name":"Fern"}"#))], for: Self.host)
        let recorder = LLMLogRecorder()

        do {
            _ = try await recorder.record { try await generate(makeClient()) }
            Issue.record("Expected serverError(503)")
        } catch let GeminiError.serverError(code, detail) {
            #expect(code == 503)
            #expect(detail.retryAfter == 37)
        } catch {
            Issue.record("Expected serverError(503), got \(error)")
        }
        #expect(LLMMockURLProtocol.requestCount(for: Self.host) == 1, "a retry before the time the API named is refused again")
        #expect(recorder.messages(at: .notice).contains { $0.contains("the server asks for 37s") })
    }

    @Test
    func `A rate limit that names a short wait is retried after it`() async throws {
        let body = #"{"error":{"code":429,"message":"Quota exceeded.","status":"RESOURCE_EXHAUSTED","details":[{"@type":"type.googleapis.com/google.rpc.RetryInfo","retryDelay":"0.002s"}]}}"#
        LLMMockURLProtocol.setStubs([.init(statusCode: 429, json: body), .init(statusCode: 200, body: GeminiTestSupport.responseBody(text: #"{"name":"Fern"}"#))], for: Self.host)

        let plant = try await generate(makeClient())

        #expect(plant == Plant(name: "Fern"))
        #expect(LLMMockURLProtocol.requestCount(for: Self.host) == 2)
    }

    @Test
    func `A selection that is the fallback itself moves to another model when it is retired`() async throws {
        let defaults = LLMTestSupport.makeDefaults()
        defaults.set("gemini35FlashLite", forKey: "ai.geminiModel")
        let configuration = GeminiTestSupport.makeConfiguration(
            defaults: defaults,
            defaultModel: .gemini38Flash,
            fallbackModel: .gemini35FlashLite,
            availableModels: GeminiModel.current,
            apiBaseURL: "https://\(Self.host)/v1beta/models",
            retryPolicy: GeminiTestSupport.fast()
        )
        let client = GeminiAPIClient(configuration: configuration, session: LLMMockURLProtocol.makeSession())
        LLMMockURLProtocol.setStubs([
            .init(statusCode: 404, json: #"{"error":{"code":404,"message":"models/gemini-3.5-flash-lite is not found","status":"NOT_FOUND"}}"#),
            .init(statusCode: 200, body: GeminiTestSupport.responseBody(text: "hello")),
        ], for: Self.host)

        var seen: [String] = []
        let reply = try await client.sendPlainText(label: "test") { variant in
            seen.append(variant.modelID)
            return try client.buildRequest(promptText: "hi", apiKey: "test-key", modelID: variant.modelID)
        }

        #expect(reply == "hello")
        #expect(seen == ["gemini-3.5-flash-lite", "gemini-3.8-flash"], "the retry goes to another model, not to the one that failed")
        #expect(defaults.string(forKey: "ai.geminiModel") == "gemini38Flash")
    }

    @Test
    func `A 404 for a pinned model leaves the stored selection alone`() async {
        let defaults = LLMTestSupport.makeDefaults()
        defaults.set("gemini37Flash", forKey: "ai.geminiModel")
        let configuration = GeminiTestSupport.makeConfiguration(
            defaults: defaults,
            fallbackModel: .gemini35FlashLite,
            apiBaseURL: "https://\(Self.host)/v1beta/models",
            retryPolicy: GeminiTestSupport.fast(.minimal)
        )
        let client = GeminiAPIClient(configuration: configuration, session: LLMMockURLProtocol.makeSession())
        LLMMockURLProtocol.setStubs([.init(statusCode: 404, json: #"{"error":{"code":404,"message":"models/gemini-pinned is not found","status":"NOT_FOUND"}}"#)], for: Self.host)

        do {
            // The feature names its own model, whatever the loop suggests.
            _ = try await client.sendPlainText(label: "pinned") { _ in
                try client.buildRequest(promptText: "hi", apiKey: "test-key", modelID: "gemini-pinned")
            }
            Issue.record("Expected pinnedModelRetired")
        } catch let GeminiError.pinnedModelRetired(name) {
            #expect(name == "gemini-pinned", "the error names the model that failed")
        } catch {
            Issue.record("Expected pinnedModelRetired, got \(error)")
        }
        #expect(LLMMockURLProtocol.requestCount(for: Self.host) == 1)
        #expect(defaults.string(forKey: "ai.geminiModel") == "gemini37Flash")
    }

    private func makeRetirementClient(defaults: UserDefaults, policy: GeminiRetryPolicy = GeminiTestSupport.fast()) -> GeminiAPIClient {
        let configuration = GeminiTestSupport.makeConfiguration(
            defaults: defaults,
            defaultModel: .gemini38Flash,
            fallbackModel: .gemini35FlashLite,
            availableModels: GeminiModel.current,
            apiBaseURL: "https://\(Self.host)/v1beta/models",
            retryPolicy: policy
        )
        return GeminiAPIClient(configuration: configuration, session: LLMMockURLProtocol.makeSession())
    }

    private static let notFound = #"{"error":{"code":404,"message":"model is not found","status":"NOT_FOUND"}}"#

    @Test
    func `A retired custom ID with a slash resets the selection instead of counting as pinned`() async {
        let defaults = LLMTestSupport.makeDefaults()
        defaults.set("custom", forKey: "ai.geminiModel")
        defaults.set("tunedModels/my-model", forKey: "ai.geminiCustomModel")
        let client = makeRetirementClient(defaults: defaults, policy: GeminiTestSupport.fast(.minimal))
        LLMMockURLProtocol.setStubs([.init(statusCode: 404, json: Self.notFound)], for: Self.host)
        let recorder = LLMLogRecorder()

        do {
            _ = try await recorder.record {
                try await client.sendPlainText(label: "custom") { variant in
                    try client.buildRequest(promptText: "hi", apiKey: "test-key", modelID: variant.modelID)
                }
            }
            Issue.record("Expected modelRetired")
        } catch let GeminiError.modelRetired(name) {
            #expect(name == "tunedModels/my-model", "the whole ID after the base path, not its last component")
        } catch {
            Issue.record("Expected modelRetired, got \(error)")
        }
        #expect(defaults.string(forKey: "ai.geminiModel") == "gemini35FlashLite")
        #expect(!recorder.contains("my-model"))
        #expect(recorder.entries(at: .debug).contains { $0.privateDetail == "tunedModels/my-model" })
        #expect(recorder.entries.filter { $0.level != .debug }.allSatisfy { $0.privateDetail == nil })
    }

    @Test
    func `A 404 for a model an earlier call already moved off is retried, not pinned`() async throws {
        let defaults = LLMTestSupport.makeDefaults()
        let client = makeRetirementClient(defaults: defaults)
        LLMMockURLProtocol.setStubs([.init(statusCode: 404, json: Self.notFound), .init(statusCode: 200, body: GeminiTestSupport.responseBody(text: "hello"))], for: Self.host)
        _ = try await client.sendPlainText(label: "first") { variant in
            try client.buildRequest(promptText: "hi", apiKey: "test-key", modelID: variant.modelID)
        }
        #expect(defaults.string(forKey: "ai.geminiModel") == "gemini35FlashLite")

        // A second window's call built its request for 3.8 Flash before the reset landed.
        let url = try #require(URL(string: "https://\(Self.host)/v1beta/models/gemini-3.8-flash:generateContent"))
        let response = try #require(HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil))
        do {
            _ = try client.extractPlainTextResponse(data: Data(Self.notFound.utf8), httpResponse: response)
            Issue.record("Expected modelRetired")
        } catch let GeminiError.modelRetired(name) {
            #expect(name == "gemini-3.8-flash", "retried on the fallback like the first call, not reported as pinned")
        } catch {
            Issue.record("Expected modelRetired, got \(error)")
        }
        #expect(defaults.string(forKey: "ai.geminiModel") == "gemini35FlashLite", "the selection is not moved again")
    }

    @Test
    func `When the default and the fallback are both retired the selection does not swap back`() async {
        let defaults = LLMTestSupport.makeDefaults()
        let client = makeRetirementClient(defaults: defaults)
        LLMMockURLProtocol.setStubs([.init(statusCode: 404, json: Self.notFound), .init(statusCode: 404, json: Self.notFound)], for: Self.host)

        var seen: [String] = []
        do {
            _ = try await client.sendPlainText(label: "both gone") { variant in
                seen.append(variant.modelID)
                return try client.buildRequest(promptText: "hi", apiKey: "test-key", modelID: variant.modelID)
            }
            Issue.record("Expected modelRetired")
        } catch GeminiError.modelRetired {
        } catch {
            Issue.record("Expected modelRetired, got \(error)")
        }
        #expect(seen == ["gemini-3.8-flash", "gemini-3.5-flash-lite"])
        let selection = defaults.string(forKey: "ai.geminiModel")
        #expect(selection != "gemini38Flash" && selection != "gemini35FlashLite", "the selection moves on to a third model, not back to 3.8 Flash")
    }
}
