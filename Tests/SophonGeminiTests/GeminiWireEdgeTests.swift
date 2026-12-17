//
//  GeminiWireEdgeTests.swift
//  SophonGeminiTests
//
//  The edges of the Gemini wire: system messages, empty messages, the key
//  rejection that arrives as a 400, finish reasons, the retry delay the API
//  states in the body, the free tier's daily cap, and what reaches the log.
//

import Foundation
import Security
import SophonTestSupport
import Testing
@testable import SophonGemini

@MainActor
struct GeminiWireEdgeTests {
    private func makeClient() -> GeminiAPIClient {
        GeminiAPIClient(configuration: GeminiTestSupport.makeConfiguration())
    }

    private func body(of request: URLRequest) throws -> [String: Any] {
        try #require(LLMTestSupport.jsonObject(request.httpBody))
    }

    /// The `GeminiError` `block` throws; the lines it logs go to `recorder`.
    private func caught(recording recorder: LLMLogRecorder = LLMLogRecorder(), _ block: () throws -> Void) -> GeminiError? {
        recorder.record {
            do {
                try block()
            } catch let error as GeminiError {
                return error
            } catch {
                Issue.record("Unexpected error \(error)")
            }
            return nil
        }
    }

    // MARK: - Requests

    @Test
    func `System instructions keep only text in order and user turns keep media`() throws {
        let contents = [
            GeminiContent(parts: [.inlineData(mimeType: "image/png", data: "QUJD"), .text("Answer about this chart.")], role: .system),
            GeminiContent(parts: [.text("Use months.")], role: .system),
            GeminiContent(parts: [.inlineData(mimeType: "image/png", data: "REVG"), .text("What is the peak?")], role: .user),
            GeminiContent(parts: [.text("March.")], role: .assistant),
            GeminiContent(parts: [.text("And the low?")], role: .user),
        ]
        let body = try body(of: makeClient().buildMultiTurnRequest(contents: contents, apiKey: "k"))

        let instruction = try #require(body["system_instruction"] as? [String: Any])
        #expect(instruction["role"] == nil)
        #expect(instruction["parts"] as? [[String: String]] == [["text": "Answer about this chart."], ["text": "Use months."]])

        let turns = try #require(body["contents"] as? [[String: Any]])
        try #require(turns.compactMap { $0["role"] as? String } == ["user", "model", "user"])
        let userParts = try #require(turns[0]["parts"] as? [[String: Any]])
        try #require(userParts.count == 2)
        #expect(userParts[0]["inlineData"] as? [String: String] == ["mimeType": "image/png", "data": "REVG"])
        #expect(userParts[1]["text"] as? String == "What is the peak?")
    }

    @Test
    func `A media-only system message leaves no empty instruction`() throws {
        let contents = [
            GeminiContent(parts: [.inlineData(mimeType: "application/pdf", data: "QUJD")], role: .system),
            GeminiContent(parts: [.text("Hello")], role: .user),
        ]
        let body = try body(of: makeClient().buildMultiTurnRequest(contents: contents, apiKey: "k"))
        #expect(body["system_instruction"] == nil)
    }

    @Test
    func `Messages without parts are skipped`() throws {
        let contents = [
            GeminiContent(parts: [], role: .user),
            GeminiContent(parts: [.text("hello")], role: .user),
            GeminiContent(parts: [], role: .assistant),
            GeminiContent(parts: [], role: .system),
        ]
        let body = try body(of: makeClient().buildMultiTurnRequest(contents: contents, apiKey: "k"))

        let turns = try #require(body["contents"] as? [[String: Any]])
        #expect(turns.count == 1)
        #expect(body["system_instruction"] == nil)
    }

    @Test(arguments: [
        "", "   ", "generativelanguage.googleapis.com/v1beta/models", "https://host.test.invalid/models?tenant=SECRET",
        "https://host.test.invalid/models#SECRET", "https://user:SECRET@host.test.invalid/models",
    ])
    func `A base URL that is no endpoint fails the request as invalidEndpoint`(baseURL: String) {
        let client = GeminiAPIClient(configuration: GeminiTestSupport.makeConfiguration(apiBaseURL: baseURL))
        guard case let .invalidEndpoint(description)? = caught({ _ = try client.buildRequest(promptText: "hi", apiKey: "k") }) else {
            Issue.record("Expected invalidEndpoint for '\(baseURL)'")
            return
        }
        #expect(!description.contains("SECRET"))
    }

