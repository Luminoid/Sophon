//
//  AnthropicErrorTests.swift
//  SophonAnthropicTests
//
//  Retry classification, provider-neutral kinds, and descriptions that carry
//  their payload, for `AnthropicError`.
//

import Foundation
import SophonAnthropic
import SophonCore
import Testing

struct AnthropicErrorTests {
    @Test
    func `isRetryable distinguishes transient from permanent errors`() {
        #expect(AnthropicError.rateLimited().isRetryable)
        #expect(AnthropicError.overloaded.isRetryable)
        #expect(AnthropicError.serverError(503).isRetryable)
        #expect(AnthropicError.serverError(520).isRetryable)
        #expect(AnthropicError.requestFailed(URLError(.timedOut)).isRetryable)
        #expect(AnthropicError.requestFailed(URLError(.networkConnectionLost)).isRetryable)
        #expect(AnthropicError.requestTooLarge.isRetryable)

        #expect(!AnthropicError.insufficientQuota.isRetryable)
        #expect(!AnthropicError.invalidRequest("bad").isRetryable)
        #expect(!AnthropicError.invalidAPIKey.isRetryable)
        #expect(!AnthropicError.apiKeyMissing.isRetryable)
        #expect(!AnthropicError.apiKeyInaccessible(-25308).isRetryable)
        #expect(!AnthropicError.invalidResponse(.emptyText).isRetryable)
        #expect(!AnthropicError.contentBlocked("refusal").isRetryable)
        #expect(!AnthropicError.responseTruncated.isRetryable)
        #expect(!AnthropicError.serverError(404).isRetryable)
        #expect(!AnthropicError.serverError(501).isRetryable)
        #expect(!AnthropicError.requestFailed(URLError(.secureConnectionFailed)).isRetryable)
    }

    @Test
    func `Model-retired and image-compression flags`() {
        #expect(AnthropicError.modelRetired("x").isModelRetired)
        #expect(!AnthropicError.pinnedModelRetired("x").isModelRetired, "its builder would name the same model again")
        #expect(!AnthropicError.pinnedModelRetired("x").isRetryable)
        #expect(!AnthropicError.overloaded.isModelRetired)
        #expect(AnthropicError.requestFailed(URLError(.timedOut)).shouldCompressImagesOnRetry)
        #expect(AnthropicError.requestTooLarge.shouldCompressImagesOnRetry)
        #expect(AnthropicError.requestTooLarge.retriesOnlyWithSmallerImages)
        #expect(!AnthropicError.requestFailed(URLError(.timedOut)).retriesOnlyWithSmallerImages)
        #expect(!AnthropicError.rateLimited().shouldCompressImagesOnRetry)
        #expect(!AnthropicError.overloaded.shouldCompressImagesOnRetry)
    }

    @Test
    func `Every case has a provider-neutral kind`() {
        #expect(AnthropicError.apiKeyMissing.kind == .apiKeyMissing)
        #expect(AnthropicError.apiKeyInaccessible(-25308).kind == .apiKeyInaccessible)
        #expect(AnthropicError.invalidAPIKey.kind == .invalidAPIKey)
        #expect(AnthropicError.invalidEndpoint("x").kind == .invalidInput)
        #expect(AnthropicError.emptyInput.kind == .invalidInput)
        #expect(AnthropicError.imageEncodingFailed.kind == .invalidInput)
        #expect(AnthropicError.invalidRequest("x").kind == .invalidRequest)
        #expect(AnthropicError.requestFailed(URLError(.timedOut)).kind == .transport)
        #expect(AnthropicError.invalidResponse(.emptyText).kind == .invalidResponse)
        #expect(AnthropicError.rateLimited().kind == .rateLimited)
        #expect(AnthropicError.insufficientQuota.kind == .insufficientQuota)
        #expect(AnthropicError.overloaded.kind == .serverUnavailable)
        #expect(AnthropicError.requestTooLarge.kind == .requestTooLarge)
        #expect(AnthropicError.serverError(500).kind == .serverUnavailable)
        #expect(AnthropicError.serverError(404).kind == .invalidRequest)
        #expect(AnthropicError.modelRetired("x").kind == .modelRetired)
        #expect(AnthropicError.pinnedModelRetired("x").kind == .pinnedModelRetired)
        #expect(AnthropicError.contentBlocked("refusal").kind == .contentBlocked)
        #expect(AnthropicError.responseTruncated.kind == .responseTruncated)
    }

    @Test
    func `Parameterized descriptions carry their payload`() throws {
        #expect(try #require(AnthropicError.serverError(503).errorDescription).contains("503"))
        #expect(try #require(AnthropicError.modelRetired("claude-9").errorDescription).contains("claude-9"))
        let pinned = try #require(AnthropicError.pinnedModelRetired("claude-9").errorDescription)
        #expect(pinned.contains("claude-9"))
        #expect(pinned != AnthropicError.modelRetired("claude-9").errorDescription, "a selection that was kept is not reported as switched")
        #expect(try #require(AnthropicError.invalidRequest("max_tokens too large").errorDescription).contains("max_tokens too large"))
        #expect(try #require(AnthropicError.invalidEndpoint("ftp://host").errorDescription).contains("ftp://host"))
        #expect(try #require(AnthropicError.requestFailed(URLError(.timedOut)).errorDescription).contains(URLError(.timedOut).localizedDescription))
    }

    @Test
    func `A rate limit's description names the wait the server asked for`() throws {
        let named = try #require(AnthropicError.rateLimited(LLMErrorDetail(retryAfter: 37)).errorDescription)
        #expect(named.contains("37"))
        #expect(AnthropicError.rateLimited().errorDescription == LLMErrorCopy.rateLimited())
        #expect(AnthropicError.rateLimited(LLMErrorDetail(retryAfter: 0.4)).errorDescription == LLMErrorCopy.rateLimited())
    }

    @Test
    func `The reason and the provider detail are readable through LLMClientError`() {
        let detail = LLMErrorDetail(providerMessage: "Quota exceeded.", retryAfter: 37, requestID: "req-1")
        let errors: [any LLMClientError] = [AnthropicError.rateLimited(detail), AnthropicError.serverError(503, detail)]
        #expect(errors.map(\.detail) == [detail, detail])
        #expect(errors.allSatisfy { $0.invalidResponseReason == nil })

        for reason in LLMInvalidResponseReason.allCases {
            let error: any LLMClientError = AnthropicError.invalidResponse(reason)
            #expect(error.invalidResponseReason == reason)
            #expect(error.kind == .invalidResponse)
            #expect(error.detail == nil)
        }
        #expect(AnthropicError.serverError(500).detail == LLMErrorDetail(), "a status alone carries an empty detail")
        #expect(AnthropicError.rateLimited().detail == LLMErrorDetail())
    }
}
