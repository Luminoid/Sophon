//
//  LLMMockURLProtocol.swift
//  SophonTestSupport
//
//  Returns a fixed sequence of canned responses, one per request, so a retry
//  loop can be driven deterministically. Stubs and recorded requests are keyed
//  by request host: Swift Testing runs distinct suites in parallel in one
//  process, so provider suites that talk to different hosts never consume
//  each other's stubs. Suites sharing a host must be `.serialized`.
//

import Foundation

public final class LLMMockURLProtocol: URLProtocol {
    public struct Stub: Sendable {
        public let statusCode: Int
        public let body: Data
        public let headers: [String: String]
        /// When set, the request fails with this transport error and no response.
        public let failure: URLError.Code?

        public init(statusCode: Int, body: Data, headers: [String: String] = [:]) {
            self.statusCode = statusCode
            self.body = body
            self.headers = headers
            failure = nil
        }

        public init(statusCode: Int, json: String, headers: [String: String] = [:]) {
            self.init(statusCode: statusCode, body: Data(json.utf8), headers: headers)
        }

        private init(failure: URLError.Code) {
            statusCode = 0
            body = Data()
            headers = [:]
            self.failure = failure
        }

        /// A request that never gets a response: a timeout, a lost connection, a cancellation.
        public static func failure(_ code: URLError.Code) -> Self {
            Self(failure: code)
        }
    }

    private struct HostState {
        var stubs: [Stub] = []
        var repeatsLastStub = true
        var requests: [URLRequest] = []
        var served = 0
    }

    // URLSession calls startLoading on its own worker queue while tests read on
    // the MainActor; the lock keeps the shared state coherent either way.
    private static let lock = NSLock()
    private nonisolated(unsafe) static var states: [String: HostState] = [:]

    /// Keep the last 64 requests per host (bodies included), so a suite that
    /// never resets cannot hold every payload of the run.
    private static let recordedRequestCap = 64

    /// Queue `stubs` for requests to `host` and start the host from a clean
    /// slate: earlier stubs, recordings, and the served count are dropped.
    /// With `repeatingLast` (the default) the last stub answers every request
    /// past the end of the queue, which suits "always fails" and paging
    /// scenarios; without it such a request fails, so a client that sends
    /// more requests than expected cannot pass unnoticed.
    public static func setStubs(_ stubs: [Stub], for host: String, repeatingLast: Bool = true) {
        lock.withLock {
            states[host] = HostState(stubs: stubs, repeatsLastStub: repeatingLast)
        }
    }

    /// The most recent requests to `host` since its stubs were set, in order
    /// (at most 64; `requestCount(for:)` has the true total).
    public static func requests(for host: String) -> [URLRequest] {
        lock.withLock { states[host]?.requests ?? [] }
    }

    /// How many requests `host` has received since its stubs were set.
    public static func requestCount(for host: String) -> Int {
        lock.withLock { states[host]?.served ?? 0 }
    }

    public static func reset(host: String) {
        lock.withLock { states[host] = HostState() }
    }

    /// A session that routes every request through the mock.
    public static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [LLMMockURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    // URLProtocol requirements are `class func`s, so `static` cannot override them.
    // swiftlint:disable static_over_final_class
    override public class func canInit(with _: URLRequest) -> Bool {
        true
    }

    override public class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    // swiftlint:enable static_over_final_class

    override public func startLoading() {
        let host = request.url?.host() ?? ""
        // Capture the body too: URLSession strips httpBody from the request it hands
        // to a protocol, so read the stream the caller left behind. Outside the
        // lock: a large upload must not hold up every other host's requests.
        var recorded = request
        if recorded.httpBody == nil, let stream = request.httpBodyStream {
            recorded.httpBody = Self.readAll(stream)
        }

        let nextStub: Stub? = Self.lock.withLock {
            var state = Self.states[host] ?? HostState()
            defer { Self.states[host] = state }
            state.requests.append(recorded)
            if state.requests.count > Self.recordedRequestCap {
                state.requests.removeFirst(state.requests.count - Self.recordedRequestCap)
            }
            state.served += 1
            guard !state.stubs.isEmpty else { return nil }
            let index = state.served - 1
            if index < state.stubs.count { return state.stubs[index] }
            return state.repeatsLastStub ? state.stubs[state.stubs.count - 1] : nil
        }

        // No stub for the request: fail at once rather than wait for a timeout.
        guard let stub = nextStub else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        if let failure = stub.failure {
            client?.urlProtocol(self, didFailWithError: URLError(failure))
            return
        }
        guard let url = request.url ?? URL(string: "https://example.com"),
              let response = HTTPURLResponse(url: url, statusCode: stub.statusCode, httpVersion: nil, headerFields: stub.headers) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: stub.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override public func stopLoading() {}

    private static func readAll(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        let bufferSize = 64 * 1024
        var buffer = [UInt8](repeating: 0, count: bufferSize)
        // `hasBytesAvailable` can read false before the first chunk arrives, so
        // the loop runs on what `read` returns: 0 at the end, negative on an error.
        while true {
            let read = stream.read(&buffer, maxLength: bufferSize)
            guard read > 0 else { break }
            data.append(buffer, count: read)
        }
        return data
    }
}