    // MARK: - API Key

    @Test
    func `A missing key and an unreadable one are different errors`() throws {
        #expect(try GeminiAPIClient.apiKey(from: .stored("abc")) == "abc")
        guard case .apiKeyMissing? = caught({ _ = try GeminiAPIClient.apiKey(from: .missing) }) else {
            Issue.record("Expected apiKeyMissing")
            return
        }
        guard case let .apiKeyInaccessible(status)? = caught({ _ = try GeminiAPIClient.apiKey(from: .inaccessible(errSecInteractionNotAllowed)) }) else {
            Issue.record("Expected apiKeyInaccessible")
            return
        }
        #expect(status == errSecInteractionNotAllowed)
    }

    // MARK: - Status Mapping

    @Test
    func `400 with reason API_KEY_INVALID maps to invalidAPIKey`() {
        // What the API answers a wrong key with: a 400, not a 401.
        let body = Data("""
        {"error":{"code":400,"message":"API key not valid. Please pass a valid API key.","status":"INVALID_ARGUMENT",
        "details":[{"@type":"type.googleapis.com/google.rpc.ErrorInfo","reason":"API_KEY_INVALID","domain":"googleapis.com"},
        {"@type":"type.googleapis.com/google.rpc.LocalizedMessage","locale":"en-US","message":"API key not valid."}]}}
        """.utf8)
        let recorder = LLMLogRecorder()
        let client = makeClient()

        guard case .invalidAPIKey? = caught(recording: recorder, { _ = try client.extractPlainTextResponse(data: body, httpResponse: LLMTestSupport.makeHTTPResponse(status: 400)) }) else {
            Issue.record("Expected invalidAPIKey")
            return
        }
        #expect(recorder.messages(at: .error) == ["Gemini API key rejected (HTTP 400, API_KEY_INVALID)"])
        #expect(!recorder.containsAnywhere("API key not valid"))
    }

