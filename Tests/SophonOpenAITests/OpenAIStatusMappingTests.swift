//
//  OpenAIStatusMappingTests.swift
//  SophonOpenAITests
//
//  What an error status amounts to across nine providers that share a wire
//  and little else: the many meanings of a 403, validation errors, quota
//  codes, error bodies in every shape, which model a 404 is about, and what
//  reaches the log.
//

import Foundation
import Security
import SophonCore
import SophonTestSupport
import Testing
@testable import SophonOpenAI

@MainActor
struct OpenAIStatusMappingTests {
    private func makeGroq(defaults: UserDefaults = LLMTestSupport.makeDefaults()) -> GroqAPIClient {
        GroqAPIClient(configuration: GroqClientConfiguration(keychainAccount: "com.sophon.tests.groq", defaults: defaults))
    }

    private func makeOpenAI() -> OpenAIAPIClient {
        OpenAIAPIClient(configuration: OpenAIClientConfiguration(keychainAccount: "com.sophon.tests.openAI", defaults: LLMTestSupport.makeDefaults()))
    }

    private func makeMistral() -> MistralAPIClient {
        MistralAPIClient(configuration: MistralClientConfiguration(keychainAccount: "com.sophon.tests.mistral", defaults: LLMTestSupport.makeDefaults()))
    }

    /// The error `client` throws for `body` at `status`; the lines it logs go to `recorder`.
    private func error(
        recording recorder: LLMLogRecorder = LLMLogRecorder(),
        _ client: OpenAICompatibleClient<some OpenAICompatibleModel>,
        status: Int,
        body: String,
        headers: [String: String]? = nil
    ) -> OpenAIError? {
        recorder.record {
            do {
                _ = try client.extractPlainTextResponse(data: Data(body.utf8), httpResponse: LLMTestSupport.makeHTTPResponse(status: status, headers: headers))
                Issue.record("Expected HTTP \(status) to throw")
            } catch let error as OpenAIError {
                return error
            } catch {
                Issue.record("Unexpected error \(error)")
            }
            return nil
        }
    }

    // MARK: - API Key

    @Test
    func `A missing key and an unreadable one are different errors`() throws {
        #expect(try GroqAPIClient.apiKey(from: .stored("abc"), provider: "Groq") == "abc")
        #expect(throws: OpenAIError.self) { _ = try GroqAPIClient.apiKey(from: .missing, provider: "Groq") }
        do {
            _ = try GroqAPIClient.apiKey(from: .inaccessible(errSecInteractionNotAllowed), provider: "Groq")
            Issue.record("Expected apiKeyInaccessible")
        } catch let OpenAIError.apiKeyInaccessible(status) {
            #expect(status == errSecInteractionNotAllowed)
        }
        do {
            _ = try GroqAPIClient.apiKey(from: .missing, provider: "Groq")
        } catch let OpenAIError.apiKeyMissing(provider) {
            #expect(provider == "Groq")
        }
    }

    @Test
    func `A rejected key is logged by type and code, never by the message that echoes it`() {
        // OpenAI and DeepSeek both quote part of the rejected key back.
        let bodies = [
            #"{"error":{"message":"Incorrect API key provided: sk-proj-********************wxyz. You can find your API key at https://platform.openai.com/account/api-keys.","#
                + #""type":"invalid_request_error","param":null,"code":"invalid_api_key"}}"#,
            #"{"error":{"message":"Authentication Fails, Your api key: ****wxyz is invalid","type":"authentication_error","param":null,"code":"invalid_request_error"}}"#,
        ]
        for body in bodies {
            let recorder = LLMLogRecorder()
            if case .invalidAPIKey(provider: "Groq")? = error(recording: recorder, makeGroq(), status: 401, body: body) {} else {
                Issue.record("Expected invalidAPIKey")
            }
            #expect(recorder.entries.count == 1)
            #expect(recorder.messages(at: .error).first?.hasPrefix("Groq API key rejected (HTTP 401, ") == true)
            #expect(!recorder.containsAnywhere("wxyz"), "no part of the key reaches a log line, public or private")
            #expect(!recorder.containsAnywhere("sk-proj"))
        }
    }

    @Test
    func `Credential errors at either level of a 2xx body never log or return the echoed key`() {
        let bodies = [
            #"{"error":{"code":400,"type":"invalid_api_key","message":"Bad credential sk-test-secret"}}"#,
            #"{"error":{"code":401,"message":"Bad credential sk-test-secret"}}"#,
            #"{"choices":[{"error":{"code":"403","message":"Bad API key sk-test-secret"}}]}"#,
            #"{"error":{"code":"invalid_api_key","message":"Bad credential sk-test-secret"}}"#,
            #"{"choices":[{"error":{"type":"authentication_error","message":"Rejected sk-test-secret"}}]}"#,
        ]
        for body in bodies {
            let recorder = LLMLogRecorder()
            let result = error(recording: recorder, makeGroq(), status: 200, body: body)
            #expect(result?.kind == .invalidAPIKey)
            #expect(result?.detail == nil)
            #expect(!recorder.containsAnywhere("sk-test-secret"))
        }
    }

