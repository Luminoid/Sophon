//
//  AnthropicRetryTests.swift
//  SophonAnthropicTests
//
//  End-to-end through the mock transport: overload and transport retries,
//  cancellation, the 413 path that re-encodes images smaller (once), the
//  retired-model fallback with persisted reset under both policies, and
//  paged model listing.
//

import Foundation
import SophonAnthropic
import SophonCore
import SophonTestSupport
import Testing

@MainActor @Suite(.serialized)
struct AnthropicRetryTests {
    private static let hello = #"{"content":[{"type":"text","text":"hello"}],"stop_reason":"end_turn"}"#
    private static let host = "api.anthropic.com"

    private static let unknownModel = #"{"type":"error","error":{"type":"not_found_error","message":"model: claude-opus-5"}}"#
    private static let fast = LLMRetryPolicy(maxAttempts: 3, baseDelay: 0.001, maxDelay: 0.002, usesJitter: false)

    private static var fastMinimal: LLMRetryPolicy {
        var policy = LLMRetryPolicy.minimal
        policy.baseDelay = 0.001
        policy.maxDelay = 0.002
        return policy
    }

    private func makeClient(defaults: UserDefaults? = nil, policy: LLMRetryPolicy = fast) -> AnthropicAPIClient {
        let configuration = AnthropicClientConfiguration(
            keychainAccount: "com.sophon.tests.anthropic.retry",
            defaults: defaults ?? LLMTestSupport.makeDefaults(),
            retryPolicy: policy
        )
        return AnthropicAPIClient(configuration: configuration, session: LLMMockURLProtocol.makeSession())
    }

    private func sendHi(_ client: AnthropicAPIClient, seen: ((LLMRequestVariant) -> Void)? = nil) async throws -> String {
        try await client.sendPlainText(label: "test") { variant in
            seen?(variant)
            return try client.buildRequest(promptText: "hi", apiKey: "k", modelID: variant.modelID)
        }
    }

