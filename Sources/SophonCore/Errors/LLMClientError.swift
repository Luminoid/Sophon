//
//  LLMClientError.swift
//  SophonCore
//
//  Retry classification every provider error type exposes, so the shared retry
//  loop can drive backoff, model fallback, and image downscale without knowing
//  the provider's error cases.
//

import Foundation

/// What went wrong, in terms every provider shares. An app that holds
/// `any LLMClient` switches over this instead of three provider enums, for
/// example to send the user to the key settings on `.invalidAPIKey`. New
/// kinds may join in a minor release; keep a `default` branch.
public enum LLMErrorKind: Sendable, Hashable {
    /// No API key is stored.
    case apiKeyMissing
    /// The Keychain refused to hand over the key (a locked device).
    case apiKeyInaccessible
    /// The provider rejected the key.
    case invalidAPIKey
    /// The account has no credit or quota left; waiting will not help.
    case insufficientQuota
    /// Too many requests for now.
    case rateLimited
    /// The provider is overloaded or failing on its side.
    case serverUnavailable
    /// The provider rejected the request as malformed or unsupported.
    case invalidRequest
    /// The request body is too large.
    case requestTooLarge
    /// The selected model is gone, and the selection has moved to a fallback.
    case modelRetired
    /// A model the request named itself is gone. The selected model is not
    /// the one that failed, and stays as it was.
    case pinnedModelRetired
    /// The provider or the model refused the content.
    case contentBlocked
    /// The response was cut off before it was complete.
    case responseTruncated
    /// The response could not be read.
    case invalidResponse
    /// The request never completed: no connection, a timeout.
    case transport
    /// The caller's input or configuration is unusable: an empty prompt, an
    /// image that cannot be encoded, a malformed model ID or endpoint.
    case invalidInput

    /// The kind for an HTTP status no dedicated error case covers: 429 is a
    /// rate limit, the other statuses the retry loop retries (408, 425, most
    /// 5xx) mean the provider is unavailable, anything else is a rejected
    /// request.
    public static func forUnmappedStatus(_ code: Int) -> Self {
        if code == 429 { return .rateLimited }
        return LLMHTTP.isRetryableServerCode(code) ? .serverUnavailable : .invalidRequest
    }
}

/// What every provider error type exposes: a provider-neutral kind, and the
/// retry classification the shared loop drives its recovery from.
public protocol LLMClientError: LocalizedError {
    /// The failure in provider-neutral terms.
    var kind: LLMErrorKind { get }
    /// Whether an automatic backoff retry of the same request is worth attempting.
    var isRetryable: Bool { get }
    /// Whether the provider reported the selected model as gone, so the loop
    /// should retry once on the fallback model. False for a model the request
    /// pinned itself: its builder would name the same model again. Defaults
    /// to `kind == .modelRetired`.
    var isModelRetired: Bool { get }
    /// Whether the failure may stem from an oversized upload, so the retry
    /// should re-encode images smaller. Defaults to true for a transport
    /// failure and an oversized request (`kind` `.transport` or
    /// `.requestTooLarge`).
    var shouldCompressImagesOnRetry: Bool { get }
    /// Whether a retry is pointless unless the images actually shrink (HTTP
    /// 413): the loop then retries only when it can hand the request builder
    /// a smaller-image variant, and skips the backoff wait since the body
    /// changes. Defaults to `kind == .requestTooLarge`.
    var retriesOnlyWithSmallerImages: Bool { get }
    /// Which step could not read the response, when `kind` is
    /// `.invalidResponse`. Defaults to nil.
    var invalidResponseReason: LLMInvalidResponseReason? { get }
    /// What the provider sent with the failure (its message, the wait it
    /// asked for, its request ID), when the error carries it. Defaults to nil.
    var detail: LLMErrorDetail? { get }
}

public extension LLMClientError {
    var isModelRetired: Bool { kind == .modelRetired }
    var shouldCompressImagesOnRetry: Bool { kind == .transport || kind == .requestTooLarge }
    var retriesOnlyWithSmallerImages: Bool { kind == .requestTooLarge }
    var invalidResponseReason: LLMInvalidResponseReason? { nil }
    var detail: LLMErrorDetail? { nil }
}

/// Which step could not read a response. Every provider's `invalidResponse`
/// carries one, so a log line or a bug report tells the causes apart.
public enum LLMInvalidResponseReason: String, Sendable, Hashable, CaseIterable {
    /// The body is not the provider's response shape.
    case undecodableEnvelope
    /// Generation stopped early for a reason other than the output-token
    /// limit, so whatever text came back is partial.
    case unexpectedFinish
    /// The response carried no text.
    case emptyText
    /// The text did not decode as the requested type.
    case schemaMismatch
    /// The transport answered with something other than an HTTP response.
    case notHTTP
    /// The model listing could not be read.
    case undecodableModelList
}

/// What a provider sent along with a rate limit or a server error.
public struct LLMErrorDetail: Sendable, Hashable {
    /// The provider's own message. Not localized, and it may quote the
    /// request, so it suits a bug report but not user-facing copy.
    public var providerMessage: String?
    /// The wait the provider asked for (`Retry-After`, or Gemini's body
    /// hint), in seconds: never negative, capped at
    /// `LLMRetryPolicy.delayCeiling`, and nil for a non-finite value, here
    /// and on every later assignment.
    public var retryAfter: TimeInterval? {
        didSet { retryAfter = Self.sanitized(retryAfter) }
    }

    /// The provider's ID for the request, for a support ticket.
    public var requestID: String?

    public init(providerMessage: String? = nil, retryAfter: TimeInterval? = nil, requestID: String? = nil) {
        self.providerMessage = providerMessage
        self.retryAfter = Self.sanitized(retryAfter)
        self.requestID = requestID
    }

    private static func sanitized(_ retryAfter: TimeInterval?) -> TimeInterval? {
        guard let retryAfter, retryAfter.isFinite else { return nil }
        return min(max(0, retryAfter), LLMRetryPolicy.delayCeiling)
    }
}
