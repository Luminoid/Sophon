//
//  GeminiErrorTests.swift
//  SophonGeminiTests
//
//  Unit tests for GeminiError retry classification and string resolution
//  (Gemini-flavored keys from this target, shared copy from SophonCore).
//

import Foundation
import SophonCore
import SophonGemini
import Testing

struct GeminiErrorTests {
    // MARK: - Retry Classification

    @Test
    func `isRetryable distinguishes transient from permanent errors`() {
        #expect(GeminiError.rateLimited().isRetryable)
        #expect(GeminiError.serverError(503).isRetryable)
        #expect(GeminiError.serverError(500).isRetryable)
        #expect(GeminiError.requestFailed(URLError(.timedOut)).isRetryable)
        #expect(GeminiError.requestTooLarge.isRetryable)

        #expect(!GeminiError.serverError(400).isRetryable)
        #expect(!GeminiError.invalidRequest("bad").isRetryable)
        #expect(!GeminiError.invalidAPIKey.isRetryable)
        #expect(!GeminiError.apiKeyInaccessible(-25308).isRetryable)
        #expect(!GeminiError.invalidResponse(.emptyText).isRetryable)
        #expect(!GeminiError.contentBlocked("SAFETY").isRetryable)
        #expect(!GeminiError.responseTruncated.isRetryable)
        #expect(!GeminiError.requestFailed(URLError(.cancelled)).isRetryable)
        #expect(!GeminiError.dailyQuotaExceeded().isRetryable, "the day's cap lifts at midnight Pacific time, not after a backoff")
    }

    @Test
    func `isModelRetired matches only modelRetired`() {
        #expect(GeminiError.modelRetired("gemini-x").isModelRetired)
        #expect(!GeminiError.pinnedModelRetired("gemini-x").isModelRetired, "its builder would name the same model again")
        #expect(!GeminiError.pinnedModelRetired("gemini-x").isRetryable)
        #expect(!GeminiError.invalidResponse(.emptyText).isModelRetired)
    }

    @Test
    func `Image compression applies to transport failures and oversized requests`() {
        #expect(GeminiError.requestFailed(URLError(.timedOut)).shouldCompressImagesOnRetry)
        #expect(GeminiError.requestTooLarge.shouldCompressImagesOnRetry)
        #expect(GeminiError.requestTooLarge.retriesOnlyWithSmallerImages)
        #expect(!GeminiError.requestFailed(URLError(.timedOut)).retriesOnlyWithSmallerImages)
        #expect(!GeminiError.rateLimited().shouldCompressImagesOnRetry)
        #expect(!GeminiError.serverError(503).shouldCompressImagesOnRetry)

        let daily = GeminiError.dailyQuotaExceeded()
        #expect(!daily.shouldCompressImagesOnRetry && !daily.retriesOnlyWithSmallerImages && !daily.isModelRetired)
    }

    // MARK: - Localization

    @Test
    func `errorDescription resolves from the package strings`() throws {
        // A raw-key description means a missing bundle: .module or strings entry.
        let cases: [GeminiError] = [
            .apiKeyMissing, .apiKeyInaccessible(-25308), .invalidAPIKey, .invalidEndpoint("ftp://x"), .invalidModelID("bad model"), .invalidRequest("bad"),
            .emptyInput, .imageEncodingFailed, .requestFailed(URLError(.timedOut)), .invalidResponse(.emptyText),
            .rateLimited(), .rateLimited(LLMErrorDetail(retryAfter: 37)), .dailyQuotaExceeded(), .requestTooLarge, .serverError(500), .modelRetired("gemini-x"), .pinnedModelRetired("gemini-x"),
            .contentBlocked("SAFETY"), .responseTruncated,
        ]
        for error in cases {
            let description = try #require(error.errorDescription)
            #expect(!description.isEmpty)
            #expect(!description.hasPrefix("gemini.error."))
            #expect(!description.hasPrefix("llm.error."))
            #expect(!description.contains("%@") && !description.contains("%d"), "\(error) left a placeholder unfilled")
        }
    }

    @Test
    func `parameterized descriptions carry their payload`() throws {
        let server = try #require(GeminiError.serverError(503).errorDescription)
        #expect(server.contains("503"))

        let retired = try #require(GeminiError.modelRetired("gemini-9-ultra").errorDescription)
        #expect(retired.contains("gemini-9-ultra"))

        let pinned = try #require(GeminiError.pinnedModelRetired("gemini-9-ultra").errorDescription)
        #expect(pinned.contains("gemini-9-ultra"))
        #expect(pinned != retired, "a selection that was kept is not reported as switched")

        let invalidID = try #require(GeminiError.invalidModelID("bad model").errorDescription)
        #expect(invalidID.contains("bad model"))

        let invalidRequest = try #require(GeminiError.invalidRequest("Invalid JSON payload").errorDescription)
        #expect(invalidRequest.contains("Invalid JSON payload"))

        let invalidEndpoint = try #require(GeminiError.invalidEndpoint("ftp://host").errorDescription)
        #expect(invalidEndpoint.contains("ftp://host"))

        let transport = try #require(GeminiError.requestFailed(URLError(.timedOut)).errorDescription)
        #expect(transport.contains(URLError(.timedOut).localizedDescription))
    }

