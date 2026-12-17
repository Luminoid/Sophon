//
//  OpenAIResponseTests.swift
//  SophonOpenAITests
//
//  Response parsing and status mapping for both wire formats: text
//  extraction, refusal / filter / truncation surfacing, the model-not-found
//  gate that resets the stored selection, quota versus rate-limit on 429, and
//  the lenient error-body parser.
//

import Foundation
import SophonCore
import SophonOpenAI
import SophonTestSupport
import Testing

@MainActor
struct OpenAIResponseTests {
    private struct Result: Decodable {
        let name: String
    }

    private func makeGroq(defaults: UserDefaults = LLMTestSupport.makeDefaults()) -> GroqAPIClient {
        GroqAPIClient(configuration: GroqClientConfiguration(keychainAccount: "com.sophon.tests.groq", defaults: defaults))
    }

    private func makeOpenAI() -> OpenAIAPIClient {
        OpenAIAPIClient(configuration: OpenAIClientConfiguration(keychainAccount: "com.sophon.tests.openAI", defaults: LLMTestSupport.makeDefaults()))
    }

    private func chatBody(content: String, finishReason: String = "stop") -> Data {
        let escaped = content.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: "\\n")
        return Data(#"{"choices":[{"message":{"role":"assistant","content":"\#(escaped)"},"finish_reason":"\#(finishReason)"}]}"#.utf8)
    }

    /// The `OpenAIError` `block` throws; the lines it logs go to `recorder`.
    private func caught(recording recorder: LLMLogRecorder = LLMLogRecorder(), _ block: () throws -> Void) -> OpenAIError? {
        recorder.record {
            do {
                try block()
            } catch let error as OpenAIError {
                return error
            } catch {
                Issue.record("Unexpected error \(error)")
            }
            return nil
        }
    }

    // MARK: - Chat Completions

