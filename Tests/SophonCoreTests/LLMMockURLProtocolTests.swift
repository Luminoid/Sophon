//
//  LLMMockURLProtocolTests.swift
//  SophonCoreTests
//
//  The mock transport the provider suites stand on: stub order, the repeat
//  and strict modes, request and body recording, and transport failures.
//

import Foundation
import SophonTestSupport
import Testing

@Suite(.serialized)
struct LLMMockURLProtocolTests {
    private static let host = "mock.test.invalid"

    private static func send(_ body: Data? = nil, path: String = "/v1/thing") async throws -> (Data, Int) {
        let url = try #require(URL(string: "https://\(host)\(path)"))
        var request = URLRequest(url: url)
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
        }
        let session = LLMMockURLProtocol.makeSession()
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        return try (data, #require(response as? HTTPURLResponse).statusCode)
    }

    @Test
    func `Stubs answer in order, and the last one repeats`() async throws {
        LLMMockURLProtocol.setStubs([.init(statusCode: 503, json: "{}"), .init(statusCode: 200, json: #"{"ok":true}"#)], for: Self.host)

        #expect(try await Self.send().1 == 503)
        #expect(try await Self.send().1 == 200)
        #expect(try await Self.send().1 == 200)
        #expect(LLMMockURLProtocol.requestCount(for: Self.host) == 3)
    }

    @Test
    func `In strict mode a request past the last stub fails`() async throws {
        LLMMockURLProtocol.setStubs([.init(statusCode: 200, json: "{}")], for: Self.host, repeatingLast: false)

        #expect(try await Self.send().1 == 200)
        await #expect(throws: URLError.self) {
            _ = try await Self.send()
        }
        #expect(LLMMockURLProtocol.requestCount(for: Self.host) == 2, "the refused request still counts")
    }

    @Test
    func `A host with no stubs fails at once instead of waiting for a timeout`() async {
        LLMMockURLProtocol.reset(host: Self.host)
        await #expect(throws: URLError.self) {
            _ = try await Self.send()
        }
    }

    @Test
    func `Setting stubs starts the host from a clean slate`() async throws {
        LLMMockURLProtocol.setStubs([.init(statusCode: 500, json: "{}")], for: Self.host)
        _ = try await Self.send()
        _ = try await Self.send()

        LLMMockURLProtocol.setStubs([.init(statusCode: 201, json: "{}"), .init(statusCode: 202, json: "{}")], for: Self.host)
        #expect(LLMMockURLProtocol.requestCount(for: Self.host) == 0)
        #expect(LLMMockURLProtocol.requests(for: Self.host).isEmpty)
        #expect(try await Self.send().1 == 201, "the served count restarts with the stubs")
    }

    @Test
    func `Requests are recorded with their bodies`() async throws {
        LLMMockURLProtocol.setStubs([.init(statusCode: 200, json: "{}")], for: Self.host)
        // Larger than one read buffer, so the stream is drained in several reads.
        let body = Data(repeating: UInt8(ascii: "a"), count: 200_000)
        _ = try await Self.send(body, path: "/v1/upload")

        let recorded = try #require(LLMMockURLProtocol.requests(for: Self.host).first)
        #expect(recorded.url?.path() == "/v1/upload")
        #expect(recorded.httpMethod == "POST")
        #expect(recorded.httpBody == body)
    }

    @Test
    func `Recording keeps the last 64 requests while the count keeps the total`() async throws {
        LLMMockURLProtocol.setStubs([.init(statusCode: 200, json: "{}")], for: Self.host)
        for index in 0 ..< 70 {
            _ = try await Self.send(path: "/v1/thing/\(index)")
        }
        #expect(LLMMockURLProtocol.requestCount(for: Self.host) == 70)
        let recorded = LLMMockURLProtocol.requests(for: Self.host)
        #expect(recorded.count == 64)
        #expect(recorded.first?.url?.path() == "/v1/thing/6")
        #expect(recorded.last?.url?.path() == "/v1/thing/69")
    }

    @Test
    func `A failure stub fails the request with its transport error`() async {
        LLMMockURLProtocol.setStubs([.failure(.timedOut)], for: Self.host)
        do {
            _ = try await Self.send()
            Issue.record("Expected a transport error")
        } catch {
            #expect((error as? URLError)?.code == .timedOut)
        }
    }
}
