//
//  AnthropicResponseTests.swift
//  SophonAnthropicTests
//
//  Response parsing and status mapping for the Messages API: text joining,
//  every stop reason, the model-naming 404 gate and which model it names,
//  billing, 413 / 429 / 529 classification, what reaches the log, and the
//  string lock.
//

import Foundation
import SophonAnthropic
import SophonCore
import SophonTestSupport
import Testing

@MainActor
struct AnthropicResponseTests {
    private struct Result: Decodable {
        let name: String
    }

    private func makeClient(defaults: UserDefaults = LLMTestSupport.makeDefaults()) -> AnthropicAPIClient {
        AnthropicAPIClient(configuration: AnthropicClientConfiguration(keychainAccount: "com.sophon.tests.anthropic", defaults: defaults))
    }

    private func messageBody(text: String, stopReason: String = "end_turn") -> Data {
        let escaped = text.replacingOccurrences(of: "\"", with: "\\\"")
        return Data(#"{"type":"message","content":[{"type":"text","text":"\#(escaped)"}],"stop_reason":"\#(stopReason)"}"#.utf8)
    }

    /// The `AnthropicError` `block` throws; the lines it logs go to `recorder`.
    private func caught(recording recorder: LLMLogRecorder = LLMLogRecorder(), _ block: () throws -> Void) -> AnthropicError? {
        recorder.record {
            do {
                try block()
            } catch let error as AnthropicError {
                return error
            } catch {
                Issue.record("Unexpected error \(error)")
            }
            return nil
        }
    }

    @Test
    func `Text blocks are joined and thinking blocks skipped`() throws {
        let client = makeClient()
        let body = Data(#"{"content":[{"type":"thinking","thinking":""},{"type":"text","text":"{\"name\": "},{"type":"text","text":"\"Fern\"}"}],"stop_reason":"end_turn"}"#.utf8)
        let result = try client.decodeResponse(Result.self, data: body, httpResponse: LLMTestSupport.makeHTTPResponse(status: 200), label: "t")
        #expect(result.name == "Fern")
        #expect(try client.extractPlainTextResponse(data: messageBody(text: "hello"), httpResponse: LLMTestSupport.makeHTTPResponse(status: 200)) == "hello")
    }

    @Test
    func `Refusal and max_tokens stops surface as errors`() {
        let client = makeClient()
        let ok = LLMTestSupport.makeHTTPResponse(status: 200)
        if case .contentBlocked("refusal")? = caught({ _ = try client.extractPlainTextResponse(data: messageBody(text: "", stopReason: "refusal"), httpResponse: ok) }) {} else {
            Issue.record("Expected contentBlocked(refusal)")
        }
        if case .responseTruncated? = caught({ _ = try client.extractPlainTextResponse(data: messageBody(text: "partial", stopReason: "max_tokens"), httpResponse: ok) }) {} else {
            Issue.record("Expected responseTruncated")
        }
        if case .invalidResponse? = caught({ _ = try client.extractPlainTextResponse(data: Data(#"{"content":[],"stop_reason":"end_turn"}"#.utf8), httpResponse: ok) }) {} else {
            Issue.record("Expected invalidResponse on empty content")
        }
    }

    @Test
    func `Statuses map to the Claude error cases`() {
        let client = makeClient()
        let empty = Data("{}".utf8)
        if case .invalidAPIKey? = caught({ _ = try client.extractPlainTextResponse(data: empty, httpResponse: LLMTestSupport.makeHTTPResponse(status: 401)) }) {} else {
            Issue.record("Expected invalidAPIKey")
        }
        if case .requestTooLarge? = caught({ _ = try client.extractPlainTextResponse(data: empty, httpResponse: LLMTestSupport.makeHTTPResponse(status: 413)) }) {} else {
            Issue.record("Expected requestTooLarge")
        }
        if case .rateLimited? = caught({ _ = try client.extractPlainTextResponse(data: empty, httpResponse: LLMTestSupport.makeHTTPResponse(status: 429)) }) {} else {
            Issue.record("Expected rateLimited")
        }
        if case .overloaded? = caught({ _ = try client.extractPlainTextResponse(data: empty, httpResponse: LLMTestSupport.makeHTTPResponse(status: 529)) }) {} else {
            Issue.record("Expected overloaded")
        }
        let bad = Data(#"{"type":"error","error":{"type":"invalid_request_error","message":"temperature is not supported"}}"#.utf8)
        if case .invalidRequest? = caught({ _ = try client.extractPlainTextResponse(data: bad, httpResponse: LLMTestSupport.makeHTTPResponse(status: 400)) }) {} else {
            Issue.record("Expected invalidRequest")
        }
        #expect(AnthropicError.overloaded.isRetryable)
        #expect(AnthropicError.requestTooLarge.isRetryable)
        #expect(AnthropicError.requestTooLarge.shouldCompressImagesOnRetry)
        #expect(!AnthropicError.invalidRequest("x").isRetryable)
    }

    @Test
    func `Only a 404 naming the model resets the selection`() {
        let defaults = LLMTestSupport.makeDefaults()
        defaults.set("claudeOpus5", forKey: "ai.anthropicModel")
        let client = makeClient(defaults: defaults)

        let unknownModel = Data(#"{"type":"error","error":{"type":"not_found_error","message":"model: claude-opus-5"}}"#.utf8)
        if case .modelRetired("claude-opus-5")? = caught({ _ = try client.extractPlainTextResponse(data: unknownModel, httpResponse: LLMTestSupport.makeHTTPResponse(status: 404)) }) {} else {
            Issue.record("Expected modelRetired")
        }
        #expect(defaults.string(forKey: "ai.anthropicModel") == "claudeHaiku55")

        defaults.set("claudeOpus5", forKey: "ai.anthropicModel")
        let wrongPath = Data(#"{"type":"error","error":{"type":"not_found_error","message":"Not Found"}}"#.utf8)
        if case .serverError(404, _)? = caught({ _ = try client.extractPlainTextResponse(data: wrongPath, httpResponse: LLMTestSupport.makeHTTPResponse(status: 404)) }) {} else {
            Issue.record("Expected serverError(404)")
        }
        #expect(defaults.string(forKey: "ai.anthropicModel") == "claudeOpus5")
    }

    @Test
    func `An exhausted credit balance is insufficientQuota, other 400s stay invalidRequest`() {
        let client = makeClient()
        let broke = Data(#"{"type":"error","error":{"type":"invalid_request_error","message":"Your credit balance is too low to access the Anthropic API."}}"#.utf8)
        if case .insufficientQuota? = caught({ _ = try client.extractPlainTextResponse(data: broke, httpResponse: LLMTestSupport.makeHTTPResponse(status: 400)) }) {} else {
            Issue.record("Expected insufficientQuota")
        }
        #expect(!AnthropicError.insufficientQuota.isRetryable)

        // A 400 that mentions the model is a request problem, never a retired model.
        let defaults = LLMTestSupport.makeDefaults()
        defaults.set("claudeOpus5", forKey: "ai.anthropicModel")
        let modelMention = Data(#"{"type":"error","error":{"type":"invalid_request_error","message":"temperature is not supported by this model"}}"#.utf8)
        if case .invalidRequest? = caught({ _ = try makeClient(defaults: defaults).extractPlainTextResponse(data: modelMention, httpResponse: LLMTestSupport.makeHTTPResponse(status: 400)) }) {} else {
            Issue.record("Expected invalidRequest")
        }
        #expect(defaults.string(forKey: "ai.anthropicModel") == "claudeOpus5")
    }

    // MARK: - Stop Reasons

    @Test(arguments: ["max_tokens", "model_context_window_exceeded"])
    func `A response cut off by a limit is truncated`(reason: String) {
        let recorder = LLMLogRecorder()
        if case .responseTruncated? = caught(recording: recorder, { _ = try makeClient().extractPlainTextResponse(
            data: messageBody(text: "partial", stopReason: reason),
            httpResponse: LLMTestSupport.makeHTTPResponse(status: 200)
        ) }) {} else {
            Issue.record("Expected responseTruncated for \(reason)")
        }
        #expect(recorder.messages(at: .warning) == ["Claude response truncated (\(reason)) at maxOutputTokens 16000"])
        #expect(!recorder.contains("partial"))
        #expect(recorder.entries(at: .debug).compactMap(\.privateDetail) == ["partial"])
        #expect(recorder.entries(at: .warning).allSatisfy { $0.privateDetail == nil })
    }

    @Test
    func `A truncated response names the request ID and the usage`() {
        let recorder = LLMLogRecorder()
        let body = Data(#"{"id":"msg_1","content":[{"type":"text","text":"part"}],"stop_reason":"max_tokens","usage":{"input_tokens":30,"output_tokens":16000}}"#.utf8)
        let response = LLMTestSupport.makeHTTPResponse(status: 200, headers: ["request-id": "req_011CX"])
        if case .responseTruncated? = caught(recording: recorder, { _ = try makeClient().extractPlainTextResponse(data: body, httpResponse: response) }) {} else {
            Issue.record("Expected responseTruncated")
        }
        #expect(recorder.messages(at: .warning) == ["Claude response truncated (max_tokens) at maxOutputTokens 16000; request req_011CX; tokens 30 in, 16000 out"])
    }

    @Test(arguments: ["pause_turn", "tool_use", "a_reason_added_later"])
    func `A turn that is not finished is not a complete answer`(reason: String) {
        let recorder = LLMLogRecorder()
        if case .invalidResponse(.unexpectedFinish)? = caught(recording: recorder, { _ = try makeClient().extractPlainTextResponse(
            data: messageBody(text: "partial", stopReason: reason),
            httpResponse: LLMTestSupport.makeHTTPResponse(status: 200)
        ) }) {} else {
            Issue.record("Expected invalidResponse for \(reason)")
        }
        #expect(recorder.messages(at: .warning) == ["Claude response ended early (\(reason))"])
        #expect(!recorder.contains("partial"))
        #expect(recorder.entries(at: .debug).compactMap(\.privateDetail) == ["partial"])
        #expect(recorder.entries(at: .warning).allSatisfy { $0.privateDetail == nil })
    }

    @Test(arguments: ["end_turn", "stop_sequence"])
    func `A normal stop hands back the text`(reason: String) throws {
        #expect(try makeClient().extractPlainTextResponse(data: messageBody(text: "hello", stopReason: reason), httpResponse: LLMTestSupport.makeHTTPResponse(status: 200)) == "hello")
    }

    @Test
    func `A refusal names its category in the log`() {
        let recorder = LLMLogRecorder()
        let body = Data(#"{"content":[],"stop_reason":"refusal","stop_details":{"type":"refusal","category":"cyber","explanation":"declined"}}"#.utf8)
        let client = makeClient()
        if case .contentBlocked("refusal")? = caught(recording: recorder, { _ = try client.extractPlainTextResponse(data: body, httpResponse: LLMTestSupport.makeHTTPResponse(status: 200)) }) {} else {
            Issue.record("Expected contentBlocked(refusal)")
        }
        #expect(recorder.messages(at: .warning) == ["Claude refused the request (cyber)"])
        #expect(recorder.entries(at: .debug).isEmpty, "No visible refusal text")
        #expect(!recorder.containsAnywhere("declined"))
    }

    @Test
    func `A refusal exposes only visible text in the private debug detail`() {
        let recorder = LLMLogRecorder()
        let body = Data(#"""
        {"content":[{"type":"thinking","text":"hidden reasoning","signature":"secret signature"},{"type":"text","text":"Not for Dana"}],
        "stop_reason":"refusal","stop_details":{"type":"refusal","category":"cyber","explanation":"Dana's ask"}}
        """#.utf8)
        let client = makeClient()
        if case .contentBlocked("refusal")? = caught(recording: recorder, { _ = try client.extractPlainTextResponse(data: body, httpResponse: LLMTestSupport.makeHTTPResponse(status: 200)) }) {} else {
            Issue.record("Expected contentBlocked(refusal)")
        }
        #expect(recorder.messages(at: .warning) == ["Claude refused the request (cyber)"])
        #expect(!recorder.contains("Dana"))
        #expect(recorder.entries(at: .debug).compactMap(\.privateDetail) == ["Not for Dana"])
        #expect(recorder.entries(at: .warning).allSatisfy { $0.privateDetail == nil })
        #expect(!recorder.containsAnywhere("hidden reasoning"))
        #expect(!recorder.containsAnywhere("secret signature"))
        #expect(!recorder.containsAnywhere("Dana's ask"))
    }

    @Test
    func `An empty response says why in the log`() {
        let recorder = LLMLogRecorder()
        if case .invalidResponse(.emptyText)? = caught(recording: recorder, { _ = try makeClient().extractPlainTextResponse(
            data: Data(#"{"content":[],"stop_reason":"end_turn"}"#.utf8),
            httpResponse: LLMTestSupport.makeHTTPResponse(status: 200)
        ) }) {} else {
            Issue.record("Expected invalidResponse(.emptyText)")
        }
        #expect(recorder.messages(at: .warning) == ["Claude response carried no text (stop reason: end_turn)"])
    }

    @Test
    func `Fenced and truncated JSON decode on this wire too`() throws {
        let recorder = LLMLogRecorder()
        let client = makeClient()
        let ok = LLMTestSupport.makeHTTPResponse(status: 200)

        let fenced = Data(#"{"content":[{"type":"text","text":"```json\n{\"name\": \"Moss\"}\n```\nAnything else?"}],"stop_reason":"end_turn"}"#.utf8)
        #expect(try client.decodeResponse(Result.self, data: fenced, httpResponse: ok, label: "t").name == "Moss")

        let cut = Data(#"{"content":[{"type":"text","text":"{\"name\": \"Fern\""}],"stop_reason":"end_turn"}"#.utf8)
        #expect(try recorder.record { try client.decodeResponse(Result.self, data: cut, httpResponse: ok, label: "plant") }.name == "Fern")
        #expect(recorder.messages(at: .warning) == ["Claude plant: recovered truncated JSON via brace repair (15 bytes)"])
    }

    // MARK: - Status Mapping, Continued

    @Test
    func `A billing problem is insufficient quota, by status or by type`() {
        let client = makeClient()
        let billing = Data(#"{"type":"error","error":{"type":"billing_error","message":"Payment required."}}"#.utf8)
        for status in [402, 400] {
            if case .insufficientQuota? = caught({ _ = try client.extractPlainTextResponse(data: billing, httpResponse: LLMTestSupport.makeHTTPResponse(status: status)) }) {} else {
                Issue.record("Expected insufficientQuota for HTTP \(status)")
            }
        }
        if case .insufficientQuota? = caught({ _ = try client.extractPlainTextResponse(data: Data("{}".utf8), httpResponse: LLMTestSupport.makeHTTPResponse(status: 402)) }) {} else {
            Issue.record("Expected insufficientQuota for a bare 402")
        }
        #expect(AnthropicError.insufficientQuota.kind == .insufficientQuota)
    }

    @Test
    func `A rejected key is logged by its error type, never by its message`() {
        let recorder = LLMLogRecorder()
        let body = Data(#"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key: sk-ant-api03-secret"}}"#.utf8)
        if case .invalidAPIKey? = caught(recording: recorder, { _ = try makeClient().extractPlainTextResponse(data: body, httpResponse: LLMTestSupport.makeHTTPResponse(status: 401)) }) {} else {
            Issue.record("Expected invalidAPIKey")
        }
        #expect(recorder.messages(at: .error) == ["Claude API key rejected (HTTP 401, authentication_error)"])
        #expect(!recorder.containsAnywhere("sk-ant"), "not even in the private part")

        let permission = Data(#"{"type":"error","error":{"type":"permission_error","message":"Not allowed for this credential"}}"#.utf8)
        if case .invalidAPIKey? = caught(recording: recorder, { _ = try makeClient().extractPlainTextResponse(data: permission, httpResponse: LLMTestSupport.makeHTTPResponse(status: 403)) }) {} else {
            Issue.record("Expected invalidAPIKey for a 403")
        }
    }

    @Test(arguments: ["authentication_error", "permission_error"])
    func `Authentication errors suppress debug details even behind a gateway`(type: String) {
        let recorder = LLMLogRecorder()
        let body = Data(#"{"error":{"type":"\#(type)","message":"Account details"}}"#.utf8)
        let error = caught(recording: recorder) {
            _ = try makeClient().extractPlainTextResponse(data: body, httpResponse: LLMTestSupport.makeHTTPResponse(status: 400))
        }
        #expect(error != nil)
        #expect(!recorder.containsAnywhere("Account details"))
        #expect(recorder.entries(at: .debug).isEmpty)
    }

    @Test
    func `Rate limit and overload logs keep provider messages in private debug detail`() {
        let recorder = LLMLogRecorder()
        let client = makeClient()
        let message = "This request would exceed your organization's rate limit of 50 requests per minute."
        let limited = Data(#"{"type":"error","error":{"type":"rate_limit_error","message":"\#(message)"}}"#.utf8)
        let overloaded = Data(#"{"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#.utf8)
        let headers = ["request-id": "req_1", "retry-after": "20"]

        let rateLimited = caught(recording: recorder) {
            _ = try client.extractPlainTextResponse(data: limited, httpResponse: LLMTestSupport.makeHTTPResponse(status: 429, headers: headers))
        }
        _ = caught(recording: recorder) {
            _ = try client.extractPlainTextResponse(data: overloaded, httpResponse: LLMTestSupport.makeHTTPResponse(status: 529))
        }

        #expect(recorder.messages(at: .warning) == [
            "Claude API rate limited (HTTP 429, rate_limit_error, request req_1); the server asks for 20s",
            "Claude API overloaded (HTTP 529, overloaded_error)",
        ])
        #expect(!recorder.contains(message))
        #expect(!recorder.contains("Overloaded"))
        #expect(recorder.entries(at: .debug).compactMap(\.privateDetail) == [message, "Overloaded"])
        #expect(recorder.entries(at: .warning).allSatisfy { $0.privateDetail == nil })
        guard case let .rateLimited(detail)? = rateLimited else {
            Issue.record("Expected rateLimited")
            return
        }
        #expect(detail == LLMErrorDetail(providerMessage: message, retryAfter: 20, requestID: "req_1"))
    }

    @Test
    func `An unsafe error type and request ID are excluded from logs`() {
        let recorder = LLMLogRecorder()
        let body = Data(#"{"error":{"type":"Dana shared a file","message":"Private content"}}"#.utf8)
        let requestID = "sk-ant-api03-secret"
        let response = LLMTestSupport.makeHTTPResponse(status: 500, headers: ["request-id": requestID])

        let failure = caught(recording: recorder) {
            _ = try makeClient().extractPlainTextResponse(data: body, httpResponse: response)
        }
        guard case let .serverError(500, detail)? = failure else {
            Issue.record("Expected serverError(500)")
            return
        }
        #expect(detail.requestID == requestID)
        #expect(detail.providerMessage == "Private content")
        #expect(recorder.contains("HTTP 500"))
        #expect(!recorder.containsAnywhere("Dana"))
        #expect(!recorder.containsAnywhere("Private content"))
        #expect(!recorder.containsAnywhere(requestID))
    }

    @Test
    func `Unexpected HTML is available only in the private debug detail`() {
        let recorder = LLMLogRecorder()
        if case .serverError(502, _)? = caught(recording: recorder, { _ = try makeClient().extractPlainTextResponse(
            data: Data("<html>Bad Gateway</html>".utf8),
            httpResponse: LLMTestSupport.makeHTTPResponse(status: 502)
        ) }) {} else {
            Issue.record("Expected serverError(502)")
        }
        #expect(recorder.messages(at: .error) == ["Claude API server error (HTTP 502, no error body)"])
        #expect(!recorder.contains("Bad Gateway"))
        #expect(recorder.entries(at: .error).allSatisfy { $0.privateDetail == nil })
        #expect(recorder.entries(at: .debug).compactMap(\.privateDetail) == ["<html>Bad Gateway</html>"])
    }

    @Test
    func `A 404 that names another model leaves the stored selection alone`() {
        let defaults = LLMTestSupport.makeDefaults()
        defaults.set("claudeOpus5", forKey: "ai.anthropicModel")
        let body = Data(#"{"type":"error","error":{"type":"not_found_error","message":"model: claude-pinned-1"}}"#.utf8)

        let client = makeClient(defaults: defaults)
        guard case let .pinnedModelRetired(name)? = caught({ _ = try client.extractPlainTextResponse(data: body, httpResponse: LLMTestSupport.makeHTTPResponse(status: 404)) }) else {
            Issue.record("Expected pinnedModelRetired")
            return
        }
        #expect(name == "claude-pinned-1", "the error names the model that failed")
        #expect(defaults.string(forKey: "ai.anthropicModel") == "claudeOpus5")
    }

    /// "claude-opus-5" is the start of "claude-opus-5-5".
    @Test
    func `A model whose ID begins with the stored one is another model`() {
        let defaults = LLMTestSupport.makeDefaults()
        defaults.set("claudeOpus5", forKey: "ai.anthropicModel")
        let client = makeClient(defaults: defaults)
        let body = Data(#"{"type":"error","error":{"type":"not_found_error","message":"model: claude-opus-5-5"}}"#.utf8)
        let notFound = LLMTestSupport.makeHTTPResponse(status: 404)

        guard case let .pinnedModelRetired(read)? = caught({ _ = try client.extractPlainTextResponse(data: body, httpResponse: notFound) }) else {
            Issue.record("Expected pinnedModelRetired")
            return
        }
        #expect(read == "claude-opus-5-5", "read from the message when the caller cannot say")
        #expect(defaults.string(forKey: "ai.anthropicModel") == "claudeOpus5")

        // The request's own word wins over a message that names nothing.
        let silent = Data(#"{"type":"error","error":{"type":"not_found_error","message":"The requested model was not found."}}"#.utf8)
        guard case let .pinnedModelRetired(told)? = caught({ _ = try client.extractPlainTextResponse(data: silent, httpResponse: notFound, requestedModelID: "claude-opus-5-5") }) else {
            Issue.record("Expected pinnedModelRetired")
            return
        }
        #expect(told == "claude-opus-5-5")
        #expect(defaults.string(forKey: "ai.anthropicModel") == "claudeOpus5")

        guard case .modelRetired("claude-opus-5")? = caught({ _ = try client.extractPlainTextResponse(data: silent, httpResponse: notFound, requestedModelID: "claude-opus-5") }) else {
            Issue.record("Expected modelRetired(claude-opus-5)")
            return
        }
        #expect(defaults.string(forKey: "ai.anthropicModel") == "claudeHaiku55")
    }

    @Test(arguments: [401, 403])
    func `A rejection in a shape no parser knows is never quoted`(status: Int) {
        let recorder = LLMLogRecorder()
        let body = Data(#"{"msg":"invalid credential sk-ant-SECRETKEY1234"}"#.utf8)
        let client = makeClient()
        guard case .invalidAPIKey? = caught(recording: recorder, { _ = try client.extractPlainTextResponse(data: body, httpResponse: LLMTestSupport.makeHTTPResponse(status: status)) }) else {
            Issue.record("Expected invalidAPIKey")
            return
        }
        #expect(recorder.messages(at: .error) == ["Claude API key rejected (HTTP \(status), no error body)"])
        #expect(!recorder.containsAnywhere("SECRETKEY"), "no level carries any part of the body, public or private")
    }

    @Test
    func `A fallback outside the app's roster resets to a model the app offers`() {
        let defaults = LLMTestSupport.makeDefaults()
        defaults.set("claudeOpus5", forKey: "ai.anthropicModel")
        // Generation 5 and up without the catalog's fallback, Haiku 5.5.
        let roster = AnthropicModel.current(minimumGeneration: 5).filter { $0 != .claudeHaiku55 }
        let configuration = AnthropicClientConfiguration(keychainAccount: "com.sophon.tests.anthropic", defaults: defaults, availableModels: roster)
        let client = AnthropicAPIClient(configuration: configuration)
        let body = Data(#"{"type":"error","error":{"type":"not_found_error","message":"model: claude-opus-5"}}"#.utf8)

        #expect(throws: AnthropicError.self) {
            _ = try client.extractPlainTextResponse(data: body, httpResponse: LLMTestSupport.makeHTTPResponse(status: 404))
        }
        #expect(defaults.string(forKey: "ai.anthropicModel") == "claudeSonnet55", "the app's default, not the flagship that leads the roster")
    }

    @Test
    func `errorDescription resolves from the package strings`() throws {
        let cases: [AnthropicError] = [
            .apiKeyMissing, .apiKeyInaccessible(-25308), .invalidAPIKey, .invalidEndpoint("x"), .invalidRequest("y"), .emptyInput, .imageEncodingFailed,
            .requestFailed(URLError(.timedOut)), .invalidResponse(.emptyText), .rateLimited(), .insufficientQuota, .overloaded, .requestTooLarge,
            .serverError(500), .modelRetired("m"), .pinnedModelRetired("m"), .contentBlocked("refusal"), .responseTruncated,
        ]
        for error in cases {
            let description = try #require(error.errorDescription)
            #expect(!description.isEmpty)
            #expect(!description.hasPrefix("anthropic.error."))
            #expect(!description.hasPrefix("llm.error."))
            #expect(!description.contains("%@") && !description.contains("%d"), "\(error) left a placeholder unfilled")
        }
        #expect(AnthropicError.requestTooLarge.retriesOnlyWithSmallerImages)
        #expect(!AnthropicError.overloaded.retriesOnlyWithSmallerImages)
    }
}
