//
//  OpenAIError.swift
//  SophonOpenAI
//
//  Errors surfaced by the OpenAI-compatible request pipeline, with retry
//  classification. Key errors carry the endpoint's display name so a Groq or
//  DeepSeek user reads the right provider in the copy. Provider-flavored copy
//  resolves from this target's strings; the cases every provider shares read
//  from `LLMErrorCopy` in SophonCore.
//

import Foundation
import SophonCore

/// What a call to an OpenAI-compatible endpoint can fail with.
public enum OpenAIError: LLMClientError {
    case apiKeyMissing(provider: String)
    /// The Keychain refused to hand over the stored key (device locked); carries the OSStatus.
    case apiKeyInaccessible(OSStatus)
    case invalidAPIKey(provider: String)
    /// The endpoint base URL and path could not form a request URL (carries the offending string).
    case invalidEndpoint(String)
    /// The provider rejected the request. Carries a reason or a localized model access hint.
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
    /// The account has no remaining credit or quota (HTTP 402, or 429 with a billing code). Not retryable.
    case insufficientQuota
    /// The account needs an API plan or funded pay-as-you-go access.
    case apiAccessRequired(provider: String)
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
    /// The provider refused or filtered the content (carries the reason: "refusal", "content_filter").
    case contentBlocked(String)
    /// The provider hit the output-token limit, so the response is incomplete.
    case responseTruncated

    public var errorDescription: String? {
        switch self {
        case let .apiKeyMissing(provider):
            String(format: String(localized: "openai.error.apiKeyMissing", bundle: .module), provider)
        case .apiKeyInaccessible:
            LLMErrorCopy.apiKeyInaccessible.text
        case let .invalidAPIKey(provider):
            String(format: String(localized: "openai.error.invalidAPIKey", bundle: .module), provider)
        case let .invalidEndpoint(url):
            String(format: String(localized: "openai.error.invalidEndpoint", bundle: .module), url)
        case let .invalidRequest(message):
            String(format: String(localized: "openai.error.invalidRequest", bundle: .module), message)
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
            String(localized: "openai.error.insufficientQuota", bundle: .module)
        case let .apiAccessRequired(provider):
            String(format: String(localized: "openai.error.apiAccessRequired", bundle: .module), provider)
        case .requestTooLarge:
            LLMErrorCopy.requestTooLarge.text
        case let .serverError(code, _):
            String(format: String(localized: "openai.error.serverError", bundle: .module), code)
        case let .modelRetired(name):
            String(format: String(localized: "openai.error.modelRetired", bundle: .module), name)
        case let .pinnedModelRetired(name):
            String(format: String(localized: "openai.error.pinnedModelRetired", bundle: .module), name)
        case .contentBlocked:
            String(localized: "openai.error.contentBlocked", bundle: .module)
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
        case .insufficientQuota, .apiAccessRequired: .insufficientQuota
        }
    }

    // MARK: - Retry Classification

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
        case let .rateLimited(detail), let .serverError(_, detail): detail
        default: nil
        }
    }
}

extension OpenAIErrorPayload.ModelAccessIssue {
    /// Account IDs can appear in Ark's messages, so return only a recovery hint.
    var recoveryHint: String {
        switch self {
        case .activationRequired: String(localized: "openai.error.modelActivationRequired", bundle: .module)
        case .endpointRequired: String(localized: "openai.error.modelEndpointRequired", bundle: .module)
        case .checkAccess: String(localized: "openai.error.modelCheckAccess", bundle: .module)
        }
    }
}
