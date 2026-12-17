//
//  LLMHTTPTests.swift
//  SophonCoreTests
//
//  The HTTP plumbing the clients share: Retry-After parsing in both header
//  forms, retry classification, base-URL normalizing, and the transport step
//  (a cancellation leaves as `CancellationError`, a failure as the caller's error).
//

import Foundation
import SophonCore
import SophonTestSupport
import Testing

@Suite(.serialized)
struct LLMHTTPTests {
    private static let host = "transport.test.invalid"

    private struct TransportFailure: Error {
        let underlying: any Error
    }

    private struct NotHTTP: Error {}

    private static let httpDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return formatter
    }()

    private static func response(status: Int = 429, headers: [String: String]) throws -> HTTPURLResponse {
        let url = try #require(URL(string: "https://example.com"))
        return try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers))
    }

    private static func response(retryAfter: String?) throws -> HTTPURLResponse {
        try response(headers: retryAfter.map { ["Retry-After": $0] } ?? [:])
    }

    private static func perform(_ stubs: [LLMMockURLProtocol.Stub], recorder: LLMLogRecorder) async throws -> (Data, HTTPURLResponse) {
        LLMMockURLProtocol.setStubs(stubs, for: host)
        let url = try #require(URL(string: "https://\(host)/v1/thing?token=secret"))
        let session = LLMMockURLProtocol.makeSession()
        defer { session.finishTasksAndInvalidate() }
        return try await recorder.record {
            try await LLMHTTP.perform(
                URLRequest(url: url),
                session: session,
                providerName: "Fake",
                requestFailed: { TransportFailure(underlying: $0) },
                invalidResponse: { NotHTTP() }
            )
        }
    }

    // MARK: - Retry-After

    @Test
    func `Retry-After in seconds is parsed and clamped`() throws {
        #expect(try LLMHTTP.retryAfterSeconds(from: Self.response(retryAfter: "3"), cap: 6) == 3)
        #expect(try LLMHTTP.retryAfterSeconds(from: Self.response(retryAfter: " 3 "), cap: 6) == 3)
        #expect(try LLMHTTP.retryAfterSeconds(from: Self.response(retryAfter: "9999"), cap: 6) == 6)
        #expect(try LLMHTTP.retryAfterSeconds(from: Self.response(retryAfter: "inf"), cap: 6) == 6)
        #expect(try LLMHTTP.retryAfterSeconds(from: Self.response(retryAfter: "-1"), cap: 6) == nil)
        #expect(try LLMHTTP.retryAfterSeconds(from: Self.response(retryAfter: "nan"), cap: 6) == nil)
        #expect(try LLMHTTP.retryAfterSeconds(from: Self.response(retryAfter: nil), cap: 6) == nil)
        #expect(try LLMHTTP.retryAfterSeconds(from: Self.response(retryAfter: "soon"), cap: 6) == nil)
    }

    @Test
    func `Retry-After as an HTTP date becomes a delay from now`() throws {
        let future = Self.httpDateFormatter.string(from: Date().addingTimeInterval(30))
        let delay = try #require(try LLMHTTP.retryAfterSeconds(from: Self.response(retryAfter: future), cap: 60))
        #expect(delay > 25 && delay <= 30)
        #expect(try LLMHTTP.retryAfterSeconds(from: Self.response(retryAfter: future), cap: 6) == 6)

        let past = Self.httpDateFormatter.string(from: Date().addingTimeInterval(-30))
        #expect(try LLMHTTP.retryAfterSeconds(from: Self.response(retryAfter: past), cap: 6) == 0)
        #expect(try LLMHTTP.retryAfterSeconds(from: Self.response(retryAfter: "Wed, 21 Oct 2015 07:28:00 GMT"), cap: 6) == 0)
    }

    @Test
    func `An HTTP-date Retry-After is measured against the response's own Date`() throws {
        // A server clock an hour behind this device's: the wait is still the 20 s the server meant.
        let headers = ["Date": "Wed, 21 Oct 2015 07:28:00 GMT", "Retry-After": "Wed, 21 Oct 2015 07:28:20 GMT"]
        #expect(try LLMHTTP.retryAfterSeconds(from: Self.response(headers: headers), cap: 60) == 20)
    }

    // MARK: - Classification

    @Test(arguments: [408, 425, 429, 500, 502, 503, 504, 520, 522, 524, 529])
    func `Transient statuses are retried`(status: Int) {
        #expect(LLMHTTP.isRetryableServerCode(status))
    }

    @Test(arguments: [200, 400, 401, 403, 404, 409, 413, 422, 501, 505, 600])
    func `Permanent statuses are not retried`(status: Int) {
        #expect(!LLMHTTP.isRetryableServerCode(status))
    }

    @Test
    func `A cancelled request is told apart from a transport failure`() {
        #expect(LLMHTTP.isCancellation(CancellationError()))
        #expect(LLMHTTP.isCancellation(URLError(.cancelled)))
        #expect(!LLMHTTP.isCancellation(URLError(.timedOut)))
        #expect(!LLMHTTP.isCancellation(URLError(.notConnectedToInternet)))
        #expect(!LLMHTTP.isRetryableURLError(URLError(.cancelled)), "a cancellation is never retried")
        #expect(LLMHTTP.isRetryableURLError(URLError(.timedOut)))
        #expect(!LLMHTTP.isRetryableURLError(URLError(.secureConnectionFailed)))
    }

    // MARK: - URLs

    @Test(arguments: [
        ("https://api.example.com/v1", "https://api.example.com/v1/"),
        ("https://api.example.com/v1/", "https://api.example.com/v1/"),
        ("https://api.example.com/v1///", "https://api.example.com/v1/"),
        ("  https://api.example.com/v1/\n", "https://api.example.com/v1/"),
    ])
    func `Base URLs normalize to one trailing slash`(input: String, expected: String) {
        #expect(LLMHTTP.normalizedBaseURL(input) == expected)
    }

    @Test
    func `A usable endpoint has an http scheme and a host`() throws {
        #expect(try LLMHTTP.isUsableEndpoint(#require(URL(string: "https://api.example.com/v1/"))))
        #expect(try LLMHTTP.isUsableEndpoint(#require(URL(string: "http://localhost:11434/v1"))))
        #expect(try !LLMHTTP.isUsableEndpoint(#require(URL(string: "/v1/models"))))
        #expect(try !LLMHTTP.isUsableEndpoint(#require(URL(string: "ftp://api.example.com"))))
        #expect(try !LLMHTTP.isUsableEndpoint(#require(URL(string: "https:///v1"))))
    }

    // MARK: - Request Body

    @Test
    func `The requested model is read from the body that was sent`() async {
        #expect(await LLMHTTP.modelID(inRequestBody: Data(#"{"messages":[{"role":"user","content":"the \"model\": \"decoy\""}],"model":"gpt-4.1-nano"}"#.utf8)) == "gpt-4.1-nano")
        #expect(await LLMHTTP.modelID(inRequestBody: Data(#"{"model":"claude-opus-5-5","max_tokens":16000}"#.utf8)) == "claude-opus-5-5")
        #expect(await LLMHTTP.modelID(inRequestBody: Data(#"{"contents":[]}"#.utf8)) == nil)
        #expect(await LLMHTTP.modelID(inRequestBody: Data(#"{"model":42}"#.utf8)) == nil)
        #expect(await LLMHTTP.modelID(inRequestBody: Data("not json".utf8)) == nil)
        #expect(await LLMHTTP.modelID(inRequestBody: nil) == nil)
    }

    /// `JSONEncoder` keeps no key order, so two encodes of one value can differ.
    @Test
    func `The body encoder sorts keys, so one value always encodes to the same bytes`() throws {
        struct Body: Encodable {
            let model = "m"
            let messages = ["a", "b"]
            let temperature = 0.1
            let extra = ["zeta": 1, "alpha": 2, "mid": 3]
        }
        let encodings = try Set((0 ..< 20).map { _ in try LLMHTTP.makeBodyEncoder().encode(Body()) })
        #expect(encodings.count == 1)
        #expect(encodings.first.flatMap { String(data: $0, encoding: .utf8) } == #"{"extra":{"alpha":2,"mid":3,"zeta":1},"messages":["a","b"],"model":"m","temperature":0.1}"#)
    }

    // MARK: - Body Preview

    @Test(arguments: [401, 403])
    func `An unrecognized body is not quoted for a rejected credential`(status: Int) {
        let body = Data(#"{"msg":"invalid credential sk-live-SECRETKEY1234"}"#.utf8)
        let detail = LLMHTTP.unrecognizedBodyDetail(body, status: status)
        #expect(!detail.contains("SECRETKEY"))
        #expect(detail.hasPrefix("\(body.count) bytes"))
    }

    @Test
    func `An unrecognized body is quoted for every other status`() {
        #expect(LLMHTTP.unrecognizedBodyDetail(Data("<html>Bad Gateway</html>".utf8), status: 502) == "<html>Bad Gateway</html>")
        #expect(LLMHTTP.unrecognizedBodyDetail(Data("upstream timeout".utf8), status: 400) == "upstream timeout")
    }

    @Test
    func `A body preview is cut to its limit and survives bytes that are not text`() {
        #expect(LLMHTTP.bodyPreview(Data("<html>Bad Gateway</html>".utf8)) == "<html>Bad Gateway</html>")
        #expect(LLMHTTP.bodyPreview(Data(String(repeating: "a", count: 500).utf8)).count == 300)
        #expect(LLMHTTP.bodyPreview(Data("abcdef".utf8), limit: 3) == "abc")
        #expect(LLMHTTP.bodyPreview(Data("abc".utf8), limit: -1).isEmpty)

        // "é" is two bytes; a cut through the middle leaves a replacement character, not a crash or nil.
        #expect(LLMHTTP.bodyPreview(Data("é".utf8), limit: 1) == "\u{FFFD}")
        #expect(LLMHTTP.bodyPreview(Data([0xFF, 0xFE, 0x41])).hasSuffix("A"))
    }

    // MARK: - Transport

    @Test
    func `The transport step returns the body with its HTTP response`() async throws {
        let recorder = LLMLogRecorder()
        let (data, response) = try await Self.perform([.init(statusCode: 503, json: #"{"ok":false}"#)], recorder: recorder)
        #expect(data == Data(#"{"ok":false}"#.utf8))
        #expect(response.statusCode == 503, "a status is the caller's to classify, not a transport failure")
        let debug = recorder.entries(at: .debug)
        #expect(debug.first?.message.contains("GET start") == true)
        #expect(debug.first?.privateDetail == "https://\(Self.host)")
        #expect(debug.last?.message.contains("HTTP 503 in ") == true)
        #expect(debug.last?.message.contains("response bytes") == true)
        #expect(!recorder.containsAnywhere("/v1/thing"))
        #expect(!recorder.containsAnywhere("secret"))
        #expect(!recorder.containsAnywhere("false"))
    }

    @Test
    func `A cancelled request leaves as CancellationError and logs at info`() async {
        let recorder = LLMLogRecorder()
        await #expect(throws: CancellationError.self) {
            _ = try await Self.perform([.failure(.cancelled)], recorder: recorder)
        }
        #expect(recorder.messages(at: .info) == ["Fake API request cancelled"])
        #expect(recorder.messages(at: .error).isEmpty)
    }

    @Test
    func `A transport failure leaves as the caller's error and logs at error`() async {
        let recorder = LLMLogRecorder()
        do {
            _ = try await Self.perform([.failure(.timedOut)], recorder: recorder)
            Issue.record("Expected a transport failure")
        } catch let failure as TransportFailure {
            #expect((failure.underlying as? URLError)?.code == .timedOut)
        } catch {
            Issue.record("Expected TransportFailure, got \(error)")
        }
        let errors = recorder.entries(at: .error)
        #expect(errors.count == 1)
        #expect(errors.first?.message == "Fake API request failed (GET, 0 request bytes) [NSURLErrorDomain -1001]", "the URLError code, never its localized text")
        #expect(errors.first?.category == "Core")
        #expect(errors.first?.privateDetail == nil)
        #expect(recorder.entries(at: .debug).first?.privateDetail == "https://\(Self.host)")
        #expect(recorder.contains("transport ended after"))
        #expect(!recorder.containsAnywhere("token=secret"))
    }

    @Test
    func `The request ID comes from either header providers use`() throws {
        #expect(try LLMHTTP.requestID(in: Self.response(headers: ["request-id": "req_011"])) == "req_011")
        #expect(try LLMHTTP.requestID(in: Self.response(headers: ["X-Request-Id": " abc "])) == "abc")
        #expect(try LLMHTTP.requestID(in: Self.response(headers: ["x-request-id": ""])) == nil)
        #expect(try LLMHTTP.requestID(in: Self.response(headers: [:])) == nil)
    }

    @Test
    func `Response metadata reads as a log suffix`() {
        #expect(LLMResponseMetadata().logSuffix.isEmpty)
        #expect(LLMResponseMetadata(requestID: "r1").logSuffix == "; request r1")
        #expect(LLMResponseMetadata(inputTokens: 10).logSuffix == "; tokens 10 in, ? out")
        #expect(LLMResponseMetadata(requestID: "r1", inputTokens: 10, outputTokens: 20).logSuffix == "; request r1; tokens 10 in, 20 out")
    }

    @Test
    func `The owned session keeps nothing between calls`() {
        let session = LLMHTTP.makeSession(requestTimeout: 12, resourceTimeout: 34)
        defer { session.invalidateAndCancel() }
        #expect(session.configuration.timeoutIntervalForRequest == 12)
        #expect(session.configuration.timeoutIntervalForResource == 34)
        #expect(session.configuration.urlCache == nil)
        #expect(session.configuration.httpCookieStorage == nil)
    }
}

extension LLMHTTPTests {
    @Test
    func `Only same-origin redirects can carry a request body and custom authorization headers`() throws {
        let source = try #require(URL(string: "https://api.example.test/v1"))
        let allowed = try #require(URL(string: "https://API.example.test:443/v2?cursor=next"))
        #expect(LLMHTTP.allowsRedirect(from: source, to: allowed))
        for url in ["http://api.example.test", "https://api.example.test:8443", "https://other.example.test", "https://name:pass@api.example.test"] {
            let target = try #require(URL(string: url))
            #expect(!LLMHTTP.allowsRedirect(from: source, to: target))
        }
        #expect(LLMHTTP.endpointDescription("https://api.example.test/private?token=secret") == "https://api.example.test")
        #expect(LLMHTTP.endpointDescription("https://name:pass@api.example.test") == "invalid URL")
    }
}