    @Test
    func `529 overload is retried`() async throws {
        LLMMockURLProtocol.reset(host: Self.host)
        LLMMockURLProtocol.setStubs([
            .init(statusCode: 529, json: #"{"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#),
            .init(statusCode: 200, json: Self.hello),
        ], for: Self.host)
        let client = makeClient()

        let result = try await client.sendPlainText(label: "test") { variant in
            try client.buildRequest(promptText: "hi", apiKey: "k", modelID: variant.modelID)
        }

        #expect(result == "hello")
        #expect(LLMMockURLProtocol.requestCount(for: Self.host) == 2)
    }

    @Test
    func `413 retries with compressed images`() async throws {
        LLMMockURLProtocol.reset(host: Self.host)
        LLMMockURLProtocol.setStubs([.init(statusCode: 413, json: "{}"), .init(statusCode: 200, json: Self.hello)], for: Self.host)
        let client = makeClient()

        var compressed: [Bool] = []
        let result = try await client.sendPlainText(label: "test") { variant in
            compressed.append(variant.useCompressedImages)
            return try client.buildRequest(promptText: "hi", apiKey: "k", modelID: variant.modelID)
        }

        #expect(result == "hello")
        #expect(compressed == [false, true])
    }

    @Test
    func `A second 413 is final`() async {
        LLMMockURLProtocol.setStubs([.init(statusCode: 413, json: "{}")], for: Self.host)

        do {
            _ = try await sendHi(makeClient())
            Issue.record("Expected requestTooLarge")
        } catch AnthropicError.requestTooLarge {
            // expected
        } catch {
            Issue.record("Expected requestTooLarge, got \(error)")
        }
        #expect(LLMMockURLProtocol.requestCount(for: Self.host) == 2, "one retry with smaller images, never a third identical upload")
    }

    @Test
    func `Unknown model retries on the fallback and persists the reset`() async throws {
        let defaults = LLMTestSupport.makeDefaults()
        defaults.set("claudeOpus5", forKey: "ai.anthropicModel")
        LLMMockURLProtocol.setStubs([.init(statusCode: 404, json: Self.unknownModel), .init(statusCode: 200, json: Self.hello)], for: Self.host)

        var seen: [String] = []
        let result = try await sendHi(makeClient(defaults: defaults)) { seen.append($0.modelID) }

        #expect(result == "hello")
        #expect(seen == ["claude-opus-5", "claude-haiku-5-5"])
        #expect(defaults.string(forKey: "ai.anthropicModel") == "claudeHaiku55")
    }

    @Test
    func `Minimal policy fails on an unknown model but still persists the reset`() async {
        let defaults = LLMTestSupport.makeDefaults()
        defaults.set("claudeOpus5", forKey: "ai.anthropicModel")
        LLMMockURLProtocol.setStubs([.init(statusCode: 404, json: Self.unknownModel), .init(statusCode: 200, json: Self.hello)], for: Self.host)

        do {
            _ = try await sendHi(makeClient(defaults: defaults, policy: Self.fastMinimal))
            Issue.record("Expected modelRetired")
        } catch let AnthropicError.modelRetired(name) {
            #expect(name == "claude-opus-5")
        } catch {
            Issue.record("Expected modelRetired, got \(error)")
        }
        #expect(LLMMockURLProtocol.requestCount(for: Self.host) == 1, "no same-call retry under the minimal policy")
        #expect(defaults.string(forKey: "ai.anthropicModel") == "claudeHaiku55", "the next call still gets a model that answers")
    }

    @Test
    func `A feature's own model failing leaves the user's selection alone`() async {
        let defaults = LLMTestSupport.makeDefaults()
        defaults.set("claudeOpus5", forKey: "ai.anthropicModel")
        // "claude-opus-5" is the start of "claude-opus-5-5": the IDs are compared whole.
        let body = #"{"type":"error","error":{"type":"not_found_error","message":"model: claude-opus-5-5"}}"#
        LLMMockURLProtocol.setStubs([.init(statusCode: 404, json: body)], for: Self.host)
        let recorder = LLMLogRecorder()
        let client = makeClient(defaults: defaults, policy: Self.fastMinimal)

        do {
            _ = try await recorder.record {
                try await client.sendPlainText(label: "pinned") { _ in
                    try client.buildRequest(promptText: "hi", apiKey: "k", modelID: "claude-opus-5-5")
                }
            }
            Issue.record("Expected pinnedModelRetired")
        } catch let AnthropicError.pinnedModelRetired(name) {
            #expect(name == "claude-opus-5-5", "the error names the model that failed")
        } catch {
            Issue.record("Expected pinnedModelRetired, got \(error)")
        }
        #expect(LLMMockURLProtocol.requestCount(for: Self.host) == 1)
        #expect(defaults.string(forKey: "ai.anthropicModel") == "claudeOpus5")
        #expect(recorder.contains("the stored selection 'claude-opus-5' is kept"))
    }

    @Test
    func `A selection that is the fallback itself moves to another model when it is retired`() async throws {
        let defaults = LLMTestSupport.makeDefaults()
        defaults.set("claudeHaiku55", forKey: "ai.anthropicModel")
        let body = #"{"type":"error","error":{"type":"not_found_error","message":"model: claude-haiku-5-5"}}"#
        LLMMockURLProtocol.setStubs([.init(statusCode: 404, json: body), .init(statusCode: 200, json: Self.hello)], for: Self.host)

        var seen: [String] = []
        let result = try await sendHi(makeClient(defaults: defaults)) { seen.append($0.modelID) }

        #expect(result == "hello")
        #expect(seen == ["claude-haiku-5-5", "claude-sonnet-5-5"], "the retry goes to another model, not to the one that failed")
        #expect(defaults.string(forKey: "ai.anthropicModel") == "claudeSonnet55")
    }

    @Test
    func `A 401 is not retried`() async {
        LLMMockURLProtocol.setStubs(
            [.init(statusCode: 401, json: #"{"type":"error","error":{"type":"authentication_error","message":"API key is invalid."}}"#), .init(statusCode: 200, json: Self.hello)],
            for: Self.host
        )

        await #expect(throws: AnthropicError.self) {
            _ = try await sendHi(makeClient())
        }
        #expect(LLMMockURLProtocol.requestCount(for: Self.host) == 1)
    }

    @Test
    func `A cancelled request leaves as CancellationError, logs at info, and is not retried`() async {
        LLMMockURLProtocol.setStubs([.failure(.cancelled), .init(statusCode: 200, json: Self.hello)], for: Self.host)
        let recorder = LLMLogRecorder()

        await #expect(throws: CancellationError.self) {
            _ = try await recorder.record { try await sendHi(makeClient()) }
        }
        #expect(LLMMockURLProtocol.requestCount(for: Self.host) == 1)
        #expect(recorder.messages(at: .info) == ["Claude API request cancelled"])
        #expect(recorder.messages(at: .error).isEmpty)
    }

    @Test
    func `A transport failure is retried with compressed images`() async throws {
        LLMMockURLProtocol.setStubs([.failure(.timedOut), .init(statusCode: 200, json: Self.hello)], for: Self.host)

        var compressed: [Bool] = []
        let result = try await sendHi(makeClient()) { compressed.append($0.useCompressedImages) }

        #expect(result == "hello")
        #expect(compressed == [false, true])
    }

    @Test
    func `A gateway echoing a listing credential cannot expose it in debug detail`() async {
        let recorder = LLMLogRecorder()
        let body = #"{"error":{"type":"api_error","message":"Invalid value orchard-897-natural"}}"#
        LLMMockURLProtocol.setStubs([.init(statusCode: 500, json: body)], for: Self.host)

        await #expect(throws: AnthropicError.self) {
            _ = try await recorder.record { try await makeClient().listModels(apiKey: "orchard-897-natural") }
        }
        #expect(recorder.contains("HTTP 500"))
        #expect(!recorder.containsAnywhere("orchard-897-natural"))
    }

