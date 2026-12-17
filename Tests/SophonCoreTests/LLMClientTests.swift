//
//  LLMClientTests.swift
//  SophonCoreTests
//

import SophonCore
import Testing

@MainActor
struct LLMClientTests {
    private final class TextClient: LLMClient {
        let providerDisplayName = "Test"
        let currentModelID = "test"
        var policies: [LLMRetryPolicy?] = []

        func loadAPIKey() -> String? {
            nil
        }

        func listModels() async throws -> [LLMRemoteModel] {
            []
        }

        func generateStructured<T: Decodable>(
            _: T.Type, label _: String, prompt _: String, parts _: [LLMPart], schema _: LLMSchema?, temperature _: Double, retryPolicy _: LLMRetryPolicy?
        ) async throws -> T {
            throw CancellationError()
        }

        func generateText(label: String, contents: [LLMMessage], temperature: Double, retryPolicy: LLMRetryPolicy?) async throws -> String {
            #expect(label == "chat")
            #expect(contents == [LLMMessage(parts: [.text("hi")], role: .user)])
            #expect(temperature == 0.3)
            policies.append(retryPolicy)
            return "hello"
        }
    }

    @Test
    func `Default reply wraps visible text and forwards the retry override for one turn only`() async throws {
        let textClient = TextClient()
        let client: any LLMClient = textClient
        let messages = [LLMMessage(parts: [.text("hi")], role: .user)]
        let policy = LLMRetryPolicy(maxAttempts: 2)
        let reply = try await client.generateReply(label: "chat", contents: messages, retryPolicy: policy)
        let next = try await client.generateReply(label: "chat", contents: messages)
        #expect(reply == LLMMessage(parts: [.text("hello")], role: .assistant))
        #expect(next == reply)
        #expect(textClient.policies == [policy, nil])
    }
}
