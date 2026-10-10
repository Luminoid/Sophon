//
//  LLMRetryPolicy.swift
//  SophonCore
//
//  Caller-controlled retry behavior shared by every provider client.
//  `.default` is the full loop (Retry-After, jitter, same-call model fallback on
//  a retired model, image downscale on retry); `.minimal` is plain fixed
//  exponential backoff, so adopting the richer loop is a deliberate choice.
//

import Foundation

/// How a client retries a failed request: attempt budget, backoff, and which
/// of the loop's recovery steps (fallback model, smaller images) it may take.
public struct LLMRetryPolicy: Sendable, Equatable {
    /// Longest wait the policy accepts for a single backoff (seconds). Delays
    /// are clamped to it however the policy was built, so a wait can never
    /// overflow `Duration` or park a request for hours.
    public static let delayCeiling: TimeInterval = 3600

    /// Total attempts including the first; 1 disables backoff retries. A
    /// retired model still gets its one attempt on the fallback model while
    /// `retriesWithFallbackModelWhenRetired` is on. Values below 1 count as 1.
    public var maxAttempts: Int {
        didSet { maxAttempts = max(1, maxAttempts) }
    }

    /// Exponential-backoff base delay (seconds); doubles each retry.
    public var baseDelay: TimeInterval {
        didSet { baseDelay = Self.sanitized(baseDelay, default: 0.8) }
    }

    /// Upper bound for a single backoff wait (seconds), also caps an honored Retry-After.
    public var maxDelay: TimeInterval {
        didSet { maxDelay = Self.sanitized(maxDelay, default: 6.0) }
    }

    /// Whether a `Retry-After` response header (seconds or HTTP date) overrides the computed backoff.
    public var honorsRetryAfter: Bool
    /// Whether a server wait longer than `maxDelay` ends the call with the
    /// error it came with. A retry sent before the time the server named is
    /// refused again, so cutting the wait short only delays the same error
    /// and spends quota on the way. Applies while `honorsRetryAfter` is on;
    /// off, the wait is clamped to `maxDelay` and the call retries.
    public var stopsWhenServerDelayExceedsMaxDelay: Bool
    /// Whether a random jitter (0-20% of the delay) spreads out clients that failed at the same moment.
    public var usesJitter: Bool
    /// Whether a retired-model error retries once against the fallback model within the same call.
    public var retriesWithFallbackModelWhenRetired: Bool
    /// Whether a transport failure or an oversized request re-encodes images smaller before retrying.
    public var downscalesImagesOnRetry: Bool

    /// Delays are sanitized, here and on every later assignment: negative
    /// values clamp to zero, values above `delayCeiling` clamp to it, and
    /// non-finite values fall back to the defaults, so a misconfigured policy
    /// can never trap the sleep.
    public init(
        maxAttempts: Int = 3,
        baseDelay: TimeInterval = 0.8,
        maxDelay: TimeInterval = 6.0,
        honorsRetryAfter: Bool = true,
        usesJitter: Bool = true,
        retriesWithFallbackModelWhenRetired: Bool = true,
        downscalesImagesOnRetry: Bool = true,
        stopsWhenServerDelayExceedsMaxDelay: Bool = true
    ) {
        self.maxAttempts = max(1, maxAttempts)
        self.baseDelay = Self.sanitized(baseDelay, default: 0.8)
        self.maxDelay = Self.sanitized(maxDelay, default: 6.0)
        self.honorsRetryAfter = honorsRetryAfter
        self.stopsWhenServerDelayExceedsMaxDelay = stopsWhenServerDelayExceedsMaxDelay
        self.usesJitter = usesJitter
        self.retriesWithFallbackModelWhenRetired = retriesWithFallbackModelWhenRetired
        self.downscalesImagesOnRetry = downscalesImagesOnRetry
    }

