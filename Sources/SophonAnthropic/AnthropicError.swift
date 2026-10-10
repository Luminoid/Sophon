//
//  AnthropicError.swift
//  SophonAnthropic
//
//  Errors surfaced by the Messages API request pipeline, with retry
//  classification. Claude-flavored copy resolves from this target's strings;
//  the cases every provider shares read from `LLMErrorCopy` in SophonCore.
//  Apps wanting feature-specific wording map cases at their feature layer.
//

import Foundation
import SophonCore

/// What a Claude call can fail with.
public enum AnthropicError: LLMClientError {
    case apiKeyMissing
    /// The Keychain refused to hand over the stored key (device locked); carries the OSStatus.
    case apiKeyInaccessible(OSStatus)
    case invalidAPIKey
    /// The base URL and path could not form a request URL (carries the offending string).
    case invalidEndpoint(String)
    /// The API rejected the request (HTTP 400) and this carries its message, or the
    /// client refused it before sending: a conversation that ends on an assistant
    /// turn, which models without prefill support (`AnthropicModel.acceptsPrefill`)
    /// answer with a 400.
    case invalidRequest(String)
    /// The caller had nothing to send (empty text input). App services throw it, and
    /// the client does when the final user turn had nothing it could send (no parts,
    /// or only a plain-text document that is not UTF-8).
    case emptyInput
    case imageEncodingFailed
    case requestFailed(Error)
    /// The response could not be read; the reason names the step that failed.
    case invalidResponse(LLMInvalidResponseReason)
    /// HTTP 429. Carries the provider's message, the wait it asked for, and
    /// its request ID when the response named them; the description names a
    /// wait of a second or more.
    case rateLimited(LLMErrorDetail = LLMErrorDetail())
    /// The account's credit balance is exhausted (a 400 whose message says so). Not retryable.
    case insufficientQuota
    /// HTTP 529: the API is temporarily overloaded. Retryable.
    case overloaded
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
    /// Claude declined the request (`stop_reason: refusal`).
    case contentBlocked(String)
    /// The response hit `max_tokens`, so it is incomplete.
    case responseTruncated

    public var errorDescription: String? {
        switch self {
        case .apiKeyMissing:
            String(localized: "anthropic.error.apiKeyMissing", bundle: .module)
        case .apiKeyInaccessible:
            LLMErrorCopy.apiKeyInaccessible.text
        case .invalidAPIKey:
            String(localized: "anthropic.error.invalidAPIKey", bundle: .module)
        case let .invalidEndpoint(url):
            String(format: String(localized: "anthropic.error.invalidEndpoint", bundle: .module), url)
        case let .invalidRequest(message):
            String(format: String(localized: "anthropic.error.invalidRequest", bundle: .module), message)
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
        case .insufficientQuota:
            String(localized: "anthropic.error.insufficientQuota", bundle: .module)
        case .overloaded:
            String(localized: "anthropic.error.overloaded", bundle: .module)
        case .requestTooLarge:
            LLMErrorCopy.requestTooLarge.text
        case let .serverError(code, _):
            String(format: String(localized: "anthropic.error.serverError", bundle: .module), code)
        case let .modelRetired(name):
            String(format: String(localized: "anthropic.error.modelRetired", bundle: .module), name)
        case let .pinnedModelRetired(name):
            String(format: String(localized: "anthropic.error.pinnedModelRetired", bundle: .module), name)
        case .contentBlocked:
            String(localized: "anthropic.error.contentBlocked", bundle: .module)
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
        case .invalidEndpoint, .emptyInput, .imageEncodingFailed: .invalidInput
        case .invalidRequest: .invalidRequest
        case .requestFailed: .transport
        case .invalidResponse: .invalidResponse
        case .rateLimited: .rateLimited
        case .requestTooLarge: .requestTooLarge
        case let .serverError(code, _): .forUnmappedStatus(code)
        case .modelRetired: .modelRetired
        case .pinnedModelRetired: .pinnedModelRetired
        case .contentBlocked: .contentBlocked
        case .responseTruncated: .responseTruncated
        case .insufficientQuota: .insufficientQuota
        case .overloaded: .serverUnavailable
        }
    }

    // MARK: - Retry Classification

    public var isRetryable: Bool {
        switch self {
        case .rateLimited, .overloaded, .requestTooLarge:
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
        case let .rateLimited(detail), let .serverError(_, detail): detail
        default: nil
        }
    }
}