    @Test
    func `Structured results decode from content, including markdown-wrapped JSON`() throws {
        let client = makeGroq()
        let plain = try client.decodeResponse(Result.self, data: chatBody(content: #"{"name": "Fern"}"#), httpResponse: LLMTestSupport.makeHTTPResponse(status: 200), label: "t")
        #expect(plain.name == "Fern")

        let fenced = try client.decodeResponse(Result.self, data: chatBody(content: "```json\n{\"name\": \"Moss\"}\n```"), httpResponse: LLMTestSupport.makeHTTPResponse(status: 200), label: "t")
        #expect(fenced.name == "Moss")

        let text = try client.extractPlainTextResponse(data: chatBody(content: "hello"), httpResponse: LLMTestSupport.makeHTTPResponse(status: 200))
        #expect(text == "hello")
    }

    @Test
    func `Only visible array content parts are joined`() throws {
        let parts = #"[{"type":"text","text":"he"},{"type":"thinking","text":"private"},{"text":"l"},{"type":"output_text","text":"lo"}]"#
        let body = Data(#"{"choices":[{"message":{"content":\#(parts)},"finish_reason":"stop"}]}"#.utf8)
        let text = try makeGroq().extractPlainTextResponse(data: body, httpResponse: LLMTestSupport.makeHTTPResponse(status: 200))
        #expect(text == "hello")
    }

    @Test
    func `Refusals, filters, and length stops surface as errors`() {
        let client = makeGroq()
        let ok = LLMTestSupport.makeHTTPResponse(status: 200)

        let refusal = Data(#"{"choices":[{"message":{"content":null,"refusal":"I can't help with that"},"finish_reason":"stop"}]}"#.utf8)
        if case .contentBlocked("refusal")? = caught({ _ = try client.extractPlainTextResponse(data: refusal, httpResponse: ok) }) {} else {
            Issue.record("Expected contentBlocked(refusal)")
        }
        if case .contentBlocked("content_filter")? = caught({ _ = try client.extractPlainTextResponse(data: chatBody(content: "x", finishReason: "content_filter"), httpResponse: ok) }) {} else {
            Issue.record("Expected contentBlocked(content_filter)")
        }
        if case .responseTruncated? = caught({ _ = try client.extractPlainTextResponse(data: chatBody(content: "partial", finishReason: "length"), httpResponse: ok) }) {} else {
            Issue.record("Expected responseTruncated")
        }
    }

    @Test
    func `Both wire formats keep refusal text private at debug`() {
        let ok = LLMTestSupport.makeHTTPResponse(status: 200)
        let chat = Data(#"{"choices":[{"message":{"content":null,"refusal":"Not for Dana"},"finish_reason":"stop"}]}"#.utf8)
        let responses = Data(#"{"status":"completed","output":[{"type":"message","content":[{"type":"refusal","refusal":"Not for Dana"}]}]}"#.utf8)
        let chatRecorder = LLMLogRecorder()
        if case .contentBlocked("refusal")? = caught(recording: chatRecorder, { _ = try makeGroq().extractPlainTextResponse(data: chat, httpResponse: ok) }) {} else {
            Issue.record("Expected contentBlocked(refusal) from Chat Completions")
        }
        let responsesRecorder = LLMLogRecorder()
        if case .contentBlocked("refusal")? = caught(recording: responsesRecorder, { _ = try makeOpenAI().extractPlainTextResponse(data: responses, httpResponse: ok) }) {} else {
            Issue.record("Expected contentBlocked(refusal) from the Responses API")
        }
        for (recorder, provider) in [(chatRecorder, "Groq"), (responsesRecorder, "OpenAI")] {
            #expect(recorder.messages(at: .warning) == ["\(provider) refused the request"])
            #expect(recorder.entries(at: .debug).map(\.privateDetail) == ["Not for Dana"])
            #expect(recorder.entries(at: .warning).first?.privateDetail == nil)
            #expect(!recorder.contains("Dana"))
        }
    }

    @Test
    func `Partial output diagnostics include only visible text on both wire formats`() {
        let ok = LLMTestSupport.makeHTTPResponse(status: 200)
        let parts = #"[{"type":"reasoning","text":"hidden part"},{"type":"image","text":"hidden image"},{"type":"text","text":"visible fragment"}]"#
        let chat = Data(#"{"choices":[{"message":{"reasoning_content":"hidden continuation","content":\#(parts)},"finish_reason":"length"}]}"#.utf8)
        let chatRecorder = LLMLogRecorder()
        _ = caught(recording: chatRecorder) { _ = try makeGroq().extractPlainTextResponse(data: chat, httpResponse: ok) }
        let output = #"[{"type":"reasoning","content":[{"type":"output_text","text":"hidden reasoning"}]},{"type":"message","content":[{"type":"output_text","text":"visible fragment"}]}]"#
        let responses = Data(#"{"status":"cancelled","output":\#(output)}"#.utf8)
        let responsesRecorder = LLMLogRecorder()
        _ = caught(recording: responsesRecorder) { _ = try makeOpenAI().extractPlainTextResponse(data: responses, httpResponse: ok) }
        for recorder in [chatRecorder, responsesRecorder] {
            #expect(!recorder.containsAnywhere("hidden"))
            #expect(!recorder.contains("visible fragment"))
            #expect(recorder.entries(at: .debug).map(\.privateDetail) == ["visible fragment"])
            #expect(recorder.entries(at: .warning).first?.privateDetail == nil)
        }
    }

    // MARK: - Responses API

    @Test
    func `An embedded Responses API failure logs the provider message privately without the envelope`() {
        let recorder = LLMLogRecorder()
        let body = Data(#"{"status":"failed","error":{"code":"server_error","message":"Gateway overloaded"},"input":"hidden input"}"#.utf8)
        let result = caught(recording: recorder) {
            _ = try makeOpenAI().extractPlainTextResponse(data: body, httpResponse: LLMTestSupport.makeHTTPResponse(status: 200))
        }
        if case .invalidResponse(.unexpectedFinish)? = result {} else {
            Issue.record("Expected invalidResponse(.unexpectedFinish)")
        }
        #expect(!recorder.containsAnywhere("hidden input"))
        #expect(!recorder.contains("Gateway overloaded"))
        #expect(recorder.entries(at: .debug).map(\.privateDetail) == ["Gateway overloaded"])
    }

    @Test
    func `Responses API output_text and refusal items are recognized`() throws {
        let client = makeOpenAI()
        let ok = LLMTestSupport.makeHTTPResponse(status: 200)
        let body = Data(#"{"status":"completed","output":[{"type":"reasoning"},{"type":"message","content":[{"type":"output_text","text":"{\"name\": \"Ivy\"}"}]}]}"#.utf8)
        #expect(try client.decodeResponse(Result.self, data: body, httpResponse: ok, label: "t").name == "Ivy")

        let refusal = Data(#"{"status":"completed","output":[{"type":"message","content":[{"type":"refusal","refusal":"no"}]}]}"#.utf8)
        if case .contentBlocked? = caught({ _ = try client.extractPlainTextResponse(data: refusal, httpResponse: ok) }) {} else {
            Issue.record("Expected contentBlocked")
        }

        let incomplete = Data(#"{"status":"incomplete","incomplete_details":{"reason":"max_output_tokens"},"output":[{"type":"message","content":[{"type":"output_text","text":"{\"na"}]}]}"#.utf8)
        if case .responseTruncated? = caught({ _ = try client.extractPlainTextResponse(data: incomplete, httpResponse: ok) }) {} else {
            Issue.record("Expected responseTruncated")
        }
    }

    // MARK: - Status mapping

    @Test
    func `Auth, quota, and rate-limit statuses map by code and body`() {
        let client = makeGroq()
        let empty = Data("{}".utf8)

        if case .invalidAPIKey(provider: "Groq")? = caught({ _ = try client.extractPlainTextResponse(data: empty, httpResponse: LLMTestSupport.makeHTTPResponse(status: 401)) }) {} else {
            Issue.record("Expected invalidAPIKey(Groq)")
        }
        if case .insufficientQuota? = caught({ _ = try client.extractPlainTextResponse(data: empty, httpResponse: LLMTestSupport.makeHTTPResponse(status: 402)) }) {} else {
            Issue.record("Expected insufficientQuota on 402")
        }
        let quota = Data(#"{"error":{"message":"You exceeded your current quota","type":"insufficient_quota","code":"insufficient_quota"}}"#.utf8)
        if case .insufficientQuota? = caught({ _ = try client.extractPlainTextResponse(data: quota, httpResponse: LLMTestSupport.makeHTTPResponse(status: 429)) }) {} else {
            Issue.record("Expected insufficientQuota on 429 with billing code")
        }
        if case .rateLimited? = caught({ _ = try client.extractPlainTextResponse(data: empty, httpResponse: LLMTestSupport.makeHTTPResponse(status: 429)) }) {} else {
            Issue.record("Expected rateLimited")
        }
        if case .serverError(500, _)? = caught({ _ = try client.extractPlainTextResponse(data: empty, httpResponse: LLMTestSupport.makeHTTPResponse(status: 500)) }) {} else {
            Issue.record("Expected serverError(500)")
        }
    }

    @Test
    func `Only a body naming the model counts as a retired model`() {
        let defaults = LLMTestSupport.makeDefaults()
        defaults.set("gptOSS120B", forKey: "ai.groqModel")
        let client = makeGroq(defaults: defaults)

        let unknownModel = Data(#"{"error":{"message":"The model `openai/gpt-oss-120b` does not exist or you do not have access to it.","type":"invalid_request_error","code":"model_not_found"}}"#
            .utf8)
        if case .modelRetired("openai/gpt-oss-120b")? = caught({ _ = try client.extractPlainTextResponse(data: unknownModel, httpResponse: LLMTestSupport.makeHTTPResponse(status: 404)) }) {} else {
            Issue.record("Expected modelRetired")
        }
        #expect(defaults.string(forKey: "ai.groqModel") == GroqModel.recommendedFallback.storageKey)

        defaults.set("gptOSS120B", forKey: "ai.groqModel")
        let wrongPath = Data(#"{"error":{"message":"Not found","type":"invalid_request_error","code":null}}"#.utf8)
        if case .serverError(404, _)? = caught({ _ = try client.extractPlainTextResponse(data: wrongPath, httpResponse: LLMTestSupport.makeHTTPResponse(status: 404)) }) {} else {
            Issue.record("Expected serverError(404) for a plain 404")
        }
        #expect(defaults.string(forKey: "ai.groqModel") == "gptOSS120B", "a plain 404 must not reset the selection")

        let deepSeekStyle = Data(#"{"error":{"message":"Model Not Exist","type":"invalid_request_error","param":null,"code":"invalid_request_error"}}"#.utf8)
        if case .modelRetired? = caught({ _ = try client.extractPlainTextResponse(data: deepSeekStyle, httpResponse: LLMTestSupport.makeHTTPResponse(status: 400)) }) {} else {
            Issue.record("Expected modelRetired on a 400 that names the model")
        }

        let badRequest = Data(#"{"error":{"message":"temperature must be between 0 and 2","type":"invalid_request_error"}}"#.utf8)
        if case .invalidRequest? = caught({ _ = try client.extractPlainTextResponse(data: badRequest, httpResponse: LLMTestSupport.makeHTTPResponse(status: 400)) }) {} else {
            Issue.record("Expected invalidRequest")
        }
    }

    @Test
    func `Flat and numeric error bodies still parse`() {
        let client = makeGroq()
        let mistralStyle = Data(#"{"object":"error","message":"Invalid model: nope","type":"invalid_model","code":"1500"}"#.utf8)
        if case .modelRetired? = caught({ _ = try client.extractPlainTextResponse(data: mistralStyle, httpResponse: LLMTestSupport.makeHTTPResponse(status: 400)) }) {} else {
            Issue.record("Expected modelRetired from a flat body")
        }
        let zhipuStyle = Data(#"{"error":{"code":1211,"message":"模型不存在，请检查模型代码。"}}"#.utf8)
        if case .modelRetired? = caught({ _ = try client.extractPlainTextResponse(data: zhipuStyle, httpResponse: LLMTestSupport.makeHTTPResponse(status: 400)) }) {} else {
            Issue.record("Expected modelRetired from a numeric code")
        }
    }
}
