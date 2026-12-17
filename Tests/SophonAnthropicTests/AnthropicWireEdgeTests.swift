//
//  AnthropicWireEdgeTests.swift
//  SophonAnthropicTests
//
//  Wire edge cases: plain-text documents as text sources (and dropped when
//  they cannot be read), empty messages skipped, base-URL normalization and
//  validation, and the catalog's key hint.
//

import Foundation
import SophonAnthropic
import SophonCore
import SophonTestSupport
import Testing

@MainActor
struct AnthropicWireEdgeTests {
    private func makeClient(apiBaseURL: String = "https://api.anthropic.com/v1/") -> AnthropicAPIClient {
        AnthropicAPIClient(configuration: AnthropicClientConfiguration(
            keychainAccount: "com.sophon.tests.anthropic.edge", defaults: LLMTestSupport.makeDefaults(), apiBaseURL: apiBaseURL
        ), session: LLMMockURLProtocol.makeSession())
    }

    @Test
    func `A plain-text document is sent decoded as a text source`() throws {
        let encoded = Data("Hello, document".utf8).base64EncodedString()
        let request = try makeClient().buildRequest(parts: [.inlineData(mimeType: "text/plain", data: encoded)], promptText: "Summarize", apiKey: "k")
        let messages = try #require(LLMTestSupport.jsonObject(request.httpBody)?["messages"] as? [[String: Any]])
        let content = try #require(messages.first?["content"] as? [[String: Any]])
        let document = try #require(content.first)
        #expect(document["type"] as? String == "document")
        let source = try #require(document["source"] as? [String: Any])
        #expect(source["type"] as? String == "text")
        #expect(source["media_type"] as? String == "text/plain")
        #expect(source["data"] as? String == "Hello, document")
    }

    @Test(arguments: ["not base64 at all!", "//79/w=="])
    func `A plain-text document that cannot be read as text is dropped, with a warning`(data: String) throws {
        // The second is valid base64 of bytes that are not UTF-8.
        let recorder = LLMLogRecorder()
        let request = try recorder.record { try makeClient().buildRequest(parts: [.inlineData(mimeType: "text/plain", data: data)], promptText: "Summarize", apiKey: "k") }

        let messages = try #require(LLMTestSupport.jsonObject(request.httpBody)?["messages"] as? [[String: Any]])
        let content = try #require(messages.first?["content"] as? [[String: Any]])
        #expect(content.map { $0["type"] as? String } == ["text"], "an empty document would tell the model there was one")
        #expect(recorder.messages(at: .warning) == ["Claude: dropped 1 plain-text document(s) that are not base64 of UTF-8 text"])
    }

    /// An assistant turn's documents are dropped as media, readable or not.
    @Test
    func `A plain-text document in an assistant turn is dropped as media, not counted as unreadable`() throws {
        let recorder = LLMLogRecorder()
        let contents = [
            LLMMessage(parts: [.text("hi")], role: .user),
            LLMMessage(parts: [.inlineData(mimeType: "text/plain", data: "//79/w=="), .text("hello")], role: .assistant),
            LLMMessage(parts: [.text("and?")], role: .user),
        ]
        _ = try recorder.record { try makeClient().buildMultiTurnRequest(contents: contents, apiKey: "k") }
        #expect(recorder.messages(at: .warning) == ["Claude: media parts in system and assistant messages are dropped; images and documents go in user turns only"])
    }

    @Test(arguments: [
        "", "api.anthropic.com/v1", "ftp://api.anthropic.com/v1", "https://proxy.example.com/v1?team=SECRET",
        "https://proxy.example.com/v1#SECRET", "https://user:SECRET@proxy.example.com/v1",
    ])
    func `A base URL that is no endpoint fails the request as invalidEndpoint`(baseURL: String) {
        do {
            _ = try makeClient(apiBaseURL: baseURL).buildRequest(promptText: "P", apiKey: "k")
            Issue.record("Expected invalidEndpoint for '\(baseURL)'")
        } catch let AnthropicError.invalidEndpoint(description) {
            #expect(!description.contains("SECRET"))
        } catch {
            Issue.record("Expected invalidEndpoint, got \(error)")
        }
    }

    /// Spliced as a string, `/v1?team=a` would ask for `/v1` with the query `team=a/models`.
    @Test(arguments: ["https://proxy.example.com/v1?team=SECRET", "https://proxy.example.com/v1#SECRET", "https://user:SECRET@proxy.example.com/v1"])
    func `Model listing refuses credentials, queries and fragments before sending`(baseURL: String) async {
        do {
            _ = try await makeClient(apiBaseURL: baseURL).listModels(apiKey: "k")
            Issue.record("Expected invalidEndpoint for '\(baseURL)'")
        } catch let AnthropicError.invalidEndpoint(description) {
            #expect(!description.contains("SECRET"))
        } catch {
            Issue.record("Expected invalidEndpoint, got \(error)")
        }
    }

    /// A mistyped base URL also 404s; the OpenAI-compatible client answers it the same way.
    @Test(arguments: ["", "<html>Not Found</html>", #"{"type":"error","error":{"type":"not_found_error","message":"Not found"}}"#])
    func `A 404 that does not name the model is a server error of the invalid-request kind, never a reset`(body: String) {
        let defaults = LLMTestSupport.makeDefaults()
        defaults.set("claudeOpus5", forKey: "ai.anthropicModel")
        let client = AnthropicAPIClient(configuration: AnthropicClientConfiguration(keychainAccount: "com.sophon.tests.anthropic.edge", defaults: defaults))
        do {
            _ = try client.extractPlainTextResponse(data: Data(body.utf8), httpResponse: LLMTestSupport.makeHTTPResponse(status: 404))
            Issue.record("Expected serverError(404)")
        } catch let error as AnthropicError {
            if case .serverError(404, _) = error {} else {
                Issue.record("Expected serverError(404), got \(error)")
            }
            #expect(error.kind == .invalidRequest)
            #expect(!error.isRetryable)
        } catch {
            Issue.record("Expected AnthropicError, got \(error)")
        }
        #expect(defaults.string(forKey: "ai.anthropicModel") == "claudeOpus5")
    }

    @Test
    func `Messages without parts are skipped`() throws {
        let contents: [LLMMessage] = [
            LLMMessage(parts: [], role: .user),
            LLMMessage(parts: [.text("hello")], role: .user),
        ]
        let request = try makeClient().buildMultiTurnRequest(contents: contents, apiKey: "k")
        let messages = try #require(LLMTestSupport.jsonObject(request.httpBody)?["messages"] as? [[String: Any]])
        #expect(messages.count == 1)
    }

    @Test
    func `A base URL without a trailing slash still builds the messages URL`() throws {
        let request = try makeClient(apiBaseURL: "https://proxy.example.com/anthropic/v1").buildRequest(promptText: "P", apiKey: "k")
        #expect(request.url?.absoluteString == "https://proxy.example.com/anthropic/v1/messages")

        var configuration = AnthropicClientConfiguration(keychainAccount: "com.sophon.tests.anthropic.edge", defaults: LLMTestSupport.makeDefaults())
        configuration.apiBaseURL = "https://proxy.example.com/v1//"
        #expect(configuration.apiBaseURL == "https://proxy.example.com/v1/")
    }

    @Test
    func `The catalog points at the Claude Console for a key`() {
        #expect(AnthropicModel.keyHintURL?.absoluteString == "https://platform.claude.com/settings/keys")
    }
}