    @Test
    func `An ambiguous 403 or a rate limit can echo a key without rejecting it`() {
        for (code, message) in [(403, "Denied sk-test-secret"), (429, "Rate limit for API key sk-test-secret")] {
            let body = #"{"error":{"code":\#(code),"message":"\#(message)"}}"#
            let recorder = LLMLogRecorder()
            let result = error(recording: recorder, makeGroq(), status: 200, body: body)
            guard case let .serverError(status, detail)? = result else {
                Issue.record("Expected serverError(\(code))")
                return
            }
            #expect(status == code)
            #expect(detail.providerMessage == nil)
            #expect(!recorder.containsAnywhere("sk-test-secret"))
        }
    }

    @Test
    func `A 401 with no readable body is still a rejected key`() {
        let recorder = LLMLogRecorder()
        if case .invalidAPIKey? = error(recording: recorder, makeGroq(), status: 401, body: "") {} else {
            Issue.record("Expected invalidAPIKey")
        }
        #expect(recorder.messages(at: .error) == ["Groq API key rejected (HTTP 401, no error body)"])
    }

    // MARK: - 403

    @Test(arguments: [
        #"{"error":{"message":"Invalid API Key","type":"invalid_request_error","code":"invalid_api_key"}}"#,
        #"{"type":"error","error":{"type":"permission_error","message":"Not allowed for this credential"}}"#,
        #"{"detail":"Invalid API Key"}"#,
        "",
        "<html>Forbidden</html>",
    ])
    func `A 403 that blames the credential, or says nothing, is a rejected key`(body: String) {
        if case .invalidAPIKey? = error(makeGroq(), status: 403, body: body) {} else {
            Issue.record("Expected invalidAPIKey for \(body)")
        }
    }