    @Test
    func `A rate limit's description names the wait the server asked for`() throws {
        let named = try #require(GeminiError.rateLimited(LLMErrorDetail(retryAfter: 37)).errorDescription)
        #expect(named.contains("37"))
        #expect(GeminiError.rateLimited().errorDescription == LLMErrorCopy.rateLimited())
        #expect(GeminiError.rateLimited(LLMErrorDetail(retryAfter: 0.4)).errorDescription == LLMErrorCopy.rateLimited(), "under a second is no wait worth naming")
    }

    @Test
    func `A daily quota reads as a daily cap, not a short wait`() throws {
        let daily = try #require(GeminiError.dailyQuotaExceeded(LLMErrorDetail(providerMessage: "Quota exceeded.")).errorDescription)
        #expect(daily != LLMErrorCopy.rateLimited())
        let namesAWait = daily.contains(where: \.isNumber)
        #expect(!namesAWait, "the RetryInfo delay is not when the cap lifts")
    }

    // MARK: - Kind

    @Test
    func `Every case has a provider-neutral kind`() {
        #expect(GeminiError.apiKeyMissing.kind == .apiKeyMissing)
        #expect(GeminiError.apiKeyInaccessible(-25308).kind == .apiKeyInaccessible)
        #expect(GeminiError.invalidAPIKey.kind == .invalidAPIKey)
        #expect(GeminiError.invalidEndpoint("x").kind == .invalidInput)
        #expect(GeminiError.invalidModelID("x").kind == .invalidInput)
        #expect(GeminiError.emptyInput.kind == .invalidInput)
        #expect(GeminiError.imageEncodingFailed.kind == .invalidInput)
        #expect(GeminiError.invalidRequest("x").kind == .invalidRequest)
        #expect(GeminiError.requestFailed(URLError(.timedOut)).kind == .transport)
        #expect(GeminiError.invalidResponse(.emptyText).kind == .invalidResponse)
        #expect(GeminiError.rateLimited().kind == .rateLimited)
        #expect(GeminiError.dailyQuotaExceeded().kind == .insufficientQuota)
        #expect(GeminiError.requestTooLarge.kind == .requestTooLarge)
        #expect(GeminiError.serverError(503).kind == .serverUnavailable)
        #expect(GeminiError.serverError(409).kind == .invalidRequest)
        // An in-body status the loop retries is not a rejected request.
        #expect(GeminiError.serverError(429).kind == .rateLimited)
        #expect(GeminiError.serverError(408).kind == .serverUnavailable)
        #expect(GeminiError.serverError(425).kind == .serverUnavailable)
        #expect(GeminiError.serverError(501).kind == .invalidRequest)
        #expect(GeminiError.modelRetired("x").kind == .modelRetired)
        #expect(GeminiError.pinnedModelRetired("x").kind == .pinnedModelRetired)
        #expect(GeminiError.contentBlocked("SAFETY").kind == .contentBlocked)
        #expect(GeminiError.responseTruncated.kind == .responseTruncated)
    }

    @Test
    func `Gateway statuses are retried, permanent server statuses are not`() {
        #expect(GeminiError.serverError(502).isRetryable)
        #expect(GeminiError.serverError(524).isRetryable)
        #expect(GeminiError.serverError(529).isRetryable)
        #expect(!GeminiError.serverError(501).isRetryable)
        #expect(!GeminiError.serverError(404).isRetryable)
    }

    @Test
    func `The reason and the provider detail are readable through LLMClientError`() {
        let detail = LLMErrorDetail(providerMessage: "Quota exceeded.", retryAfter: 37, requestID: "req-1")
        let errors: [any LLMClientError] = [GeminiError.rateLimited(detail), GeminiError.serverError(503, detail)]
        #expect(errors.map(\.detail) == [detail, detail])
        #expect(errors.allSatisfy { $0.invalidResponseReason == nil })

        for reason in LLMInvalidResponseReason.allCases {
            let error: any LLMClientError = GeminiError.invalidResponse(reason)
            #expect(error.invalidResponseReason == reason)
            #expect(error.kind == .invalidResponse)
            #expect(error.detail == nil)
        }
        #expect(GeminiError.serverError(500).detail == LLMErrorDetail(), "a status alone carries an empty detail")
        #expect(GeminiError.rateLimited().detail == LLMErrorDetail())

        let quotaDetail = LLMErrorDetail(providerMessage: "You exceeded your current quota.", requestID: "req-2")
        #expect(GeminiError.dailyQuotaExceeded(quotaDetail).detail == quotaDetail)
    }
}
