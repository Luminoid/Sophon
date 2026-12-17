//
//  OpenAIRetryTests.swift
//  SophonOpenAITests
//
//  End-to-end through the mock transport: transient and transport retries,
//  cancellation, the retired-model fallback with persisted reset under both
//  policies, the plain-404 no-reset path, and model listing (including
//  OpenRouter's free filter).
//

import Foundation
import SophonCore
import SophonOpenAI
import SophonTestSupport
import Testing

@MainActor @Suite(.serialized)
struct OpenAIRetryTests {
    private static let hello = #"{"choices":[{"message":{"role":"assistant","content":"hello"},"finish_reason":"stop"}]}"#
    private static let groqHost = "api.groq.com"
    private static let routerHost = "openrouter.ai"

    private static let fast = LLMRetryPolicy(maxAttempts: 3, baseDelay: 0.001, maxDelay: 0.002, usesJitter: false)

    private static var fastMinimal: LLMRetryPolicy {
        var policy = LLMRetryPolicy.minimal
        policy.baseDelay = 0.001
        policy.maxDelay = 0.002
        return policy
    }

    private func makeGroq(defaults: UserDefaults? = nil, policy: LLMRetryPolicy = fast) -> GroqAPIClient {
        let configuration = GroqClientConfiguration(
            keychainAccount: "com.sophon.tests.groq",
            defaults: defaults ?? LLMTestSupport.makeDefaults(),
            retryPolicy: policy
        )
        return GroqAPIClient(configuration: configuration, session: LLMMockURLProtocol.makeSession())
    }

    @Test
    func `Transient 503 is retried and succeeds`() async throws {
        LLMMockURLProtocol.reset(host: Self.groqHost)
        LLMMockURLProtocol.setStubs([.init(statusCode: 503, json: "{}"), .init(statusCode: 200, json: Self.hello)], for: Self.groqHost)
        let client = makeGroq()

        let result = try await client.sendPlainText(label: "test") { variant in
            try client.buildRequest(promptText: "hi", apiKey: "k", modelID: variant.modelID)
        }

        #expect(result == "hello")
        #expect(LLMMockURLProtocol.requestCount(for: Self.groqHost) == 2)
    }

