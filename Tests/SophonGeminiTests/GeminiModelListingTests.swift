//
//  GeminiModelListingTests.swift
//  SophonGeminiTests
//
//  The model listing through the mock transport: paging, the generation
//  filter, the header-only key, the page cap, and status mapping that never
//  touches the stored selection.
//

import Foundation
import SophonGemini
import SophonTestSupport
import Testing

@MainActor @Suite(.serialized)
struct GeminiModelListingTests {
    private static let host = "gemini-listing.test.invalid"

    private func makeClient(defaults: UserDefaults? = nil) -> GeminiAPIClient {
        let configuration = GeminiTestSupport.makeConfiguration(
            defaults: defaults,
            apiBaseURL: "https://\(Self.host)/v1beta/models"
        )
        return GeminiAPIClient(configuration: configuration, session: LLMMockURLProtocol.makeSession())
    }

    @Test
    func `Model listing follows nextPageToken and keeps generation models`() async throws {
        let firstPage = """
        {"models":[
          {"name":"models/gemini-3.8-flash","displayName":"Gemini 3.8 Flash","inputTokenLimit":1048576,"outputTokenLimit":65536,"supportedGenerationMethods":["generateContent","countTokens"]},
          {"name":"models/gemini-embedding-002","displayName":"Embedding","supportedGenerationMethods":["embedContent"]}
        ],"nextPageToken":"p 2&x"}
        """
        let secondPage = #"{"models":[{"name":"models/gemini-3.5-flash-lite","supportedGenerationMethods":["generateContent"]}]}"#
        LLMMockURLProtocol.setStubs([.init(statusCode: 200, json: firstPage), .init(statusCode: 200, json: secondPage)], for: Self.host, repeatingLast: false)
        let recorder = LLMLogRecorder()

        let models = try await recorder.record { try await makeClient().listModels(apiKey: "test-key") }

        #expect(models.map(\.id) == ["gemini-3.8-flash", "gemini-3.5-flash-lite"], "the models/ prefix is stripped, the embedding model left out")
        #expect(models.first?.displayName == "Gemini 3.8 Flash")
        #expect(models.first?.inputTokenLimit == 1_048_576)
        #expect(models.first?.outputTokenLimit == 65536)

        let requests = LLMMockURLProtocol.requests(for: Self.host)
        try #require(requests.count == 2)
        #expect(requests[0].url?.absoluteString == "https://\(Self.host)/v1beta/models?pageSize=200")
        #expect(requests[0].httpMethod == "GET")
        let items = try URLComponents(url: #require(requests[1].url), resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(items.first { $0.name == "pageToken" }?.value == "p 2&x", "a server-supplied token is query-encoded")
        for request in requests {
            #expect(request.value(forHTTPHeaderField: "x-goog-api-key") == "test-key")
            #expect(request.url?.absoluteString.contains("test-key") == false, "the key rides in a header, never the URL")
        }
        #expect(recorder.messages(at: .info) == ["Gemini: listed 2 generation models"])
    }

    @Test
    func `A gateway echoing a listing credential cannot expose it in debug detail`() async {
        let recorder = LLMLogRecorder()
        let body = #"{"error":{"code":500,"message":"Invalid value orchard-897-natural","status":"INTERNAL"}}"#
        LLMMockURLProtocol.setStubs([.init(statusCode: 500, json: body)], for: Self.host)

        await #expect(throws: GeminiError.self) {
            _ = try await recorder.record { try await makeClient().listModels(apiKey: "orchard-897-natural") }
        }
        #expect(recorder.contains("HTTP 500"))
        #expect(!recorder.containsAnywhere("orchard-897-natural"))
    }

    @Test
    func `Listing stops after ten pages`() async throws {
        // The one stub repeats, so every page names a next one.
        let page = #"{"models":[{"name":"models/gemini-x","supportedGenerationMethods":["generateContent"]}],"nextPageToken":"more"}"#
        LLMMockURLProtocol.setStubs([.init(statusCode: 200, json: page)], for: Self.host)

        let models = try await makeClient().listModels(apiKey: "test-key")

        #expect(models.count == 10)
        #expect(LLMMockURLProtocol.requestCount(for: Self.host) == 10)
    }

    @Test
    func `A rejected key on the listing is an invalid key, and is logged without the message`() async {
        let body = """
        {"error":{"code":400,"message":"API key not valid. Please pass a valid API key.","status":"INVALID_ARGUMENT",
        "details":[{"@type":"type.googleapis.com/google.rpc.ErrorInfo","reason":"API_KEY_INVALID","domain":"googleapis.com"}]}}
        """
        LLMMockURLProtocol.setStubs([.init(statusCode: 400, json: body)], for: Self.host)
        let recorder = LLMLogRecorder()

        await #expect(throws: GeminiError.self) {
            _ = try await recorder.record { try await makeClient().listModels(apiKey: "test-key") }
        }
        do {
            _ = try await recorder.record { try await makeClient().listModels(apiKey: "test-key") }
        } catch GeminiError.invalidAPIKey {
            // expected
        } catch {
            Issue.record("Expected invalidAPIKey, got \(error)")
        }
        #expect(recorder.messages(at: .error).first == "Gemini API key rejected (HTTP 400, API_KEY_INVALID)")
        #expect(!recorder.containsAnywhere("API key not valid"))
    }

    @Test
    func `A 404 on the listing never resets the stored selection`() async {
        let defaults = LLMTestSupport.makeDefaults()
        defaults.set("gemini37Flash", forKey: "ai.geminiModel")
        LLMMockURLProtocol.setStubs([.init(statusCode: 404, json: #"{"error":{"code":404,"message":"Not found","status":"NOT_FOUND"}}"#)], for: Self.host)
        let recorder = LLMLogRecorder()

        do {
            _ = try await recorder.record { try await makeClient(defaults: defaults).listModels(apiKey: "test-key") }
            Issue.record("Expected a 404")
        } catch let GeminiError.serverError(code, detail) {
            #expect(code == 404)
            #expect(detail.providerMessage == "Not found")
        } catch {
            Issue.record("Expected serverError(404), got \(error)")
        }
        #expect(defaults.string(forKey: "ai.geminiModel") == "gemini37Flash")
        #expect(recorder.messages(at: .error) == ["Gemini API server error (HTTP 404, NOT_FOUND)"], "the listing logs where it classifies, like generation")
        #expect(!recorder.contains("Not found"))
        #expect(recorder.entries(at: .error).allSatisfy { $0.privateDetail == nil })
        #expect(recorder.entries(at: .debug).compactMap(\.privateDetail) == ["https://\(Self.host)", "Not found"])
    }

    @Test
    func `A base URL that is no endpoint fails before any request`() async {
        LLMMockURLProtocol.reset(host: Self.host)
        for baseURL in [
            "", "not a url", "/v1beta/models", "ftp://\(Self.host)/models", "https://user:SECRET@\(Self.host)/models",
            "https://\(Self.host)/models?key=SECRET", "https://\(Self.host)/models#SECRET",
        ] {
            let client = GeminiAPIClient(configuration: GeminiTestSupport.makeConfiguration(apiBaseURL: baseURL), session: LLMMockURLProtocol.makeSession())
            do {
                _ = try await client.listModels(apiKey: "test-key")
                Issue.record("Expected invalidEndpoint for '\(baseURL)'")
            } catch let GeminiError.invalidEndpoint(description) {
                #expect(!description.contains("SECRET"))
            } catch {
                Issue.record("Expected invalidEndpoint for '\(baseURL)', got \(error)")
            }
        }
        #expect(LLMMockURLProtocol.requestCount(for: Self.host) == 0)
    }
}