    @Test
    func `Credential errors inside a successful HTTP response never log the echoed key`() {
        let errors = [
            #"{"code":401,"message":"Bad credential AIzaSy-secret"}"#,
            #"{"code":403,"message":"The key AIzaSy-secret was reported as leaked"}"#,
            #"{"code":400,"message":"Bad key AIzaSy-secret","details":[{"reason":"API_KEY_INVALID"}]}"#,
        ]
        for error in errors {
            let body = Data(#"{"error":\#(error)}"#.utf8)
            let recorder = LLMLogRecorder()
            let result = caught(recording: recorder) {
                _ = try makeClient().extractPlainTextResponse(data: body, httpResponse: LLMTestSupport.makeHTTPResponse(status: 200))
            }
            #expect(result?.kind == .invalidAPIKey)
            #expect(result?.detail == nil)
            #expect(!recorder.containsAnywhere("AIzaSy-secret"))
        }
    }

    @Test
    func `Invalid token usage cannot overflow a log line`() {
        let response = LLMTestSupport.makeHTTPResponse(status: 200)
        let body = Data(#"{"responseId":"r1","usageMetadata":{"promptTokenCount":-1,"candidatesTokenCount":\#(Int.max),"thoughtsTokenCount":1}}"#.utf8)
        let metadata = GeminiAPIClient.responseMetadata(data: body, response: response)
        #expect(metadata.logSuffix == "; request r1")

        let thoughtsOnly = Data(#"{"usageMetadata":{"thoughtsTokenCount":12}}"#.utf8)
        #expect(GeminiAPIClient.responseMetadata(data: thoughtsOnly, response: response).outputTokens == 12)
    }

    @Test
    func `Any other 400 stays an invalid request with the API's message`() {
        let body = Data(#"{"error":{"code":400,"message":"Invalid JSON payload received.","status":"INVALID_ARGUMENT"}}"#.utf8)
        guard case let .invalidRequest(message)? = caught({ _ = try makeClient().extractPlainTextResponse(data: body, httpResponse: LLMTestSupport.makeHTTPResponse(status: 400)) }) else {
            Issue.record("Expected invalidRequest")
            return
        }
        #expect(message == "Invalid JSON payload received.")
    }

    @Test
    func `A 403 is logged by its status name, never by its message`() {
        let body = Data(#"{"error":{"code":403,"message":"The key AIzaSy-secret-value was reported as leaked.","status":"PERMISSION_DENIED"}}"#.utf8)
        let recorder = LLMLogRecorder()

        guard case .invalidAPIKey? = caught(recording: recorder, { _ = try makeClient().extractPlainTextResponse(data: body, httpResponse: LLMTestSupport.makeHTTPResponse(status: 403)) }) else {
            Issue.record("Expected invalidAPIKey")
            return
        }
        #expect(recorder.messages(at: .error) == ["Gemini API key rejected (HTTP 403, PERMISSION_DENIED)"])
        #expect(!recorder.containsAnywhere("AIzaSy"), "not even in the private part")
    }

    @Test(arguments: [401, 403])
    func `A rejection in a shape no parser knows is never quoted`(status: Int) {
        let recorder = LLMLogRecorder()
        let body = Data(#"{"msg":"invalid credential AIzaSy-SECRETKEY1234"}"#.utf8)
        let client = makeClient()
        guard case .invalidAPIKey? = caught(recording: recorder, { _ = try client.extractPlainTextResponse(data: body, httpResponse: LLMTestSupport.makeHTTPResponse(status: status)) }) else {
            Issue.record("Expected invalidAPIKey")
            return
        }
        #expect(!recorder.entries.isEmpty)
        #expect(!recorder.containsAnywhere("SECRETKEY"), "no level carries any part of the body, public or private")
    }

    @Test(arguments: [200, 400])
    func `A wrapped authentication error has no debug detail`(status: Int) {
        let recorder = LLMLogRecorder()
        let body = Data(#"{"error":{"code":400,"message":"Account details","status":"INVALID_ARGUMENT","details":[{"reason":"API_KEY_EXPIRED"}]}}"#.utf8)
        let error = caught(recording: recorder) {
            _ = try makeClient().extractPlainTextResponse(data: body, httpResponse: LLMTestSupport.makeHTTPResponse(status: status))
        }
        #expect(error != nil)
        #expect(!recorder.containsAnywhere("Account details"))
        #expect(recorder.entries(at: .debug).isEmpty)
    }

    @Test
    func `A rate limit keeps the provider message in the error and private debug detail`() {
        let message = "Quota exceeded for quota metric 'Generate Content API requests per minute'."
        let body = Data(#"{"error":{"code":429,"message":"\#(message)","status":"RESOURCE_EXHAUSTED"}}"#.utf8)
        let recorder = LLMLogRecorder()

        guard case let .rateLimited(detail)? = caught(recording: recorder, {
            _ = try makeClient().extractPlainTextResponse(data: body, httpResponse: LLMTestSupport.makeHTTPResponse(status: 429))
        }) else {
            Issue.record("Expected rateLimited")
            return
        }
        #expect(recorder.messages(at: .warning) == ["Gemini API rate limited (HTTP 429, RESOURCE_EXHAUSTED)"])
        #expect(!recorder.contains(message))
        #expect(recorder.entries(at: .debug).compactMap(\.privateDetail) == [message])
        #expect(recorder.entries(at: .warning).allSatisfy { $0.privateDetail == nil })
        #expect(detail.providerMessage == message)
        #expect(detail.retryAfter == nil)
    }

    @Test(arguments: [200, 500])
    func `Provider status and messages containing sensitive text stay out of logs`(status: Int) {
        let recorder = LLMLogRecorder()
        let body = Data(#"{"error":{"code":500,"status":"AIzaSy-secret","message":"Private content"}}"#.utf8)
        let error = caught(recording: recorder) {
            _ = try makeClient().extractPlainTextResponse(data: body, httpResponse: LLMTestSupport.makeHTTPResponse(status: status))
        }

        guard case let .serverError(500, detail)? = error else {
            Issue.record("Expected serverError(500)")
            return
        }
        #expect(detail.providerMessage == "Private content")
        #expect(recorder.contains("HTTP"))
        #expect(!recorder.containsAnywhere("AIzaSy"))
        #expect(!recorder.containsAnywhere("Private content"))
    }

    @Test
    func `A block reason is returned intact but sensitive metadata stays out of logs`() {
        let recorder = LLMLogRecorder()
        let body = Data(#"{"responseId":"AIzaSy-secret","promptFeedback":{"blockReason":"Dana shared a file"},"candidates":[{"content":{"parts":[{"text":"Private reply"}]}}]}"#.utf8)
        let error = caught(recording: recorder) {
            _ = try makeClient().extractPlainTextResponse(data: body, httpResponse: LLMTestSupport.makeHTTPResponse(status: 200))
        }

        guard case .contentBlocked("Dana shared a file")? = error else {
            Issue.record("Expected contentBlocked")
            return
        }
        #expect(recorder.contains("Gemini response blocked"))
        #expect(!recorder.containsAnywhere("Dana"))
        #expect(!recorder.containsAnywhere("AIzaSy"))
        #expect(!recorder.containsAnywhere("Private reply"))
    }

    @Test
    func `Unexpected HTML is available only in the private debug detail`() {
        let recorder = LLMLogRecorder()
        guard case .serverError(502, _)? = caught(recording: recorder, {
            _ = try makeClient().extractPlainTextResponse(data: Data("<html>Bad Gateway</html>".utf8), httpResponse: LLMTestSupport.makeHTTPResponse(status: 502))
        }) else {
            Issue.record("Expected serverError(502)")
            return
        }
        #expect(recorder.messages(at: .error) == ["Gemini API server error (HTTP 502)"])
        #expect(!recorder.contains("Bad Gateway"))
        #expect(recorder.entries(at: .error).allSatisfy { $0.privateDetail == nil })
        #expect(recorder.entries(at: .debug).compactMap(\.privateDetail) == ["<html>Bad Gateway</html>"])
    }

    // MARK: - Retry Delay

    @Test(arguments: [429, 503])
    func `The retry delay an error states in its body travels with the error`(status: Int) {
        let body = Data("""
        {"error":{"code":\(status),"message":"Try later.","status":"UNAVAILABLE","details":[
        {"@type":"type.googleapis.com/google.rpc.QuotaFailure"},
        {"@type":"type.googleapis.com/google.rpc.RetryInfo","retryDelay":"37s"}]}}
        """.utf8)
        let error = caught { _ = try makeClient().extractPlainTextResponse(data: body, httpResponse: LLMTestSupport.makeHTTPResponse(status: status)) }
        #expect(error?.detail?.retryAfter == 37)
        #expect(error?.isRetryable == true)
    }

    @Test
    func `A Retry-After header the server sent wins over the body's delay`() {
        let body = Data(#"{"error":{"code":429,"details":[{"@type":"type.googleapis.com/google.rpc.RetryInfo","retryDelay":"37s"}]}}"#.utf8)
        let error = caught { _ = try makeClient().extractPlainTextResponse(data: body, httpResponse: LLMTestSupport.makeHTTPResponse(status: 429, headers: ["Retry-After": "2"])) }
        #expect(error?.detail?.retryAfter == 2)

        let noDelay = Data(#"{"error":{"code":429,"message":"Quota exceeded."}}"#.utf8)
        let silent = caught { _ = try makeClient().extractPlainTextResponse(data: noDelay, httpResponse: LLMTestSupport.makeHTTPResponse(status: 429)) }
        #expect(silent?.detail?.retryAfter == nil)
    }

    @Test(arguments: [("37s", 37.0), ("1.5s", 1.5), ("0s", 0.0)])
    func `A retry delay is read in seconds`(raw: String, expected: Double) throws {
        let body = Data(#"{"error":{"details":[{"retryDelay":"\#(raw)"}]}}"#.utf8)
        let error = try #require(JSONDecoder().decode(GeminiResponse.self, from: body).error)
        #expect(error.retryDelaySeconds == expected)
    }

    @Test(arguments: ["37", "soon", "-5s", "nans", "infs", ""])
    func `A retry delay that is not one is ignored`(raw: String) throws {
        let body = Data(#"{"error":{"details":[{"retryDelay":"\#(raw)"}]}}"#.utf8)
        let error = try #require(JSONDecoder().decode(GeminiResponse.self, from: body).error)
        #expect(error.retryDelaySeconds == nil)
    }

    // MARK: - Daily Quota

    private static let dailyQuotaID = "GenerateRequestsPerDayPerProjectPerModel-FreeTier"
    private static let minuteQuotaID = "GenerateRequestsPerMinutePerProjectPerModel-FreeTier"
    private static let quotaMessage = """
    You exceeded your current quota, please check your plan and billing details. For more information on this error, head to: https://ai.google.dev/gemini-api/docs/rate-limits.
    * Quota exceeded for metric: generativelanguage.googleapis.com/generate_content_free_tier_requests, limit: 50, model: gemini-3.5-flash
    Please retry in 18.383s.
    """

    /// A free-tier 429 in the shape Google's docs and public developer
    /// reports show (not a live capture): a `QuotaFailure` naming the
    /// exhausted quotas, a `Help` link, and a `RetryInfo` whose short delay
    /// Gemini sends even when the cap is the day's.
    private static func quotaBody(quotaIDs: [String], retryDelay: String = "18s") -> Data {
        let violations = quotaIDs.map { id in
            #"{"quotaMetric":"generativelanguage.googleapis.com/generate_content_free_tier_requests","quotaId":"\#(id)","#
                + #""quotaDimensions":{"location":"global","model":"gemini-3.5-flash"},"quotaValue":"50"}"#
        }
        let message = quotaMessage.replacingOccurrences(of: "\n", with: #"\n"#)
        return Data(#"""
        {"error":{"code":429,"message":"\#(message)","status":"RESOURCE_EXHAUSTED","details":[
        {"@type":"type.googleapis.com/google.rpc.QuotaFailure","violations":[\#(violations.joined(separator: ","))]},
        {"@type":"type.googleapis.com/google.rpc.Help","links":[{"description":"Learn more about Gemini API quotas","url":"https://ai.google.dev/gemini-api/docs/rate-limits"}]},
        {"@type":"type.googleapis.com/google.rpc.RetryInfo","retryDelay":"\#(retryDelay)"}]}}
        """#.utf8)
    }

    @Test
    func `The free tier's daily cap is a spent quota, not a rate limit`() {
        let recorder = LLMLogRecorder()
        let response = LLMTestSupport.makeHTTPResponse(status: 429, headers: ["x-request-id": "req-9", "Retry-After": "18"])
        let error = caught(recording: recorder) {
            _ = try makeClient().extractPlainTextResponse(data: Self.quotaBody(quotaIDs: [Self.dailyQuotaID]), httpResponse: response)
        }
        guard case let .dailyQuotaExceeded(detail)? = error else {
            Issue.record("Expected dailyQuotaExceeded, got \(String(describing: error))")
            return
        }
        #expect(error?.kind == .insufficientQuota)
        #expect(error?.isRetryable == false)
        #expect(detail.retryAfter == nil, "neither the body's 18s nor the header is when the cap lifts")
        #expect(detail.providerMessage == Self.quotaMessage)
        #expect(detail.requestID == "req-9")
        #expect(recorder.messages(at: .error) == ["Gemini API daily quota exhausted (HTTP 429, RESOURCE_EXHAUSTED, quota \(Self.dailyQuotaID))"])
        #expect(!recorder.contains("You exceeded your current quota"))
        #expect(recorder.entries(at: .error).allSatisfy { $0.privateDetail == nil })
        #expect(recorder.entries(at: .debug).first?.privateDetail?.hasPrefix("You exceeded your current quota") == true)
        #expect(recorder.messages(at: .warning).isEmpty, "no rate-limit line")
    }

    @Test
    func `A per-minute quota stays a rate limit with the wait it names`() {
        let recorder = LLMLogRecorder()
        let error = caught(recording: recorder) {
            _ = try makeClient().extractPlainTextResponse(
                data: Self.quotaBody(quotaIDs: [Self.minuteQuotaID], retryDelay: "37s"), httpResponse: LLMTestSupport.makeHTTPResponse(status: 429)
            )
        }
        guard case let .rateLimited(detail)? = error else {
            Issue.record("Expected rateLimited, got \(String(describing: error))")
            return
        }
        #expect(detail.retryAfter == 37)
        #expect(error?.isRetryable == true)
        #expect(recorder.messages(at: .warning) == ["Gemini API rate limited (HTTP 429, RESOURCE_EXHAUSTED); the server asks for 37s"])
        #expect(error?.errorDescription?.contains("37") == true)
    }

    @Test
    func `A daily violation wins over a per-minute one beside it`() {
        for quotaIDs in [[Self.minuteQuotaID, Self.dailyQuotaID], [Self.dailyQuotaID, Self.minuteQuotaID]] {
            let error = caught {
                _ = try makeClient().extractPlainTextResponse(data: Self.quotaBody(quotaIDs: quotaIDs), httpResponse: LLMTestSupport.makeHTTPResponse(status: 429))
            }
            guard case .dailyQuotaExceeded? = error else {
                Issue.record("Expected dailyQuotaExceeded for \(quotaIDs), got \(String(describing: error))")
                continue
            }
        }
    }

    @Test(arguments: [
        #"{"@type":"type.googleapis.com/google.rpc.QuotaFailure"}"#,
        #"{"@type":"type.googleapis.com/google.rpc.QuotaFailure","violations":[]}"#,
        #"{"@type":"type.googleapis.com/google.rpc.QuotaFailure","violations":[{"quotaId":"GenerateContentInputTokensPerModelPerMinute-FreeTier"}]}"#,
        #"{"@type":"type.googleapis.com/google.rpc.QuotaFailure","violations":[{"quotaMetric":"generate_requests_per_day"}]}"#,
        #"{"@type":"type.googleapis.com/google.rpc.QuotaFailure","violations":"GenerateRequestsPerDay"}"#,
        #"{"@type":"type.googleapis.com/google.rpc.QuotaFailure","violations":["GenerateRequestsPerDayPerProjectPerModel-FreeTier"]}"#,
    ])
    func `A quota failure that names no daily quota stays a rate limit`(quotaFailure: String) {
        let body = Data(#"{"error":{"code":429,"status":"RESOURCE_EXHAUSTED","details":[\#(quotaFailure),{"@type":"type.googleapis.com/google.rpc.RetryInfo","retryDelay":"37s"}]}}"#.utf8)
        let error = caught { _ = try makeClient().extractPlainTextResponse(data: body, httpResponse: LLMTestSupport.makeHTTPResponse(status: 429)) }
        guard case let .rateLimited(detail)? = error else {
            Issue.record("Expected rateLimited, got \(String(describing: error))")
            return
        }
        #expect(detail.retryAfter == 37, "the rest of the error still decodes")
    }

    @Test
    func `Quota violations decode leniently`() throws {
        let body = Data(#"""
        {"error":{"details":[{"violations":[
        "not an object",
        {"quotaId":7,"quotaMetric":"m","quotaValue":50},
        {"quotaId":"generaterequestsperdayperprojectpermodel-freetier","quotaValue":"1500"}]},
        {"retryDelay":"37s"}]}}
        """#.utf8)
        let error = try #require(JSONDecoder().decode(GeminiResponse.self, from: body).error)
        let violations = try #require(error.details?.first?.violations)
        let quotaIDs = violations.map(\.quotaId)
        let quotaValues = violations.map(\.quotaValue)
        #expect(quotaIDs == [nil, "generaterequestsperdayperprojectpermodel-freetier"])
        #expect(quotaValues == ["50", "1500"], "a number is read as its digits")
        #expect(violations.first?.quotaMetric == "m")
        #expect(error.exhaustedDailyQuotaID == "generaterequestsperdayperprojectpermodel-freetier", "PerDay matches in any case")
        #expect(error.retryDelaySeconds == 37)
    }

    @Test
    func `A daily quota reported inside a 200 body is a spent quota too`() {
        let recorder = LLMLogRecorder()
        let error = caught(recording: recorder) {
            _ = try makeClient().extractPlainTextResponse(data: Self.quotaBody(quotaIDs: [Self.dailyQuotaID]), httpResponse: LLMTestSupport.makeHTTPResponse(status: 200))
        }
        guard case let .dailyQuotaExceeded(detail)? = error else {
            Issue.record("Expected dailyQuotaExceeded, got \(String(describing: error))")
            return
        }
        #expect(detail.retryAfter == nil)
        #expect(detail.providerMessage == Self.quotaMessage)
        #expect(recorder.messages(at: .error) == ["Gemini API daily quota exhausted (code 429 in an HTTP 200 body, quota \(Self.dailyQuotaID))"])
    }

    // MARK: - Finish Reasons

    @Test(arguments: ["MAX_TOKENS", "SAFETY", "OTHER"])
    func `A partial reply includes only visible text in private debug detail`(reason: String) {
        let recorder = LLMLogRecorder()
        let body = Data(#"""
        {"candidates":[{"content":{"parts":[
          {"text":"hidden reasoning","thought":true},{"text":"visible reply","thoughtSignature":"secret signature"},
          {"inlineData":{"data":"image data"}}
        ]},"finishReason":"\#(reason)"}]}
        """#.utf8)
        let failure = caught(recording: recorder) {
            _ = try makeClient().extractPlainTextResponse(data: body, httpResponse: LLMTestSupport.makeHTTPResponse(status: 200))
        }

        #expect(failure != nil)
        #expect(!recorder.contains("visible reply"))
        #expect(recorder.entries(at: .debug).compactMap(\.privateDetail) == ["visible reply"])
        #expect(recorder.entries(at: .warning).allSatisfy { $0.privateDetail == nil })
        #expect(!recorder.containsAnywhere("hidden reasoning"))
        #expect(!recorder.containsAnywhere("secret signature"))
        #expect(!recorder.containsAnywhere("image data"))
    }

    @Test(arguments: ["SAFETY", "RECITATION", "LANGUAGE", "BLOCKLIST", "PROHIBITED_CONTENT", "SPII", "IMAGE_SAFETY", "ESCALATION", "PUP_LIMITED_DISABLED"])
    func `A refused candidate is content blocked, with the reason`(reason: String) {
        let body = GeminiTestSupport.responseBody(text: "partial", finishReason: reason)
        guard case let .contentBlocked(blocked)? = caught({ _ = try makeClient().extractPlainTextResponse(data: body, httpResponse: LLMTestSupport.makeHTTPResponse(status: 200)) }) else {
            Issue.record("Expected contentBlocked for \(reason)")
            return
        }
        #expect(blocked == reason)
    }

    @Test(arguments: ["OTHER", "MALFORMED_FUNCTION_CALL", "UNEXPECTED_TOOL_CALL", "MALFORMED_RESPONSE", "A_REASON_ADDED_LATER"])
    func `A candidate that ended early for another reason is not a complete answer`(reason: String) {
        let recorder = LLMLogRecorder()
        let body = GeminiTestSupport.responseBody(text: "partial text", finishReason: reason)
        guard case .invalidResponse(.unexpectedFinish)? = caught(recording: recorder, {
            _ = try makeClient().extractPlainTextResponse(data: body, httpResponse: LLMTestSupport.makeHTTPResponse(status: 200))
        }) else {
            Issue.record("Expected invalidResponse(.unexpectedFinish) for \(reason)")
            return
        }
        #expect(recorder.messages(at: .warning) == ["Gemini response ended early (\(reason))"])
    }

    @Test(arguments: ["STOP", "FINISH_REASON_UNSPECIFIED"])
    func `A normal stop hands back the text`(reason: String) throws {
        let body = GeminiTestSupport.responseBody(text: "hello", finishReason: reason)
        #expect(try makeClient().extractPlainTextResponse(data: body, httpResponse: LLMTestSupport.makeHTTPResponse(status: 200)) == "hello")
    }

    @Test
    func `An empty response says why in the log`() {
        let recorder = LLMLogRecorder()
        let body = Data(#"{"candidates":[{"content":{"parts":[]},"finishReason":"STOP"}]}"#.utf8)
        guard case .invalidResponse(.emptyText)? = caught(recording: recorder, {
            _ = try makeClient().extractPlainTextResponse(data: body, httpResponse: LLMTestSupport.makeHTTPResponse(status: 200))
        }) else {
            Issue.record("Expected invalidResponse(.emptyText)")
            return
        }
        #expect(recorder.messages(at: .warning) == ["Gemini response carried no text (finish reason: STOP)"])
    }

    @Test
    func `A body that is not a response, and an API error inside a 200, say which step failed`() {
        let recorder = LLMLogRecorder()
        guard case .invalidResponse(.undecodableEnvelope)? = caught(recording: recorder, {
            _ = try makeClient().extractPlainTextResponse(data: Data("upstream timeout".utf8), httpResponse: LLMTestSupport.makeHTTPResponse(status: 200))
        }) else {
            Issue.record("Expected invalidResponse(.undecodableEnvelope)")
            return
        }
        #expect(recorder.messages(at: .error).first?.hasPrefix("Failed to decode the Gemini response (HTTP 200, 16 bytes): data corrupted at the top level") == true)
        #expect(!recorder.contains("upstream timeout"))
        #expect(recorder.entries(at: .error).allSatisfy { $0.privateDetail == nil })

        let inBody = Data(#"{"error":{"code":503,"message":"The model is overloaded.","status":"UNAVAILABLE"}}"#.utf8)
        let embeddedRecorder = LLMLogRecorder()
        guard case let .serverError(code, detail)? = caught(recording: embeddedRecorder, {
            _ = try makeClient().extractPlainTextResponse(data: inBody, httpResponse: LLMTestSupport.makeHTTPResponse(status: 200))
        }) else {
            Issue.record("Expected serverError")
            return
        }
        #expect(code == 503)
        #expect(detail.providerMessage == "The model is overloaded.")
        #expect(!embeddedRecorder.contains("The model is overloaded."))
        #expect(embeddedRecorder.entries(at: .debug).compactMap(\.privateDetail) == ["The model is overloaded."])
    }

    // MARK: - Retired Model

    @Test
    func `A 404 resets the selection when the request named the stored model`() {
        let defaults = LLMTestSupport.makeDefaults()
        defaults.set("gemini37Flash", forKey: "ai.geminiModel")
        let client = GeminiAPIClient(configuration: GeminiTestSupport.makeConfiguration(defaults: defaults, fallbackModel: .gemini35FlashLite))
        let response = LLMTestSupport.makeHTTPResponse(status: 404, url: "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.7-flash:generateContent")

        guard case let .modelRetired(name)? = caught({ _ = try client.extractPlainTextResponse(data: Data("{}".utf8), httpResponse: response) }) else {
            Issue.record("Expected modelRetired")
            return
        }
        #expect(name == "gemini-3.7-flash")
        #expect(defaults.string(forKey: "ai.geminiModel") == "gemini35FlashLite")
    }

    @Test
    func `A fallback outside the app's roster resets to a model the app offers`() {
        let defaults = LLMTestSupport.makeDefaults()
        defaults.set("gemini37Flash", forKey: "ai.geminiModel")
        let configuration = GeminiTestSupport.makeConfiguration(
            defaults: defaults,
            defaultModel: .gemini38Flash,
            fallbackModel: .gemini31FlashLite,
            availableModels: [.gemini31Pro, .gemini37Flash, .gemini38Flash]
        )
        let client = GeminiAPIClient(configuration: configuration)

        guard case .modelRetired? = caught({ _ = try client.extractPlainTextResponse(data: Data("{}".utf8), httpResponse: LLMTestSupport.makeHTTPResponse(status: 404)) }) else {
            Issue.record("Expected modelRetired")
            return
        }
        #expect(defaults.string(forKey: "ai.geminiModel") == "gemini38Flash", "the app's default, not the paid flagship that leads the roster")
        #expect(client.currentModelID == "gemini-3.8-flash")
    }
}
