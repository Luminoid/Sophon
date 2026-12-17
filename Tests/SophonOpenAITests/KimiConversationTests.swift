//
//  KimiConversationTests.swift
//  SophonOpenAITests
//

import Foundation
import SophonCore
import SophonTestSupport
import Testing
@testable import SophonOpenAI

@MainActor
struct KimiConversationTests {
    private static let response = #"{"choices":[{"message":{"role":"assistant","content":"hello","reasoning_content":"opaque-private-fixture"},"finish_reason":"stop"}]}"#

    private func makeClient(host: String, region: OpenAIEndpointRegion = .china) throws -> KimiAPIClient {
        var endpoint = KimiModel.endpoint(region: region)
        endpoint.baseURL = try #require(URL(string: "https://\(host)/v1"))
        let configuration = KimiClientConfiguration(keychainAccount: "com.sophon.tests.kimi", endpoint: endpoint, defaults: LLMTestSupport.makeDefaults())
        return KimiAPIClient(configuration: configuration, session: LLMMockURLProtocol.makeSession())
    }

    @Test
    func `Kimi continuation stays inside the originating client and is absent from portable messages and logs`() async throws {
        let host = "kimi-session.test.invalid"
        let client = try makeClient(host: host)
        let recorder = LLMLogRecorder()
        let user = LLMMessage(parts: [.text("one")], role: .user)
        LLMMockURLProtocol.setStubs([.init(statusCode: 200, json: Self.response)], for: host)
        let turn = try await recorder.record {
            try await client.generateReply(label: "chat", contents: [user], apiKey: "test-key")
        }
        #expect(turn.parts == [.text("hello")])
        #expect(turn.role == .assistant)
        let exported = try JSONEncoder().encode(turn)
        #expect(exported.range(of: Data("opaque-private-fixture".utf8)) == nil)
        #expect(!String(reflecting: turn).contains("opaque-private-fixture"))
        #expect(!recorder.containsAnywhere("opaque-private-fixture"))

        let history = [user, turn, user]
        let request = try client.buildMultiTurnRequest(contents: history, apiKey: "test-key")
        let messages = try #require(LLMTestSupport.jsonObject(request.httpBody)?["messages"] as? [[String: Any]])
        try #require(messages.count == 3)
        #expect(messages[1]["role"] as? String == "assistant")
        #expect(messages[1]["reasoning_content"] as? String == "opaque-private-fixture")
        #expect(messages[0]["reasoning_content"] == nil && messages[2]["reasoning_content"] == nil)

        let other = GroqAPIClient(configuration: GroqClientConfiguration(keychainAccount: "com.sophon.tests.groq", defaults: LLMTestSupport.makeDefaults()))
        let isolated = try [
            makeClient(host: host).buildMultiTurnRequest(contents: history, apiKey: "test-key"),
            makeClient(host: "international.test.invalid", region: .international).buildMultiTurnRequest(contents: history, apiKey: "test-key"),
            client.buildMultiTurnRequest(contents: history, apiKey: "test-key", modelID: "kimi-k2.6"),
            other.buildMultiTurnRequest(contents: history, apiKey: "test-key"),
        ]
        for request in isolated {
            let body = try #require(request.httpBody)
            #expect(body.range(of: Data("reasoning_content".utf8)) == nil)
            #expect(body.range(of: Data("opaque-private-fixture".utf8)) == nil)
        }
    }

    @Test
    func `A chat retry override limits attempts without changing the client configuration`() async throws {
        let host = "kimi-override.test.invalid"
        let client = try makeClient(host: host)
        let user = LLMMessage(parts: [.text("one")], role: .user)
        let policy = LLMRetryPolicy(maxAttempts: 2, baseDelay: 0, usesJitter: false)
        LLMMockURLProtocol.setStubs([
            .init(statusCode: 503, json: "{}"),
            .init(statusCode: 503, json: "{}"),
            .init(statusCode: 200, json: Self.response),
        ], for: host)

        await #expect(throws: OpenAIError.self) {
            try await client.generateReply(label: "chat", contents: [user], retryPolicy: policy, apiKey: "test-key")
        }
        #expect(LLMMockURLProtocol.requestCount(for: host) == 2)
        #expect(client.configuration.retryPolicy == .default)
    }

    @Test
    func `Text generation keeps custom IDs in private debug details and omits conversation content`() async throws {
        let host = "kimi-text.test.invalid"
        let client = try makeClient(host: host)
        client.modelStore.select(.custom("kimi-k3-private-deployment"))
        let recorder = LLMLogRecorder()
        let user = LLMMessage(parts: [.text("one")], role: .user)
        LLMMockURLProtocol.setStubs([.init(statusCode: 200, json: Self.response)], for: host)
        let text = try await recorder.record {
            try await client.generateText(label: "chat", contents: [user], temperature: 0.3, retryPolicy: nil, apiKey: "test-key")
        }
        #expect(text == "hello")
        #expect(recorder.contains("custom succeeded"))
        #expect(!recorder.contains("private-deployment"))
        #expect(recorder.entries(at: .debug).contains { $0.privateDetail == "kimi-k3-private-deployment" })
        #expect(!recorder.containsAnywhere("test-key"))
        #expect(!recorder.containsAnywhere("hello"))
        #expect(!recorder.containsAnywhere("opaque-private-fixture"))
    }
}