    /// OpenRouter reports a provider that failed upstream inside a 200.
    @Test
    func `An upstream error inside a 200 body is retried like the status it names`() async throws {
        LLMMockURLProtocol.reset(host: Self.groqHost)
        LLMMockURLProtocol.setStubs([
            .init(statusCode: 200, json: #"{"error":{"code":502,"message":"Provider returned error"}}"#),
            .init(statusCode: 200, json: Self.hello),
        ], for: Self.groqHost)
        let client = makeGroq()

        let result = try await client.sendPlainText(label: "test") { variant in
            try client.buildRequest(promptText: "hi", apiKey: "k", modelID: variant.modelID)
        }

        #expect(result == "hello")
        #expect(LLMMockURLProtocol.requestCount(for: Self.groqHost) == 2)
    }

    @Test(arguments: [
        ("ModelNotOpen", "Your account PRIVATE has not activated the model doubao-seed-2-1-turbo-260628."),
        ("InvalidEndpointOrModel.NotFound", "The model or endpoint doubao-seed-2-2-turbo-261215 does not exist or you do not have access to it."),
        ("InvalidEndpointOrModel.ModelIDAccessDisabled", "Please use a custom endpoint ID instead."),
    ])
    func `Ark access failures preserve the selected model and never try a fallback`(code: String, message: String) async throws {
        let host = "ark.cn-beijing.volces.com"
        let body = #"{"error":{"code":"\#(code)","type":"NotFound","message":"\#(message)"}}"#
        LLMMockURLProtocol.setStubs([.init(statusCode: 404, json: body, headers: ["x-request-id": "ark-request"])], for: host)
        let configuration = DoubaoClientConfiguration(keychainAccount: "com.sophon.tests.doubao", defaults: LLMTestSupport.makeDefaults())
        let client = DoubaoAPIClient(configuration: configuration, session: LLMMockURLProtocol.makeSession())
        let selected: DoubaoModel = code == "ModelNotOpen" ? .seed21Turbo : .seed22Turbo
        client.modelStore.select(selected)
        let recorder = LLMLogRecorder()

        do {
            _ = try await recorder.record {
                try await client.sendPlainText(label: "chat") { variant in
                    try client.buildRequest(promptText: "hello", apiKey: "test-key", modelID: variant.modelID)
                }
            }
            Issue.record("Expected an access error")
        } catch let error as OpenAIError {
            guard case let .invalidRequest(reason) = error else {
                Issue.record("Unexpected error \(error)")
                return
            }
            #expect(!error.isRetryable)
            #expect(!reason.isEmpty && !reason.contains("openai.error.") && !reason.contains("PRIVATE"))
        }
        #expect(LLMMockURLProtocol.requestCount(for: host) == 1)
        #expect(client.modelStore.current == selected)
        #expect(configuration.defaults.string(forKey: configuration.modelDefaultsKey) == selected.storageKey)
        #expect(recorder.contains(code))
        #expect(recorder.contains("ark-request"))
        #expect(!recorder.containsAnywhere("PRIVATE"))
    }

    @Test
    func `Unknown model retries on the fallback and persists the reset`() async throws {
        let defaults = LLMTestSupport.makeDefaults()
        defaults.set("gptOSS120B", forKey: "ai.groqModel")
        LLMMockURLProtocol.reset(host: Self.groqHost)
        LLMMockURLProtocol.setStubs([
            .init(statusCode: 404, json: #"{"error":{"message":"The model does not exist","code":"model_not_found"}}"#),
            .init(statusCode: 200, json: Self.hello),
        ], for: Self.groqHost)
        let client = makeGroq(defaults: defaults)

        var seen: [String] = []
        let result = try await client.sendPlainText(label: "test") { variant in
            seen.append(variant.modelID)
            return try client.buildRequest(promptText: "hi", apiKey: "k", modelID: variant.modelID)
        }

        #expect(result == "hello")
        #expect(seen == ["openai/gpt-oss-120b", GroqModel.recommendedFallback.modelID])
        #expect(defaults.string(forKey: "ai.groqModel") == GroqModel.recommendedFallback.storageKey)
    }

    @Test
    func `Minimal policy fails on an unknown model but still persists the reset`() async {
        let defaults = LLMTestSupport.makeDefaults()
        defaults.set("gptOSS120B", forKey: "ai.groqModel")
        LLMMockURLProtocol.setStubs([
            .init(statusCode: 404, json: #"{"error":{"message":"The model does not exist","code":"model_not_found"}}"#),
            .init(statusCode: 200, json: Self.hello),
        ], for: Self.groqHost)
        let client = makeGroq(defaults: defaults, policy: Self.fastMinimal)

        do {
            _ = try await client.sendPlainText(label: "test") { variant in
                try client.buildRequest(promptText: "hi", apiKey: "k", modelID: variant.modelID)
            }
            Issue.record("Expected modelRetired")
        } catch let OpenAIError.modelRetired(name) {
            #expect(name == "openai/gpt-oss-120b")
        } catch {
            Issue.record("Expected modelRetired, got \(error)")
        }
        #expect(LLMMockURLProtocol.requestCount(for: Self.groqHost) == 1, "no same-call retry under the minimal policy")
        #expect(defaults.string(forKey: "ai.groqModel") == GroqModel.recommendedFallback.storageKey, "the next call still gets a model that answers")
    }

    @Test
    func `A feature's own model failing leaves the user's selection alone`() async {
        let defaults = LLMTestSupport.makeDefaults()
        defaults.set("gptOSS120B", forKey: "ai.groqModel")
        // The wording names no model, and the pinned ID begins with the stored one:
        // only the request that was sent says which model failed.
        LLMMockURLProtocol.setStubs([.init(statusCode: 404, json: #"{"error":{"message":"Model Not Exist","type":"invalid_request_error"}}"#)], for: Self.groqHost)
        let recorder = LLMLogRecorder()
        let client = makeGroq(defaults: defaults, policy: Self.fastMinimal)

        do {
            _ = try await recorder.record {
                try await client.sendPlainText(label: "pinned") { _ in
                    try client.buildRequest(promptText: "hi", apiKey: "k", modelID: "openai/gpt-oss-120b-preview")
                }
            }
            Issue.record("Expected pinnedModelRetired")
        } catch let OpenAIError.pinnedModelRetired(name) {
            #expect(name == "openai/gpt-oss-120b-preview", "the error names the model that failed")
        } catch {
            Issue.record("Expected pinnedModelRetired, got \(error)")
        }
        #expect(defaults.string(forKey: "ai.groqModel") == "gptOSS120B")
        #expect(recorder.contains("the stored selection 'openai/gpt-oss-120b' is kept"))
    }

    @Test
    func `A pinned model that is gone is not retried on the fallback`() async {
        // The default policy retries a retired selection on the fallback model. A
        // request that names its own model would only send the same one again.
        let defaults = LLMTestSupport.makeDefaults()
        defaults.set("gptOSS120B", forKey: "ai.groqModel")
        LLMMockURLProtocol.setStubs([
            .init(statusCode: 404, json: #"{"error":{"message":"The model `a-pinned-model` does not exist","code":"model_not_found"}}"#),
            .init(statusCode: 200, json: Self.hello),
        ], for: Self.groqHost)
        let client = makeGroq(defaults: defaults)

        do {
            _ = try await client.sendPlainText(label: "pinned") { _ in
                try client.buildRequest(promptText: "hi", apiKey: "k", modelID: "a-pinned-model")
            }
            Issue.record("Expected pinnedModelRetired")
        } catch OpenAIError.pinnedModelRetired {
            // expected
        } catch {
            Issue.record("Expected pinnedModelRetired, got \(error)")
        }
        #expect(LLMMockURLProtocol.requestCount(for: Self.groqHost) == 1)
        #expect(defaults.string(forKey: "ai.groqModel") == "gptOSS120B")
    }

    @Test
    func `A rate limit that names a long wait fails at once`() async {
        LLMMockURLProtocol.setStubs([
            .init(statusCode: 429, json: #"{"error":{"message":"Rate limit reached","type":"rate_limit_error"}}"#, headers: ["Retry-After": "37"]),
            .init(statusCode: 200, json: Self.hello),
        ], for: Self.groqHost)
        let client = makeGroq()

        do {
            _ = try await client.sendPlainText(label: "test") { variant in
                try client.buildRequest(promptText: "hi", apiKey: "k", modelID: variant.modelID)
            }
            Issue.record("Expected rateLimited")
        } catch OpenAIError.rateLimited {
            // expected
        } catch {
            Issue.record("Expected rateLimited, got \(error)")
        }
        #expect(LLMMockURLProtocol.requestCount(for: Self.groqHost) == 1, "a retry before the time the server named is refused again")
    }

    @Test
    func `A 401 is not retried`() async {
        LLMMockURLProtocol.setStubs([.init(statusCode: 401, json: #"{"error":{"message":"Invalid API Key","code":"invalid_api_key"}}"#), .init(statusCode: 200, json: Self.hello)], for: Self.groqHost)
        let client = makeGroq()

        await #expect(throws: OpenAIError.self) {
            _ = try await client.sendPlainText(label: "test") { variant in
                try client.buildRequest(promptText: "hi", apiKey: "k", modelID: variant.modelID)
            }
        }
        #expect(LLMMockURLProtocol.requestCount(for: Self.groqHost) == 1)
    }

    @Test
    func `A cancelled request leaves as CancellationError, logs at info, and is not retried`() async {
        LLMMockURLProtocol.setStubs([.failure(.cancelled), .init(statusCode: 200, json: Self.hello)], for: Self.groqHost)
        let recorder = LLMLogRecorder()
        let client = makeGroq()

        await #expect(throws: CancellationError.self) {
            _ = try await recorder.record {
                try await client.sendPlainText(label: "test") { variant in
                    try client.buildRequest(promptText: "hi", apiKey: "k", modelID: variant.modelID)
                }
            }
        }
        #expect(LLMMockURLProtocol.requestCount(for: Self.groqHost) == 1)
        #expect(recorder.messages(at: .info) == ["Groq API request cancelled"])
        #expect(recorder.messages(at: .error).isEmpty)
    }

    @Test
    func `A transport failure is retried with compressed images`() async throws {
        LLMMockURLProtocol.setStubs([.failure(.networkConnectionLost), .init(statusCode: 200, json: Self.hello)], for: Self.groqHost)
        let recorder = LLMLogRecorder()
        let client = makeGroq()

        var compressed: [Bool] = []
        let result = try await recorder.record {
            try await client.sendPlainText(label: "test") { variant in
                compressed.append(variant.useCompressedImages)
                return try client.buildRequest(promptText: "hi", apiKey: "k", modelID: variant.modelID)
            }
        }

        #expect(result == "hello")
        #expect(compressed == [false, true])
        let failure = recorder.entries(at: .error).first
        #expect(failure?.message.hasPrefix("Groq API request failed (POST, ") == true)
        #expect(failure?.message.hasSuffix("[NSURLErrorDomain -1005]") == true, "the URLError code, never its localized text")
        #expect(failure?.category == "OpenAI")
        #expect(recorder.messages(at: .notice).first?.contains("succeeded") == true)
    }

    @Test
    func `A gateway status is retried`() async throws {
        LLMMockURLProtocol.setStubs([.init(statusCode: 524, json: "<html>A timeout occurred</html>"), .init(statusCode: 200, json: Self.hello)], for: Self.groqHost)
        let client = makeGroq()

        let result = try await client.sendPlainText(label: "test") { variant in
            try client.buildRequest(promptText: "hi", apiKey: "k", modelID: variant.modelID)
        }

        #expect(result == "hello")
        #expect(LLMMockURLProtocol.requestCount(for: Self.groqHost) == 2)
    }

    @Test
    func `A plain 404 fails without touching the selection`() async throws {
        let defaults = LLMTestSupport.makeDefaults()
        defaults.set("gptOSS120B", forKey: "ai.groqModel")
        LLMMockURLProtocol.reset(host: Self.groqHost)
        LLMMockURLProtocol.setStubs([.init(statusCode: 404, json: "{}")], for: Self.groqHost)
        let client = makeGroq(defaults: defaults)

        var caught: OpenAIError?
        do {
            _ = try await client.sendPlainText(label: "test") { variant in
                try client.buildRequest(promptText: "hi", apiKey: "k", modelID: variant.modelID)
            }
        } catch let error as OpenAIError {
            caught = error
        }

        guard case .serverError(404, _)? = caught else {
            Issue.record("Expected serverError(404), got \(String(describing: caught))")
            return
        }
        #expect(LLMMockURLProtocol.requestCount(for: Self.groqHost) == 1)
        #expect(defaults.string(forKey: "ai.groqModel") == "gptOSS120B")
    }

    @Test
    func `413 retries once with compressed images and never re-sends an identical body`() async throws {
        LLMMockURLProtocol.reset(host: Self.groqHost)
        LLMMockURLProtocol.setStubs([.init(statusCode: 413, json: "{}"), .init(statusCode: 200, json: Self.hello)], for: Self.groqHost)
        let client = makeGroq()

        var compressed: [Bool] = []
        let result = try await client.sendPlainText(label: "test") { variant in
            compressed.append(variant.useCompressedImages)
            return try client.buildRequest(promptText: "hi", apiKey: "k", modelID: variant.modelID)
        }
        #expect(result == "hello")
        #expect(compressed == [false, true])

        LLMMockURLProtocol.reset(host: Self.groqHost)
        LLMMockURLProtocol.setStubs([.init(statusCode: 413, json: "{}")], for: Self.groqHost)
        var caught: OpenAIError?
        do {
            _ = try await client.sendPlainText(label: "test") { variant in
                try client.buildRequest(promptText: "hi", apiKey: "k", modelID: variant.modelID)
            }
        } catch let error as OpenAIError {
            caught = error
        }
        guard case .requestTooLarge? = caught else {
            Issue.record("Expected requestTooLarge, got \(String(describing: caught))")
            return
        }
        #expect(LLMMockURLProtocol.requestCount(for: Self.groqHost) == 2)
    }

    @Test
    func `Model listing decodes ids and OpenRouter filters free ones`() async throws {
        let router = OpenRouterAPIClient(
            configuration: OpenRouterClientConfiguration(keychainAccount: "com.sophon.tests.openRouter", defaults: LLMTestSupport.makeDefaults()),
            session: LLMMockURLProtocol.makeSession()
        )
        LLMMockURLProtocol.reset(host: Self.routerHost)
        let listing = #"{"data":[{"id":"openrouter/auto","name":"Auto"},{"id":"nvidia/nemotron-3.5-lightning:free","name":"Nemotron","context_length":1000000}]}"#
        LLMMockURLProtocol.setStubs([.init(statusCode: 200, json: listing)], for: Self.routerHost)

        // The explicit-key overload keeps the test out of the Keychain, which the
        // simulator test host cannot write to.
        let all = try await router.listModels(apiKey: "test-key")
        #expect(all.map(\.id) == ["openrouter/auto", "nvidia/nemotron-3.5-lightning:free"])
        #expect(all.last?.inputTokenLimit == 1_000_000)
        let first = LLMMockURLProtocol.requests(for: Self.routerHost).first
        #expect(first?.url?.absoluteString == "https://openrouter.ai/api/v1/models")
        #expect(first?.httpMethod == "GET")
        #expect(first?.value(forHTTPHeaderField: "Authorization") == "Bearer test-key")

        let free = try await router.listFreeModels(apiKey: "test-key")
        #expect(free.map(\.id) == ["nvidia/nemotron-3.5-lightning:free"])
    }

    @Test
    func `Model listings read DeepSeek and Mistral context limits and prefer context_length`() async throws {
        let listing = """
        {"data":[
          {"id":"deepseek-flash","context_window":1048576},
          {"id":"mistral-small-latest","max_context_length":262144},
          {"id":"gateway","context_length":12345,"context_window":23456,"max_context_length":34567},
          {"id":"unknown","context_window":"variable","max_context_length":0}
        ]}
        """
        LLMMockURLProtocol.setStubs([.init(statusCode: 200, json: listing)], for: Self.groqHost)

        let models = try await makeGroq().listModels(apiKey: "test-key")
        #expect(models.map(\.inputTokenLimit) == [1_048_576, 262_144, 12345, nil])
        #expect(DeepSeekModel.current.allSatisfy { $0.info.contextWindow == 1_048_576 })
    }

    @Test
    func `A listing that answers with an unknown model never resets the selection`() async {
        let defaults = LLMTestSupport.makeDefaults()
        defaults.set("gptOSS120B", forKey: "ai.groqModel")
        LLMMockURLProtocol.setStubs([.init(statusCode: 404, json: #"{"error":{"message":"The model does not exist","code":"model_not_found"}}"#)], for: Self.groqHost)

        do {
            _ = try await makeGroq(defaults: defaults).listModels(apiKey: "test-key")
            Issue.record("Expected a 404")
        } catch let OpenAIError.serverError(code, _) {
            #expect(code == 404)
        } catch {
            Issue.record("Expected serverError(404), got \(error)")
        }
        #expect(defaults.string(forKey: "ai.groqModel") == "gptOSS120B")
    }
}
