//
//  GeminiError.swift
//  SophonGemini
//
//  Errors surfaced by the Gemini request pipeline, with retry classification.
//  Gemini-flavored copy resolves from this target's strings; the cases every
//  provider shares read from `LLMErrorCopy` in SophonCore. Apps wanting
//  feature-specific wording map cases at their feature layer.
//

import Foundation
import SophonCore

/// What a Gemini call can fail with.
public enum GeminiError: LLMClientError {
    case apiKeyMissing
    /// The Keychain refused to hand over the stored key (device locked); carries the OSStatus.
    case apiKeyInaccessible(OSStatus)
    case invalidAPIKey
    /// The base URL is not something a request can go to (carries the offending string).
    case invalidEndpoint(String)
    /// The model identifier could not form a valid request URL (carries the offending ID).
    case invalidModelID(String)
    /// Gemini rejected the request (HTTP 400); carries the API's message.
    case invalidRequest(String)
    /// The caller had nothing to send (empty text input). Thrown by app services, not the client.
    case emptyInput
    case imageEncodingFailed
    case requestFailed(Error)
    /// The response could not be read; the reason names the step that failed.
    case invalidResponse(LLMInvalidResponseReason)
    /// HTTP 429. Carries the provider's message, the wait it asked for, and
    /// its request ID when the response named them; the description names a
    /// wait of a second or more.
    case rateLimited(LLMErrorDetail = LLMErrorDetail())
    /// HTTP 429 for a per-day quota (the free tier's requests per day per
    /// model): the cap lifts at midnight Pacific time, so a retry is pointless.
    /// Carries the provider's message and request ID, never a wait: the
    /// `RetryInfo` delay Gemini sends with it is not when the cap lifts.
    case dailyQuotaExceeded(LLMErrorDetail = LLMErrorDetail())
    /// HTTP 413: the request body is too large. Retried with smaller images
    /// when the request builder can re-encode them; fails at once otherwise.
    case requestTooLarge
    /// Any other failing HTTP status (carries it), with the provider's
    /// message, the wait it asked for, and its request ID when the response
    /// named them.
    case serverError(Int, LLMErrorDetail = LLMErrorDetail())
    /// The provider no longer serves the selected model (carries its ID). The
    /// stored selection has been reset to a fallback, so the next call
    /// succeeds.
    case modelRetired(String)
    /// The provider no longer serves a model the request named itself
    /// (carries its ID). The stored selection is not the model that failed
    /// and stays as it was; the feature that pins the model needs another.
    case pinnedModelRetired(String)
    /// Gemini refused or filtered the content (carries the block reason).
    case contentBlocked(String)
    /// Gemini hit its output-token limit, so the response is incomplete.
    case responseTruncated

    public var errorDescription: String? {
        switch self {
        case .apiKeyMissing:
            String(localized: "gemini.error.apiKeyMissing", bundle: .module)
        case .apiKeyInaccessible:
            LLMErrorCopy.apiKeyInaccessible.text
        case .invalidAPIKey:
            String(localized: "gemini.error.invalidAPIKey", bundle: .module)
        case let .invalidEndpoint(url):
            String(format: String(localized: "gemini.error.invalidEndpoint", bundle: .module), url)
        case let .invalidModelID(id):
            String(format: String(localized: "gemini.error.invalidModelID", bundle: .module), id)
        case let .invalidRequest(message):
            String(format: String(localized: "gemini.error.invalidRequest", bundle: .module), message)
        case .emptyInput:
            LLMErrorCopy.emptyInput.text
        case .imageEncodingFailed:
            LLMErrorCopy.imageEncodingFailed.text
        case let .requestFailed(error):
            LLMErrorCopy.networkError(detail: error.localizedDescription)
        case .invalidResponse:
            LLMErrorCopy.invalidResponse.text
        case let .rateLimited(detail):
            LLMErrorCopy.rateLimited(retryAfter: detail.retryAfter)
        case .dailyQuotaExceeded:
            String(localized: "gemini.error.dailyQuotaExceeded", bundle: .module)
        case .requestTooLarge:
            LLMErrorCopy.requestTooLarge.text
        case let .serverError(code, _):
            String(format: String(localized: "gemini.error.serverError", bundle: .module), code)
        case let .modelRetired(name):
            String(format: String(localized: "gemini.error.modelRetired", bundle: .module), name)
        case let .pinnedModelRetired(name):
            String(format: String(localized: "gemini.error.pinnedModelRetired", bundle: .module), name)
        case .contentBlocked:
            String(localized: "gemini.error.contentBlocked", bundle: .module)
        case .responseTruncated:
            LLMErrorCopy.responseTruncated.text
        }
    }

    // MARK: - Kind

    public var kind: LLMErrorKind {
        switch self {
        case .apiKeyMissing: .apiKeyMissing
        case .apiKeyInaccessible: .apiKeyInaccessible
        case .invalidAPIKey: .invalidAPIKey
        case .invalidModelID, .invalidEndpoint, .emptyInput, .imageEncodingFailed: .invalidInput
        case .invalidRequest: .invalidRequest
        case .requestFailed: .transport
        case .invalidResponse: .invalidResponse
        case .rateLimited: .rateLimited
        case .dailyQuotaExceeded: .insufficientQuota
        case .requestTooLarge: .requestTooLarge
        case let .serverError(code, _): .forUnmappedStatus(code)
        case .modelRetired: .modelRetired
        case .pinnedModelRetired: .pinnedModelRetired
        case .contentBlocked: .contentBlocked
        case .responseTruncated: .responseTruncated
        }
    }

    // MARK: - Retry Classification

    /// Whether an automatic backoff retry of the same request is worth attempting.
    /// Transient HTTP statuses (429, 5xx, 408), recoverable network failures, and
    /// an oversized request (re-sent with smaller images) qualify; permanent
    /// errors (bad key, an exhausted daily quota, blocked content, malformed
    /// parse) do not.
    public var isRetryable: Bool {
        switch self {
        case .rateLimited, .requestTooLarge:
            true
        case let .serverError(code, _):
            LLMHTTP.isRetryableServerCode(code)
        case let .requestFailed(error):
            LLMHTTP.isRetryableURLError(error)
        default:
            false
        }
    }

    // MARK: - Context

    public var invalidResponseReason: LLMInvalidResponseReason? {
        if case let .invalidResponse(reason) = self { return reason }
        return nil
    }

    public var detail: LLMErrorDetail? {
        switch self {
        case let .rateLimited(detail), let .dailyQuotaExceeded(detail), let .serverError(_, detail): detail
        default: nil
        }
    }
}
