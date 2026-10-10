//
//  GeminiSourceCompatibilityTests.swift
//  SophonGeminiTests
//
//  Compile-time guard for the consumer apps: every Gemini-era spelling they
//  use (typealiased types, inline implicit members, string roles, the README
//  snippets) must keep compiling unchanged now that the types live in
//  SophonCore.
//

import Foundation
import SophonGemini
import SophonTestSupport
import Testing

@MainActor
struct GeminiSourceCompatibilityTests {
    private struct Extraction: Decodable {
        let title: String
    }

    @Test
    func `Gemini-era type names and inline members still compile`() throws {
        let schema: GeminiSchema = .object(
            properties: ["title": .string(), "days": .array(items: .integer())],
            required: ["title"],
            propertyOrdering: ["title", "days"]
        )
        let parts: [GeminiPart] = [.inlineData(mimeType: "image/jpeg", data: "QUJD"), .text("prompt")]
        let contents: [GeminiContent] = [
            GeminiContent(parts: parts, role: "user"),
            GeminiContent(parts: [.text("reply")], role: "model"),
            GeminiContent(parts: [.text("no role")]),
        ]
        let policy: GeminiRetryPolicy = .default
        let variant = GeminiRequestVariant(useCompressedImages: false, modelID: GeminiModel.gemini38Flash.modelID)

        #expect(contents[0].role == .user)
        #expect(contents[1].role == .assistant)
        #expect(contents[2].role == nil)
        #expect(policy.maxAttempts == 3)
        #expect(variant.modelID == "gemini-3.8-flash")

        let client = GeminiAPIClient(configuration: GeminiTestSupport.makeConfiguration())
        let single = try client.buildRequest(parts: parts, promptText: "P", apiKey: "k", modelID: variant.modelID, responseSchema: schema)
        let multi = try client.buildMultiTurnRequest(contents: contents, apiKey: "k", modelID: variant.modelID)
        #expect(single.httpBody != nil)
        #expect(multi.httpBody != nil)
    }

    @Test
    func `Model pattern matching and store access keep their shape`() {
        let model: GeminiModel = .custom("x")
        var isCustom = false
        if case .custom = model { isCustom = true }
        #expect(isCustom)
        #expect(GeminiModel.from(storageKey: "gemini38Flash") == .gemini38Flash)
        #expect(GeminiModel.allStandardCases.contains(.gemini31Pro))

        let client = GeminiAPIClient(configuration: GeminiTestSupport.makeConfiguration())
        let store: GeminiModelStore = client.modelStore
        store.select(.gemini37Flash)
        #expect(store.current == .gemini37Flash)
        #expect(client.currentModelID == "gemini-3.7-flash")
        #expect(client.providerDisplayName == "Gemini")
    }

    @Test
    func `Configuration helpers resolve through the shared protocol`() {
        let configuration = GeminiTestSupport.makeConfiguration()
        #expect(configuration.isEnabled == false)
        configuration.setEnabled(true)
        #expect(configuration.isEnabled)
        // Key paths, not calls: the getters read the Keychain, which a test must not.
        let availability: [KeyPath<GeminiClientConfiguration, Bool>] = [\.isGeminiAvailable, \.isAvailable, \.hasAPIKey]
        #expect(availability.count == 3)
        #expect(GeminiError.apiKeyMissing.isRetryable == false)
        #expect(GeminiError.emptyInput.errorDescription != nil)
    }

    @Test
    func `Role names are accepted as they were, as String and as String?`() {
        #expect(GeminiContent(parts: [], role: "user").role == .user)
        #expect(GeminiContent(parts: [], role: "model").role == .assistant)
        #expect(GeminiContent(parts: [], role: "Assistant").role == .assistant)
        #expect(GeminiContent(parts: [], role: "system").role == .system)
        #expect(GeminiContent(parts: [], role: "tool").role == nil, "an unknown name leaves the role nil")

        let stored: String? = "model"
        let missing: String? = nil
        #expect(GeminiContent(parts: [], role: stored).role == .assistant)
        #expect(GeminiContent(parts: [], role: missing).role == nil)
        // A literal nil resolves to the LLMRole? initializer, with no ambiguity.
        #expect(GeminiContent(parts: [], role: nil).role == nil)

        #expect(LLMRole(geminiRole: "model") == .assistant)
        #expect(LLMRole(geminiRole: "function") == nil)
    }

    @Test
    func `A request writes Gemini's role names whatever the message was built with`() throws {
        let client = GeminiAPIClient(configuration: GeminiTestSupport.makeConfiguration())
        let request = try client.buildMultiTurnRequest(
            contents: [GeminiContent(parts: [.text("hi")], role: "user"), GeminiContent(parts: [.text("hello")], role: .assistant)],
            apiKey: "k"
        )
        let body = try #require(LLMTestSupport.jsonObject(request.httpBody))
        let turns = try #require(body["contents"] as? [[String: Any]])
        #expect(turns.compactMap { $0["role"] as? String } == ["user", "model"])
    }

    @Test
    @available(*, deprecated, message: "Exercises the pre-0.3 spelling on purpose")
    func `The pre-0.3 retry policy spelling still compiles`() {
        let policy = GeminiRetryPolicy(maxAttempts: 2, baseDelay: 1, maxDelay: 2, honorsRetryAfter: false, usesJitter: false, retriesWithFallbackModelOn404: false, downscalesImagesOnRetry: false)
        #expect(!policy.retriesWithFallbackModelOn404)
        #expect(policy == GeminiRetryPolicy(
            maxAttempts: 2,
            baseDelay: 1,
            maxDelay: 2,
            honorsRetryAfter: false,
            usesJitter: false,
            retriesWithFallbackModelWhenRetired: false,
            downscalesImagesOnRetry: false
        ))
    }
}