    /// The full loop: Retry-After honoring (a wait within `maxDelay` is
    /// taken, a longer one ends the call), jitter, same-call fallback on a
    /// retired model, image downscale on transport failure.
    public static let `default` = Self()

    /// Fixed exponential backoff on transient errors only. A retired model still
    /// resets the persisted model selection but the in-flight call fails.
    public static let minimal = Self(
        maxAttempts: 3,
        baseDelay: 1.0,
        maxDelay: 6.0,
        honorsRetryAfter: false,
        usesJitter: false,
        retriesWithFallbackModelWhenRetired: false,
        downscalesImagesOnRetry: false,
        stopsWhenServerDelayExceedsMaxDelay: false
    )

    /// Whether a server asking for `serverDelay` seconds ends the call under
    /// this policy (see `stopsWhenServerDelayExceedsMaxDelay`).
    public func stops(forServerDelay serverDelay: TimeInterval?) -> Bool {
        guard honorsRetryAfter, stopsWhenServerDelayExceedsMaxDelay, let serverDelay, serverDelay.isFinite else { return false }
        return serverDelay > maxDelay
    }

    /// Max automatic retries on transient errors. Total attempts = maxRetries + 1.
    public var maxRetries: Int {
        max(1, maxAttempts) - 1
    }

    /// Exponential backoff capped at `maxDelay`, with optional jitter. Honors a
    /// server `Retry-After` (already parsed to seconds) when enabled. The
    /// result is always finite and within `0...maxDelay`. Jitter adds up to a
    /// fifth of the delay; where that would cross `maxDelay` it takes the
    /// fifth off instead, so clients that all reached the cap still spread out.
    public func backoffDelay(retry: Int, retryAfter: TimeInterval?) -> TimeInterval {
        if honorsRetryAfter, let retryAfter, retryAfter.isFinite {
            return min(max(0, retryAfter), maxDelay)
        }
        let exponential = baseDelay * pow(2.0, Double(max(1, retry) - 1))
        // 0 x infinity (a zero base delay at a huge retry count) is NaN.
        guard !exponential.isNaN else { return 0 }
        let capped = min(exponential, maxDelay)
        guard usesJitter else { return capped }
        let jitter = capped * Double.random(in: 0 ... 0.2)
        return capped + jitter <= maxDelay ? capped + jitter : capped - jitter
    }

    private static func sanitized(_ value: TimeInterval, default fallback: TimeInterval) -> TimeInterval {
        value.isFinite ? min(max(0, value), delayCeiling) : fallback
    }
}

// MARK: - Renamed API

public extension LLMRetryPolicy {
    /// A retired model is no longer recognized from a 404 alone: the
    /// OpenAI-compatible clients also read it from an HTTP 400 body (Claude
    /// from a 404 `not_found_error`), so the name no longer fit.
    @available(*, deprecated, renamed: "retriesWithFallbackModelWhenRetired")
    var retriesWithFallbackModelOn404: Bool {
        get { retriesWithFallbackModelWhenRetired }
        set { retriesWithFallbackModelWhenRetired = newValue }
    }

    @available(*, deprecated, message: "Use init(maxAttempts:baseDelay:maxDelay:honorsRetryAfter:usesJitter:retriesWithFallbackModelWhenRetired:…) instead")
    init(
        maxAttempts: Int = 3,
        baseDelay: TimeInterval = 0.8,
        maxDelay: TimeInterval = 6.0,
        honorsRetryAfter: Bool = true,
        usesJitter: Bool = true,
        retriesWithFallbackModelOn404: Bool,
        downscalesImagesOnRetry: Bool = true
    ) {
        self.init(
            maxAttempts: maxAttempts,
            baseDelay: baseDelay,
            maxDelay: maxDelay,
            honorsRetryAfter: honorsRetryAfter,
            usesJitter: usesJitter,
            retriesWithFallbackModelWhenRetired: retriesWithFallbackModelOn404,
            downscalesImagesOnRetry: downscalesImagesOnRetry
        )
    }
}