    @Test(arguments: [
        (
            #"{"error":{"message":"Country, region, or territory not supported","type":"request_forbidden","code":"unsupported_country_region_territory"}}"#,
            "Country, region, or territory not supported"
        ),
        (#"{"error":{"code":"Endpoint.AccessDenied","message":"Workspace endpoint access denied."}}"#, "Workspace endpoint access denied."),
        (#"{"error":{"code":"1220","message":"You do not have access to this model on your plan."}}"#, "You do not have access to this model on your plan."),
    ])
    func `A 403 about a region or a plan is a denied request, with the provider's words`(body: String, message: String) {
        guard case let .invalidRequest(carried)? = error(makeGroq(), status: 403, body: body) else {
            Issue.record("Expected invalidRequest for \(body)")
            return
        }
        #expect(carried == message)
    }

    @Test
    func `A 403 for an exhausted free tier is insufficient quota`() {
        let body = #"{"error":{"code":"AllocationQuota.FreeTierOnly","message":"The free tier of the model has been exhausted."}}"#
        if case .insufficientQuota? = error(makeGroq(), status: 403, body: body) {} else {
            Issue.record("Expected insufficientQuota")
        }
    }

    @Test(arguments: ["content_policy_violation", "moderation_flagged", "refusal"])
    func `A 403 for a moderation verdict is blocked content`(code: String) {
        let recorder = LLMLogRecorder()
        let body = #"{"error":{"message":"Your input was flagged: the user wrote something private.","code":"\#(code)"}}"#
        if case .contentBlocked("content_filter")? = error(recording: recorder, makeGroq(), status: 403, body: body) {} else {
            Issue.record("Expected contentBlocked for \(code)")
        }
        #expect(!recorder.containsAnywhere("something private"), "a moderation message may quote the input")
    }

    // MARK: - Validation and Quota

    @Test
    func `A 422 is an invalid request with the provider's message`() {
        let deepSeek = #"{"error":{"message":"Invalid max_tokens value","type":"invalid_request_error","code":"invalid_request_error"}}"#
        guard case let .invalidRequest(message)? = error(makeGroq(), status: 422, body: deepSeek) else {
            Issue.record("Expected invalidRequest")
            return
        }
        #expect(message == "Invalid max_tokens value")

        let mistral = #"{"detail":[{"type":"extra_forbidden","loc":["body","foo"],"msg":"Extra inputs are not permitted"},{"type":"missing","msg":"Field required"}]}"#
        guard case let .invalidRequest(issues)? = error(makeGroq(), status: 422, body: mistral) else {
            Issue.record("Expected invalidRequest from a Mistral validation body")
            return
        }
        #expect(issues == "Extra inputs are not permitted; Field required")
    }

    @Test
    func `A 422 that mentions a model never resets the selection`() {
        let defaults = LLMTestSupport.makeDefaults()
        defaults.set("gptOSS120B", forKey: "ai.groqModel")
        let body = #"{"error":{"message":"Invalid model parameter","code":"model_not_found"}}"#
        if case .invalidRequest? = error(makeGroq(defaults: defaults), status: 422, body: body) {} else {
            Issue.record("Expected invalidRequest")
        }
        #expect(defaults.string(forKey: "ai.groqModel") == "gptOSS120B")
    }

    @Test(arguments: [
        #"{"object":"error","message":"You need a subscription to access this API.","code":"2314","type":"billing_no_api_budget_configured","raw_status_code":402}"#,
        #"{"error":{"code":2314}}"#,
        #"{"error":{"type":"billing_no_api_budget_configured"}}"#,
        #"{"code":"2306","message":"This organization needs a plan."}"#,
    ])
    func `Mistral accounts without API access get localized setup guidance and no retry`(body: String) throws {
        let client = makeMistral()
        let selected = client.currentModelID
        let recorder = LLMLogRecorder()
        let failure = try #require(error(recording: recorder, client, status: 402, body: body))
        guard case .apiAccessRequired(provider: "Mistral") = failure else {
            Issue.record("Expected Mistral API access guidance")
            return
        }
        #expect(failure.kind == .insufficientQuota)
        #expect(!failure.isRetryable)
        #expect(client.currentModelID == selected)
        let description = try #require(failure.errorDescription)
        #expect(description.contains("Mistral") && description.contains("API"))
        #expect(!description.contains("openai.error.") && !description.contains("%@"))
        #expect(description != OpenAIError.insufficientQuota.errorDescription)
        #expect(!recorder.contains("insufficient credit"))
    }

    @Test
    func `Mistral access guidance does not replace depleted credit, activation or other providers' errors`() {
        let client = makeMistral()
        let depleted = #"{"code":"2308","type":"billing_wallet_depleted"}"#
        let pending = #"{"code":"2306","type":"billing_api_tier_pending"}"#
        if case .insufficientQuota? = error(client, status: 402, body: depleted) {} else {
            Issue.record("Expected exhausted credit")
        }
        if case .apiAccessRequired? = error(client, status: 403, body: pending) {
            Issue.record("An activation pending on HTTP 403 is not a missing plan")
        }
        if case .insufficientQuota? = error(makeGroq(), status: 402, body: #"{"code":2314}"#) {} else {
            Issue.record("Another provider can reuse the same code")
        }
    }

    @Test(arguments: [
        #"{"error":{"message":"You exceeded your current quota","type":"insufficient_quota","code":"insufficient_quota"}}"#,
        #"{"error":{"message":"Your credit balance is exhausted","type":"insufficient_quota","code":"credit_balance_exhausted"}}"#,
        #"{"error":{"message":"Spend limit reached","type":"invalid_request_error","code":"project_spend_limit_exceeded"}}"#,
        #"{"error":{"message":"Usage limit reached","type":"insufficient_quota","code":null}}"#,
        #"{"error":{"code":1113,"message":"余额不足"}}"#,
    ])
    func `A 429 that is about money is insufficient quota, and is not retried`(body: String) {
        guard let error = error(makeGroq(), status: 429, body: body) else { return }
        if case .insufficientQuota = error {} else {
            Issue.record("Expected insufficientQuota for \(body), got \(error)")
        }
        #expect(!error.isRetryable)
        #expect(error.kind == .insufficientQuota)
    }

    /// Written from the providers' documented error shapes, not captured live.
    @Test(arguments: [
        // Moonshot (Kimi): a suspended or exhausted account.
        (429, #"{"error":{"message":"Your account org-x is suspended, please check your plan and billing details","type":"exceeded_current_quota_error"}}"#),
        // Volcengine Ark (Doubao): an overdue balance.
        (403, #"{"error":{"code":"AccountOverdueError","message":"The request failed because your account has an overdue balance.","param":"","type":"Forbidden"}}"#),
        // DashScope (Qwen): an account in arrears.
        (400, #"{"error":{"message":"Access denied, please make sure your account is in good standing.","type":"Arrearage","param":null,"code":"Arrearage"}}"#),
    ])
    func `An account out of money is insufficient quota on every status a provider uses for it`(status: Int, body: String) {
        guard let error = error(makeGroq(), status: status, body: body) else { return }
        if case .insufficientQuota = error {} else {
            Issue.record("Expected insufficientQuota for HTTP \(status), got \(error)")
        }
        #expect(!error.isRetryable)
    }

    /// Moonshot's documented answer to its content filter, not captured live.
    @Test
    func `A 400 for a moderation verdict is blocked content, and its message stays out of the log`() {
        let recorder = LLMLogRecorder()
        let body = #"{"error":{"message":"The request was rejected because it was considered high risk: the user wrote something private.","type":"content_filter"}}"#
        if case .contentBlocked("content_filter")? = error(recording: recorder, makeGroq(), status: 400, body: body) {} else {
            Issue.record("Expected contentBlocked(content_filter)")
        }
        #expect(recorder.messages(at: .warning) == ["Groq blocked the request (HTTP 400, content_filter)"])
        #expect(!recorder.containsAnywhere("something private"), "a moderation message may quote the input")
    }

    @Test
    func `A 400 that is neither about the model, the content, nor money stays an invalid request`() {
        let body = #"{"error":{"message":"Invalid max_tokens value","type":"invalid_request_error","code":"invalid_request_error"}}"#
        guard case let .invalidRequest(message)? = error(makeGroq(), status: 400, body: body) else {
            Issue.record("Expected invalidRequest")
            return
        }
        #expect(message == "Invalid max_tokens value")
    }

    @Test
    func `A 429 error returns provider details and only logs them privately at debug`() {
        let recorder = LLMLogRecorder()
        let message = "Rate limit reached for model in organization org on tokens per minute"
        let body = #"{"error":{"message":"\#(message)","type":"tokens","code":"rate_limit_exceeded"}}"#
        let headers = ["Retry-After": "12", "x-request-id": "req_42"]
        guard case let .rateLimited(detail)? = error(recording: recorder, makeGroq(), status: 429, body: body, headers: headers) else {
            Issue.record("Expected rateLimited")
            return
        }
        #expect(recorder.messages(at: .warning) == ["Groq API rate limited (HTTP 429, tokens, rate_limit_exceeded, request req_42); the server asks for 12s"])
        #expect(!recorder.contains(message))
        #expect(recorder.entries(at: .debug).map(\.privateDetail) == [message])
        #expect(recorder.entries.allSatisfy { $0.level == .debug || $0.privateDetail == nil })
        #expect(detail == LLMErrorDetail(providerMessage: message, retryAfter: 12, requestID: "req_42"))
    }

    @Test
    func `A rate limit naming an API key preserves the wait without forwarding the key`() {
        let recorder = LLMLogRecorder()
        let body = #"{"error":{"message":"Rate limit for API key sk-test-secret","code":"rate_limit_exceeded"}}"#
        guard case let .rateLimited(detail)? = error(recording: recorder, makeGroq(), status: 429, body: body, headers: ["Retry-After": "7"]) else {
            Issue.record("Expected rateLimited")
            return
        }
        #expect(detail.providerMessage == nil)
        #expect(detail.retryAfter == 7)
        #expect(!recorder.containsAnywhere("sk-test-secret"))
    }

    // MARK: - Error Bodies

    @Test
    func `Error bodies parse in every shape providers send`() throws {
        let wrapped = try #require(OpenAIErrorBody.parse(Data(#"{"error":{"message":"m","type":"t","code":"c"}}"#.utf8)))
        #expect(wrapped.message == "m" && wrapped.type == "t" && wrapped.code == "c")

        let numeric = try #require(OpenAIErrorBody.parse(Data(#"{"error":{"message":"m","code":401}}"#.utf8)))
        #expect(numeric.code == "401")

        let string = try #require(OpenAIErrorBody.parse(Data(#"{"error":"Something went wrong"}"#.utf8)))
        #expect(string.message == "Something went wrong")

        let flat = try #require(OpenAIErrorBody.parse(Data(#"{"object":"error","message":"m","type":"invalid_model","code":"1500"}"#.utf8)))
        #expect(flat.type == "invalid_model")

        let detail = try #require(OpenAIErrorBody.parse(Data(#"{"detail":"Invalid API Key"}"#.utf8)))
        #expect(detail.message == "Invalid API Key")

        // A message that is an object costs the message, not the code beside it.
        let odd = try #require(OpenAIErrorBody.parse(Data(#"{"error":{"message":{"text":"nested"},"code":"model_not_found"}}"#.utf8)))
        #expect(odd.message == nil && odd.code == "model_not_found")
        #expect(odd.indicatesUnknownModel)

        #expect(OpenAIErrorBody.parse(Data("<html>Bad Gateway</html>".utf8)) == nil)
        #expect(OpenAIErrorBody.parse(Data("{}".utf8)) == nil)
        #expect(OpenAIErrorBody.parse(Data()) == nil)
    }

    @Test(arguments: ["invalid_model", "1211", "model_not_found", "model_decommissioned"])
    func `Every unknown-model marker is recognized`(marker: String) {
        #expect(OpenAIErrorPayload(message: "x", code: marker).indicatesUnknownModel)
        #expect(OpenAIErrorPayload(message: "x", type: marker).indicatesUnknownModel)
    }

    @Test(arguments: [
        "The endpoint for this model was not found",
        "Not found",
        "temperature is not supported by this model",
        "Tool 'lookup' does not exist for this model",
        "This model does not support tools; tool 'lookup' was not found",
        "No endpoints found matching your data policy. Configure: https://openrouter.ai/settings/privacy",
        "No endpoints found that support tool use.",
    ])
    func `A body that mentions the model without calling it unknown is not a retired model`(message: String) {
        #expect(!OpenAIErrorPayload(message: message).indicatesUnknownModel)
    }

    @Test
    func `Ark activation and endpoint access errors take precedence over missing model wording`() {
        let message = "The model or endpoint ep-x does not exist or you do not have access to it."
        let issues: [String: OpenAIErrorPayload.ModelAccessIssue] = [
            "ModelNotOpen": .activationRequired,
            "InvalidEndpointOrModel.NotFound": .checkAccess,
            "InvalidEndpointOrModel.ModelIDAccessDisabled": .endpointRequired,
        ]
        for (marker, expected) in issues {
            #expect(OpenAIErrorPayload(message: message, code: marker).modelAccessIssue == expected)
            #expect(!OpenAIErrorPayload(message: message, code: marker).indicatesUnknownModel)
            #expect(!OpenAIErrorPayload(message: "Model Not Exist", type: marker.lowercased()).indicatesUnknownModel)
        }
        for wording in [message, "模型或者推理接入点 ep-x 不存在或者您无权访问它。"] {
            let payload = OpenAIErrorPayload(message: wording)
            #expect(payload.modelAccessIssue == .checkAccess)
            #expect(!payload.indicatesUnknownModel)
        }
    }

    /// The wordings providers answer an unknown or withdrawn model with.
    /// Written from each provider's documented error shape, not captured live:
    /// an unknown-model answer needs a working key.
    @Test(arguments: [
        "The model does not exist",
        "The model `gpt-x` does not exist or you do not have access to it.",
        "Model Not Exist",
        "The model `llama-x` has been decommissioned and is no longer supported.",
        "No endpoints found for vendor/some-model:free.",
        "vendor/some-model is not a valid model ID",
        "Not found the model moonshot-x or Permission denied",
        "Invalid model: nope",
        "模型不存在，请检查模型代码。",
    ])
    func `A message that calls the model unknown is a retired model`(message: String) {
        #expect(OpenAIErrorPayload(message: message).indicatesUnknownModel)
    }

    @Test
    func `The model a message quotes is read whole`() {
        #expect(OpenAIErrorPayload(message: "The model `gpt-4.1-nano` does not exist").quotedModelID == "gpt-4.1-nano")
        #expect(OpenAIErrorPayload(message: "The model 'vendor/some-model:free' does not exist").quotedModelID == "vendor/some-model:free")
        #expect(OpenAIErrorPayload(message: "Model Not Exist").quotedModelID == nil)
        #expect(OpenAIErrorPayload(message: nil, code: "model_not_found").quotedModelID == nil)
    }

    @Test
    func `A gateway page is only visible as a private debug excerpt`() {
        let recorder = LLMLogRecorder()
        if case .serverError(502, _)? = error(recording: recorder, makeGroq(), status: 502, body: "<html>Bad Gateway</html>") {} else {
            Issue.record("Expected serverError(502)")
        }
        #expect(recorder.messages(at: .error) == ["Groq API server error (HTTP 502, no error body)"])
        #expect(!recorder.contains("Bad Gateway"))
        #expect(recorder.entries(at: .debug).map(\.privateDetail) == ["<html>Bad Gateway</html>"])
        #expect(recorder.entries(at: .error).first?.privateDetail == nil)
    }

    @Test(arguments: [
        (502, #"{"error":{"code":"403","message":"sensitive fixture"}}"#),
        (502, #"{"error":{"type":"authentication_error","message":"sensitive fixture"}}"#),
        (502, #"{"metadata":{"text":"sensitive fixture"}}"#),
        (200, #"{"error":{"code":502,"type":"moderation_flagged","message":"sensitive fixture"}}"#),
        (200, #"{"error":{"code":407,"message":"sensitive fixture"}}"#),
        (200, #"{"id":"unsafe id","error":{"code":502,"message":"sensitive fixture"}}"#),
        (200, #"{"choices":[{"message":{"refusal":"sensitive fixture"},"finish_reason":"content_filter"}]}"#),
    ])
    func `Diagnostics omit authentication and moderation details, unknown JSON and unsafe metadata`(status: Int, body: String) {
        let recorder = LLMLogRecorder()
        _ = error(recording: recorder, makeGroq(), status: status, body: body)
        #expect(!recorder.containsAnywhere("sensitive fixture"))
        #expect(recorder.entries(at: .debug).isEmpty)
    }

    @Test
    func `Model list diagnostics suppress an unmarked credential echoed by a gateway`() async throws {
        let host = "model-list-diagnostic.test.invalid"
        var endpoint = GroqModel.defaultEndpoint
        endpoint.baseURL = try #require(URL(string: "https://\(host)/v1"))
        let configuration = GroqClientConfiguration(keychainAccount: "com.sophon.tests.groq", endpoint: endpoint, defaults: LLMTestSupport.makeDefaults())
        let client = GroqAPIClient(configuration: configuration, session: LLMMockURLProtocol.makeSession())
        let body = #"{"error":{"message":"Gateway rejected opaquecredentialfixture"}}"#
        LLMMockURLProtocol.setStubs([.init(statusCode: 502, json: body)], for: host)
        let recorder = LLMLogRecorder()
        do {
            _ = try await recorder.record { try await client.listModels(apiKey: "opaquecredentialfixture") }
            Issue.record("Expected a model list error")
        } catch OpenAIError.serverError(502, _) {}
        #expect(recorder.contains("HTTP 502"))
        #expect(!recorder.containsAnywhere("opaquecredentialfixture"))
    }

    @Test(arguments: [401, 403])
    func `A rejection in a shape no parser knows is never quoted`(status: Int) {
        // A gateway's own body, echoing the credential it was sent.
        let recorder = LLMLogRecorder()
        let body = #"{"msg":"invalid credential sk-live-SECRETKEY1234"}"#
        if case .invalidAPIKey(provider: "Groq")? = error(recording: recorder, makeGroq(), status: status, body: body) {} else {
            Issue.record("Expected invalidAPIKey(Groq)")
        }
        #expect(recorder.messages(at: .error) == ["Groq API key rejected (HTTP \(status), no error body)"])
        #expect(!recorder.containsAnywhere("SECRETKEY"), "no level carries any part of the body, public or private")
    }

    // MARK: - Retired Model

    /// A mistyped base URL also 404s; Claude answers it the same way (`AnthropicWireEdgeTests`).
    @Test(arguments: ["", "<html>Not Found</html>", #"{"error":{"message":"Not found","type":"invalid_request_error"}}"#])
    func `A 404 that does not name the model is a server error of the invalid-request kind, never a reset`(body: String) {
        let defaults = LLMTestSupport.makeDefaults()
        defaults.set("gptOSS120B", forKey: "ai.groqModel")
        guard let error = error(makeGroq(defaults: defaults), status: 404, body: body) else { return }
        if case .serverError(404, _) = error {} else {
            Issue.record("Expected serverError(404), got \(error)")
        }
        #expect(error.kind == .invalidRequest)
        #expect(!error.isRetryable)
        #expect(defaults.string(forKey: "ai.groqModel") == "gptOSS120B")
    }

    @Test
    func `A 404 that names another model leaves the stored selection alone`() {
        let defaults = LLMTestSupport.makeDefaults()
        defaults.set("gptOSS120B", forKey: "ai.groqModel")
        let body = #"{"error":{"message":"The model `some/pinned-model` does not exist or you do not have access to it.","type":"invalid_request_error","code":"model_not_found"}}"#

        let recorder = LLMLogRecorder()
        let result = error(recording: recorder, makeGroq(defaults: defaults), status: 404, body: body, headers: ["x-request-id": "unknown-model-id"])
        guard case let .pinnedModelRetired(name)? = result else {
            Issue.record("Expected pinnedModelRetired")
            return
        }
        #expect(name == "some/pinned-model", "the error names the model that failed")
        #expect(recorder.contains("model_not_found, request unknown-model-id"))
        #expect(defaults.string(forKey: "ai.groqModel") == "gptOSS120B")
    }

    private func makeOpenAI(stored key: String) -> (client: OpenAIAPIClient, defaults: UserDefaults) {
        let defaults = LLMTestSupport.makeDefaults()
        defaults.set(key, forKey: "ai.openAIModel")
        let configuration = OpenAIClientConfiguration(
            keychainAccount: "com.sophon.tests.openAI", defaults: defaults, availableModels: OpenAIModel.allStandardCases
        )
        return (OpenAIAPIClient(configuration: configuration), defaults)
    }

    /// What an unknown-model answer amounts to: which model, and whether it was the selection.
    private enum Retired: Equatable {
        case selected(String)
        case pinned(String)
    }

    private func retiredModel(_ client: OpenAIAPIClient, body: String, requested: String? = nil) -> Retired? {
        do {
            _ = try client.extractPlainTextResponse(data: Data(body.utf8), httpResponse: LLMTestSupport.makeHTTPResponse(status: 404), requestedModelID: requested)
            Issue.record("Expected a retired model")
        } catch let OpenAIError.modelRetired(name) {
            return .selected(name)
        } catch let OpenAIError.pinnedModelRetired(name) {
            return .pinned(name)
        } catch {
            Issue.record("Expected a retired model, got \(error)")
        }
        return nil
    }

    /// "gpt-4.1" is the start of "gpt-4.1-nano", and of nothing else here.
    @Test
    func `A model whose ID begins with the stored one is another model`() {
        let (client, defaults) = makeOpenAI(stored: "gpt41")
        #expect(client.currentModelID == "gpt-4.1")
        let body = #"{"error":{"message":"The model `gpt-4.1-nano` does not exist or you do not have access to it.","type":"invalid_request_error","code":"model_not_found"}}"#

        #expect(retiredModel(client, body: body) == .pinned("gpt-4.1-nano"), "read from the message when the caller cannot say")
        #expect(defaults.string(forKey: "ai.openAIModel") == "gpt41")

        #expect(retiredModel(client, body: body, requested: "gpt-4.1-nano") == .pinned("gpt-4.1-nano"))
        #expect(defaults.string(forKey: "ai.openAIModel") == "gpt41")
    }

    @Test
    func `The model the request named decides, whatever the message says`() {
        // DeepSeek's wording names no model at all.
        let silent = #"{"error":{"message":"Model Not Exist","type":"invalid_request_error","param":null,"code":"invalid_request_error"}}"#

        let (pinning, kept) = makeOpenAI(stored: "gpt41")
        #expect(retiredModel(pinning, body: silent, requested: "a-pinned-model") == .pinned("a-pinned-model"))
        #expect(kept.string(forKey: "ai.openAIModel") == "gpt41", "the feature's own model failed, not the user's")

        let (selected, reset) = makeOpenAI(stored: "gpt41")
        #expect(retiredModel(selected, body: silent, requested: "gpt-4.1") == .selected("gpt-4.1"))
        #expect(reset.string(forKey: "ai.openAIModel") == OpenAIModel.recommendedFallback.storageKey)

        // No request to read and no model in the message: the selection is what was asked for.
        let (unknown, assumed) = makeOpenAI(stored: "gpt41")
        #expect(retiredModel(unknown, body: silent) == .selected("gpt-4.1"))
        #expect(assumed.string(forKey: "ai.openAIModel") == OpenAIModel.recommendedFallback.storageKey)
    }

    @Test
    func `A fallback outside the app's roster resets to a model the app offers`() {
        let defaults = LLMTestSupport.makeDefaults()
        defaults.set("nemotron35SuperVLFree", forKey: "ai.openRouterModel")
        // A free-only roster: the catalog's fallback, the paid router, is not in it.
        let configuration = OpenRouterClientConfiguration(
            keychainAccount: "com.sophon.tests.openRouter", defaults: defaults, availableModels: OpenRouterModel.currentFreeTier
        )
        let client = OpenRouterAPIClient(configuration: configuration)
        // OpenRouter's error object carries a message and a numeric code, no type.
        let body = #"{"error":{"message":"No endpoints found for nvidia/nemotron-3.5-super-vl:free.","code":404}}"#

        #expect(throws: OpenAIError.self) {
            _ = try client.extractPlainTextResponse(data: Data(body.utf8), httpResponse: LLMTestSupport.makeHTTPResponse(status: 404))
        }
        #expect(defaults.string(forKey: "ai.openRouterModel") == "freeRouter", "a free model, never the paid router the app does not offer")
        #expect(client.currentModelID == "openrouter/free")
    }

    @Test
    func `Provider labels and request IDs cannot inject messages or credentials into logs`() {
        let recorder = LLMLogRecorder()
        let body = #"{"error":{"message":"private text","type":"name@example.test","code":"sk-example"}}"#
        _ = error(recording: recorder, makeGroq(), status: 500, body: body, headers: ["x-request-id": "private@example.test"])
        #expect(recorder.contains("HTTP 500"))
        #expect(!recorder.containsAnywhere("private"))
        #expect(!recorder.containsAnywhere("example"))
    }

    // MARK: - Response States

    @Test
    func `A refusal's text never reaches a public line`() {
        let recorder = LLMLogRecorder()
        let body = #"{"id":"chatcmpl-1","choices":[{"message":{"content":null,"refusal":"I can't help with the letter you wrote to Dana"},"finish_reason":"stop"}]}"#
        if case .contentBlocked("refusal")? = error(recording: recorder, makeGroq(), status: 200, body: body) {} else {
            Issue.record("Expected contentBlocked(refusal)")
        }
        #expect(recorder.messages(at: .warning) == ["Groq refused the request; request chatcmpl-1"])
        #expect(!recorder.contains("Dana"))
        #expect(recorder.entries(at: .debug).map(\.privateDetail) == ["I can't help with the letter you wrote to Dana"])
    }

    @Test(arguments: [("length", "truncated"), ("model_length", "truncated"), ("content_filter", "filtered"), ("sensitive", "filtered")])
    func `Finish reasons for a cut or filtered answer are recognized across providers`(reason: String, outcome: String) {
        let body = #"{"choices":[{"message":{"content":"partial"},"finish_reason":"\#(reason)"}]}"#
        let recorder = LLMLogRecorder()
        let error = error(recording: recorder, makeGroq(), status: 200, body: body)
        #expect(!recorder.contains("partial"))
        #expect(recorder.entries(at: .debug).map(\.privateDetail) == (outcome == "truncated" ? ["partial"] : []))
        switch (outcome, error) {
        case ("truncated", .responseTruncated?), ("filtered", .contentBlocked("content_filter")?): break
        default: Issue.record("\(reason) should be \(outcome), got \(String(describing: error))")
        }
    }

    @Test(arguments: ["error", "network_error", "insufficient_system_resource", "tool_calls", "function_call"])
    func `A finish reason that reports a failure is not a complete answer`(reason: String) {
        let recorder = LLMLogRecorder()
        let body = #"{"choices":[{"message":{"content":"partial"},"finish_reason":"\#(reason)"}]}"#
        if case .invalidResponse(.unexpectedFinish)? = error(recording: recorder, makeGroq(), status: 200, body: body) {} else {
            Issue.record("Expected invalidResponse(.unexpectedFinish) for \(reason)")
        }
        #expect(recorder.messages(at: .warning) == ["Groq response ended early (\(reason))"])
        #expect(!recorder.contains("partial"))
        #expect(recorder.entries(at: .debug).map(\.privateDetail) == ["partial"])
    }

    /// OpenRouter's documented shapes for a provider that failed upstream, not captured live.
    @Test(arguments: [
        (#"{"id":"gen-1","error":{"code":502,"message":"Provider returned error","metadata":{"raw":"hidden fixture"}}}"#, 502),
        (#"{"id":"gen-1","choices":[{"message":{"content":"par"},"finish_reason":"error","error":{"code":"503","message":"Upstream overloaded"}}]}"#, 503),
        (#"{"id":"gen-1","error":{"code":"server_error","message":"Something broke"}}"#, 500),
        (#"{"id":"gen-1","error":"Something broke"}"#, 500),
    ])
    func `An error inside a 2xx body is a server error of the status it names`(body: String, code: Int) {
        let recorder = LLMLogRecorder()
        guard let error = error(recording: recorder, makeGroq(), status: 200, body: body) else { return }
        guard case let .serverError(carried, detail) = error else {
            Issue.record("Expected serverError(\(code)), got \(error)")
            return
        }
        #expect(carried == code)
        #expect(error.isRetryable)
        #expect(detail.providerMessage != nil)
        #expect(detail.requestID == "gen-1")
        #expect(recorder.messages(at: .error) == ["Groq API error in an HTTP 200 body (code \(code)); request gen-1"])
        #expect(!recorder.containsAnywhere("hidden fixture"))
        #expect(!recorder.contains(detail.providerMessage ?? ""))
        #expect(recorder.entries(at: .debug).map(\.privateDetail) == [detail.providerMessage])
        #expect(recorder.entries(at: .error).first?.privateDetail == nil)
    }

    @Test
    func `An unfamiliar finish reason still hands back the text`() throws {
        let body = Data(#"{"choices":[{"message":{"content":"hello"},"finish_reason":"eos"}]}"#.utf8)
        #expect(try makeGroq().extractPlainTextResponse(data: body, httpResponse: LLMTestSupport.makeHTTPResponse(status: 200)) == "hello")
    }

    @Test(arguments: [#"{"choices":[]}"#, #"{"choices":[{"message":{"content":""},"finish_reason":"stop"}]}"#, #"{"choices":[{"message":{"content":null},"finish_reason":null}]}"#])
    func `A response with no text is invalid, and says why in the log`(body: String) {
        let recorder = LLMLogRecorder()
        if case .invalidResponse(.emptyText)? = error(recording: recorder, makeGroq(), status: 200, body: body) {} else {
            Issue.record("Expected invalidResponse(.emptyText) for \(body)")
        }
        #expect(recorder.messages(at: .warning).first?.hasPrefix("Groq response carried no text (ending: ") == true)
    }

    @Test
    func `A body that is not JSON is invalid, with the reason in the log`() {
        let recorder = LLMLogRecorder()
        if case .invalidResponse(.undecodableEnvelope)? = error(recording: recorder, makeGroq(), status: 200, body: "upstream timeout") {} else {
            Issue.record("Expected invalidResponse(.undecodableEnvelope)")
        }
        #expect(recorder.messages(at: .error) == ["Failed to decode the Groq response (HTTP 200, 16 bytes): data corrupted at the top level"])
        #expect(recorder.entries(at: .error).first?.privateDetail == nil)
    }

    @Test
    func `Responses API statuses other than completed are not complete answers`() {
        let client = makeOpenAI()
        let ok = LLMTestSupport.makeHTTPResponse(status: 200)
        func error(_ body: String) -> OpenAIError? {
            do {
                _ = try client.extractPlainTextResponse(data: Data(body.utf8), httpResponse: ok)
            } catch let error as OpenAIError {
                return error
            } catch {}
            return nil
        }
        let partial = #""output":[{"type":"message","content":[{"type":"output_text","text":"partial"}]}]"#

        if case .contentBlocked("content_filter")? = error(#"{"status":"incomplete","incomplete_details":{"reason":"content_filter"},\#(partial)}"#) {} else {
            Issue.record("Expected contentBlocked for a filtered response")
        }
        for reason in ["max_output_tokens", "max_messages", "a_reason_added_later"] {
            if case .responseTruncated? = error(#"{"status":"incomplete","incomplete_details":{"reason":"\#(reason)"},\#(partial)}"#) {} else {
                Issue.record("Expected responseTruncated for \(reason)")
            }
        }
        for status in ["failed", "cancelled"] {
            if case .invalidResponse(.unexpectedFinish)? = error(#"{"status":"\#(status)",\#(partial)}"#) {} else {
                Issue.record("Expected invalidResponse(.unexpectedFinish) for \(status)")
            }
        }
        if case .invalidResponse(.emptyText)? = error(#"{"status":"completed","output":[]}"#) {} else {
            Issue.record("Expected invalidResponse(.emptyText) for an empty output")
        }
    }

    @Test
    func `Truncated JSON is repaired on this wire too`() throws {
        struct Result: Decodable { let name: String }
        let recorder = LLMLogRecorder()
        let body = Data(#"{"choices":[{"message":{"content":"{\"name\": \"Fern\""},"finish_reason":"stop"}]}"#.utf8)
        let result = try recorder.record {
            try makeGroq().decodeResponse(Result.self, data: body, httpResponse: LLMTestSupport.makeHTTPResponse(status: 200), label: "plant")
        }
        #expect(result.name == "Fern")
        #expect(recorder.messages(at: .warning) == ["Groq plant: recovered truncated JSON via brace repair (15 bytes)"])
    }

    @Test
    func `A truncated answer names the token ceiling and the usage on either wire`() {
        let recorder = LLMLogRecorder()
        let chat = #"{"id":"chatcmpl-9","choices":[{"message":{"content":"part"},"finish_reason":"length"}],"usage":{"prompt_tokens":40,"completion_tokens":16000}}"#
        if case .responseTruncated? = error(recording: recorder, makeGroq(), status: 200, body: chat, headers: ["x-request-id": "req_7"]) {} else {
            Issue.record("Expected responseTruncated")
        }
        #expect(recorder.messages(at: .warning) == ["Groq response truncated (length) at maxOutputTokens 16000; request req_7; tokens 40 in, 16000 out"])

        let responses = Data(#"{"id":"resp_1","status":"incomplete","incomplete_details":{"reason":"max_output_tokens"},"output":[],"usage":{"input_tokens":5,"output_tokens":16000}}"#.utf8)
        let metadata = OpenAIAPIClient.responseMetadata(data: responses, response: LLMTestSupport.makeHTTPResponse(status: 200))
        #expect(metadata == LLMResponseMetadata(requestID: "resp_1", inputTokens: 5, outputTokens: 16000), "the body's ID stands in when the header is missing")
    }
}
