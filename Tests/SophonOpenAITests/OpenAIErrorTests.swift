//
//  OpenAIErrorTests.swift
//  SophonOpenAITests
//
//  Retry classification and string resolution (including the provider-name
//  interpolation and the shared copy from SophonCore) for `OpenAIError`.
//

import Foundation
import SophonCore
import SophonOpenAI
import Testing

struct OpenAIErrorTests {
    @Test
    func `isRetryable distinguishes transient from permanent errors`() {
        #expect(OpenAIError.rateLimited().isRetryable)
        #expect(OpenAIError.serverError(503).isRetryable)
        #expect(OpenAIError.requestFailed(URLError(.timedOut)).isRetryable)
        #expect(OpenAIError.requestTooLarge.isRetryable)

        #expect(!OpenAIError.insufficientQuota.isRetryable)
        #expect(!OpenAIError.invalidRequest("bad").isRetryable)
        #expect(!OpenAIError.invalidAPIKey(provider: "OpenAI").isRetryable)
        #expect(!OpenAIError.apiKeyInaccessible(-25308).isRetryable)
        #expect(!OpenAIError.contentBlocked("refusal").isRetryable)
        #expect(!OpenAIError.serverError(400).isRetryable)
    }

    @Test
    func `Model-retired and image-compression flags`() {
        #expect(OpenAIError.modelRetired("x").isModelRetired)
        #expect(!OpenAIError.pinnedModelRetired("x").isModelRetired, "its builder would name the same model again")
        #expect(!OpenAIError.pinnedModelRetired("x").isRetryable)
        #expect(!OpenAIError.rateLimited().isModelRetired)
        #expect(OpenAIError.requestFailed(URLError(.timedOut)).shouldCompressImagesOnRetry)
        #expect(OpenAIError.requestTooLarge.shouldCompressImagesOnRetry)
        #expect(OpenAIError.requestTooLarge.retriesOnlyWithSmallerImages)
        #expect(!OpenAIError.requestFailed(URLError(.timedOut)).retriesOnlyWithSmallerImages)
        #expect(!OpenAIError.rateLimited().shouldCompressImagesOnRetry)
    }

    @Test
    func `errorDescription resolves from the package strings`() throws {
        let cases: [OpenAIError] = [
            .apiKeyMissing(provider: "Groq"), .apiKeyInaccessible(-25308), .invalidAPIKey(provider: "Groq"), .invalidEndpoint("x"), .invalidRequest("y"),
            .emptyInput, .imageEncodingFailed, .requestFailed(URLError(.timedOut)), .invalidResponse(.emptyText), .rateLimited(),
            .insufficientQuota, .requestTooLarge, .serverError(500), .modelRetired("m"), .pinnedModelRetired("m"), .contentBlocked("refusal"), .responseTruncated,
        ]
        for error in cases {
            let description = try #require(error.errorDescription)
            #expect(!description.isEmpty)
            #expect(!description.hasPrefix("openai.error."))
            #expect(!description.hasPrefix("llm.error."))
            #expect(!description.contains("%@") && !description.contains("%d"), "\(error) left a placeholder unfilled")
        }
        #expect(try #require(OpenAIError.apiKeyMissing(provider: "Groq").errorDescription).contains("Groq"))
        #expect(try #require(OpenAIError.modelRetired("gpt-9").errorDescription).contains("gpt-9"))
        let pinned = try #require(OpenAIError.pinnedModelRetired("gpt-9").errorDescription)
        #expect(pinned.contains("gpt-9"))
        #expect(pinned != OpenAIError.modelRetired("gpt-9").errorDescription, "a selection that was kept is not reported as switched")
        #expect(try #require(OpenAIError.serverError(503).errorDescription).contains("503"))
        #expect(try #require(OpenAIError.invalidRequest("bad field").errorDescription).contains("bad field"))
        #expect(try #require(OpenAIError.invalidEndpoint("ftp://host").errorDescription).contains("ftp://host"))
    }

    @Test
    func `A rate limit's description names the wait the server asked for`() throws {
        let named = try #require(OpenAIError.rateLimited(LLMErrorDetail(retryAfter: 37)).errorDescription)
        #expect(named.contains("37"))
        #expect(OpenAIError.rateLimited().errorDescription == LLMErrorCopy.rateLimited())
        #expect(OpenAIError.rateLimited(LLMErrorDetail(retryAfter: 0.4)).errorDescription == LLMErrorCopy.rateLimited())
    }

    @Test
    func `Every case has a provider-neutral kind`() {
        #expect(OpenAIError.apiKeyMissing(provider: "Groq").kind == .apiKeyMissing)
        #expect(OpenAIError.apiKeyInaccessible(-25308).kind == .apiKeyInaccessible)
        #expect(OpenAIError.invalidAPIKey(provider: "Groq").kind == .invalidAPIKey)
        #expect(OpenAIError.invalidEndpoint("x").kind == .invalidInput)
        #expect(OpenAIError.emptyInput.kind == .invalidInput)
        #expect(OpenAIError.imageEncodingFailed.kind == .invalidInput)
        #expect(OpenAIError.invalidRequest("x").kind == .invalidRequest)
        #expect(OpenAIError.requestFailed(URLError(.timedOut)).kind == .transport)
        #expect(OpenAIError.invalidResponse(.emptyText).kind == .invalidResponse)
        #expect(OpenAIError.rateLimited().kind == .rateLimited)
        #expect(OpenAIError.insufficientQuota.kind == .insufficientQuota)
        #expect(OpenAIError.requestTooLarge.kind == .requestTooLarge)
        #expect(OpenAIError.serverError(502).kind == .serverUnavailable)
        #expect(OpenAIError.serverError(404).kind == .invalidRequest)
        #expect(OpenAIError.modelRetired("x").kind == .modelRetired)
        #expect(OpenAIError.pinnedModelRetired("x").kind == .pinnedModelRetired)
        #expect(OpenAIError.contentBlocked("refusal").kind == .contentBlocked)
        #expect(OpenAIError.responseTruncated.kind == .responseTruncated)
    }

    @Test
    func `Gateway statuses are retried, permanent server statuses are not`() {
        #expect(OpenAIError.serverError(520).isRetryable)
        #expect(OpenAIError.serverError(529).isRetryable)
        #expect(!OpenAIError.serverError(501).isRetryable)
        #expect(!OpenAIError.serverError(404).isRetryable)
        #expect(!OpenAIError.serverError(422).isRetryable)
    }

    @Test
    func `The reason and the provider detail are readable through LLMClientError`() {
        let detail = LLMErrorDetail(providerMessage: "Quota exceeded.", retryAfter: 37, requestID: "req-1")
        let errors: [any LLMClientError] = [OpenAIError.rateLimited(detail), OpenAIError.serverError(503, detail)]
        #expect(errors.map(\.detail) == [detail, detail])
        #expect(errors.allSatisfy { $0.invalidResponseReason == nil })

        for reason in LLMInvalidResponseReason.allCases {
            let error: any LLMClientError = OpenAIError.invalidResponse(reason)
            #expect(error.invalidResponseReason == reason)
            #expect(error.kind == .invalidResponse)
            #expect(error.detail == nil)
        }
        #expect(OpenAIError.serverError(500).detail == LLMErrorDetail(), "a status alone carries an empty detail")
        #expect(OpenAIError.rateLimited().detail == LLMErrorDetail())
    }
}