    @Test
    func `Listing stops after ten pages`() async throws {
        // The one stub repeats, so every page names a next one.
        LLMMockURLProtocol.setStubs([.init(statusCode: 200, json: #"{"data":[{"id":"claude-x"}],"has_more":true,"last_id":"claude-x"}"#)], for: Self.host)

        let models = try await makeClient().listModels(apiKey: "test-key")

        #expect(models.count == 10)
        #expect(LLMMockURLProtocol.requestCount(for: Self.host) == 10)
    }

    @Test
    func `A listing that answers with an unknown model never resets the selection`() async {
        let defaults = LLMTestSupport.makeDefaults()
        defaults.set("claudeOpus5", forKey: "ai.anthropicModel")
        LLMMockURLProtocol.setStubs([.init(statusCode: 404, json: Self.unknownModel)], for: Self.host)

        do {
            _ = try await makeClient(defaults: defaults).listModels(apiKey: "test-key")
            Issue.record("Expected a 404")
        } catch let AnthropicError.serverError(code, _) {
            #expect(code == 404)
        } catch {
            Issue.record("Expected serverError(404), got \(error)")
        }
        #expect(defaults.string(forKey: "ai.anthropicModel") == "claudeOpus5")
    }

    @Test
    func `Model listing follows pagination`() async throws {
        let client = makeClient()
        LLMMockURLProtocol.reset(host: Self.host)
        LLMMockURLProtocol.setStubs([
            .init(statusCode: 200, json: #"{"data":[{"id":"claude-opus-5","display_name":"Claude Opus 5","max_input_tokens":1000000,"max_tokens":128000}],"has_more":true,"last_id":"claude-opus-5"}"#),
            .init(statusCode: 200, json: #"{"data":[{"id":"claude-haiku-4-5","display_name":"Claude Haiku 4.5"}],"has_more":false,"last_id":"claude-haiku-4-5"}"#),
        ], for: Self.host)

        // The explicit-key overload keeps the test out of the Keychain, which the
        // simulator test host cannot write to.
        let models = try await client.listModels(apiKey: "test-key")

        #expect(models.map(\.id) == ["claude-opus-5", "claude-haiku-4-5"])
        #expect(models.first?.inputTokenLimit == 1_000_000)
        #expect(models.first?.outputTokenLimit == 128_000)
        let requests = LLMMockURLProtocol.requests(for: Self.host)
        #expect(requests.count == 2)
        #expect(requests.first?.url?.absoluteString == "https://api.anthropic.com/v1/models?limit=1000")
        #expect(requests.last?.url?.absoluteString.contains("after_id=claude-opus-5") == true)
        #expect(requests.first?.value(forHTTPHeaderField: "x-api-key") == "test-key")
    }

    @Test
    func `A server-supplied page cursor is query-encoded`() async throws {
        let client = makeClient()
        LLMMockURLProtocol.reset(host: Self.host)
        LLMMockURLProtocol.setStubs([
            .init(statusCode: 200, json: #"{"data":[{"id":"a"}],"has_more":true,"last_id":"odd id&x=1"}"#),
            .init(statusCode: 200, json: #"{"data":[{"id":"b"}],"has_more":false,"last_id":"b"}"#),
        ], for: Self.host)

        _ = try await client.listModels(apiKey: "test-key")

        let second = try #require(LLMMockURLProtocol.requests(for: Self.host).last?.url)
        let items = URLComponents(url: second, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(items.first { $0.name == "after_id" }?.value == "odd id&x=1")
        #expect(second.absoluteString.contains("after_id=odd%20id%26x%3D1"))
    }
}
