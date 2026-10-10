//
//  LLMRetryPolicyTests.swift
//  SophonCoreTests
//
//  Retry-policy input sanitizing (at init and on later assignment), the
//  backoff curve and its bounds, the renamed fallback flag, the server wait
//  an error carries, and the retry classification an error derives from its
//  kind.
//

import Foundation
import SophonCore
import Testing

/// An error that states only what the protocol cannot derive.
private struct KindOnlyError: LLMClientError {
    let kind: LLMErrorKind
    var isRetryable: Bool { false }
}

struct LLMRetryPolicyTests {
    @Test
    func `A retry policy sanitizes impossible delays and attempts`() {
        let broken = LLMRetryPolicy(maxAttempts: 0, baseDelay: -1, maxDelay: .nan)
        #expect(broken.maxAttempts == 1)
        #expect(broken.maxRetries == 0)
        #expect(broken.baseDelay == 0)
        #expect(broken.maxDelay == 6.0)
        #expect(broken.backoffDelay(retry: 1, retryAfter: -5) == 0)

        let infinite = LLMRetryPolicy(baseDelay: .infinity, maxDelay: .infinity)
        #expect(infinite.baseDelay == 0.8)
        #expect(infinite.maxDelay == 6.0)
    }

    @Test
    func `Values assigned after init are sanitized too`() {
        var policy = LLMRetryPolicy.default
        policy.maxAttempts = Int.min
        policy.baseDelay = .infinity
        policy.maxDelay = -.infinity
        #expect(policy.maxAttempts == 1)
        #expect(policy.maxRetries == 0)
        #expect(policy.baseDelay == 0.8)
        #expect(policy.maxDelay == 6.0)

        policy.maxDelay = 1e300
        policy.baseDelay = 1e300
        #expect(policy.maxDelay == LLMRetryPolicy.delayCeiling)
        #expect(policy.baseDelay == LLMRetryPolicy.delayCeiling)
    }

    @Test
    func `A delay is always finite and within the policy's bound`() {
        let huge = LLMRetryPolicy(baseDelay: 1e300, maxDelay: 1e300)
        #expect(huge.backoffDelay(retry: 1, retryAfter: nil) <= LLMRetryPolicy.delayCeiling)
        #expect(huge.backoffDelay(retry: 1, retryAfter: 1e30) == LLMRetryPolicy.delayCeiling)
        #expect(huge.backoffDelay(retry: 1, retryAfter: .infinity) <= LLMRetryPolicy.delayCeiling)

        // 0 x infinity: a zero base delay at a retry count whose factor overflows.
        let zero = LLMRetryPolicy(baseDelay: 0, maxDelay: 6)
        #expect(zero.backoffDelay(retry: 2000, retryAfter: nil) == 0)
        // A retry count no loop produces must not trap on the way to the exponent.
        #expect(LLMRetryPolicy(usesJitter: false).backoffDelay(retry: .min, retryAfter: nil) == 0.8)
        #expect(LLMRetryPolicy(usesJitter: false).backoffDelay(retry: .max, retryAfter: nil) == 6.0)

        for retry in [0, 1, 2, 10, 2000, Int.max] {
            let delay = LLMRetryPolicy.default.backoffDelay(retry: retry, retryAfter: nil)
            #expect(delay.isFinite && delay >= 0 && delay <= LLMRetryPolicy.default.maxDelay)
        }
    }

    @Test
    func `Backoff doubles, and jitter adds at most a fifth`() {
        let plain = LLMRetryPolicy.minimal
        #expect(plain.backoffDelay(retry: 1, retryAfter: nil) == 1.0)
        #expect(plain.backoffDelay(retry: 2, retryAfter: nil) == 2.0)
        #expect(plain.backoffDelay(retry: 3, retryAfter: nil) == 4.0)
        #expect(plain.backoffDelay(retry: 4, retryAfter: nil) == 6.0)

        let jittered = LLMRetryPolicy(baseDelay: 1.0, maxDelay: 100)
        for _ in 0 ..< 50 {
            let delay = jittered.backoffDelay(retry: 2, retryAfter: nil)
            #expect(delay >= 2.0 && delay <= 2.4)
        }
    }

    @Test
    func `Jitter still spreads delays that reached maxDelay`() {
        // Every retry here hits the cap; an upward jitter would be clamped away and all clients would wait 4 s.
        let capped = LLMRetryPolicy(baseDelay: 4, maxDelay: 4)
        let delays = (0 ..< 50).map { _ in capped.backoffDelay(retry: 3, retryAfter: nil) }
        let withinBounds = delays.allSatisfy { $0 >= 3.2 && $0 <= 4 }
        #expect(withinBounds, "jitter takes at most a fifth off at the cap")
        #expect(Set(delays).count > 1, "fifty identical waits mean the jitter vanished")

        let ceiling = LLMRetryPolicy(baseDelay: .greatestFiniteMagnitude, maxDelay: .greatestFiniteMagnitude)
        let delay = ceiling.backoffDelay(retry: .max, retryAfter: nil)
        #expect(delay >= LLMRetryPolicy.delayCeiling * 0.8 && delay <= LLMRetryPolicy.delayCeiling)
    }

    @Test
    func `The presets differ in every recovery step`() {
        #expect(LLMRetryPolicy.default.honorsRetryAfter)
        #expect(LLMRetryPolicy.default.usesJitter)
        #expect(LLMRetryPolicy.default.retriesWithFallbackModelWhenRetired)
        #expect(LLMRetryPolicy.default.downscalesImagesOnRetry)
        #expect(!LLMRetryPolicy.minimal.honorsRetryAfter)
        #expect(!LLMRetryPolicy.minimal.usesJitter)
        #expect(!LLMRetryPolicy.minimal.retriesWithFallbackModelWhenRetired)
        #expect(!LLMRetryPolicy.minimal.downscalesImagesOnRetry)
        #expect(LLMRetryPolicy.default != LLMRetryPolicy.minimal)
    }

    @Test
    @available(*, deprecated, message: "Exercises the pre-0.3 spelling on purpose")
    func `The pre-0.3 name of the fallback flag still works`() {
        var policy = LLMRetryPolicy(maxAttempts: 2, retriesWithFallbackModelOn404: false)
        #expect(!policy.retriesWithFallbackModelWhenRetired)
        #expect(policy.maxAttempts == 2)
        #expect(policy.stopsWhenServerDelayExceedsMaxDelay, "the pre-0.3 initializer takes the default for what came later")
        policy.retriesWithFallbackModelOn404 = true
        #expect(policy.retriesWithFallbackModelWhenRetired)
        #expect(policy.retriesWithFallbackModelOn404)
    }

    // MARK: - Server Delay

    @Test
    func `A server wait beyond maxDelay stops the default policy and no other`() {
        let policy = LLMRetryPolicy.default
        #expect(policy.stopsWhenServerDelayExceedsMaxDelay)
        #expect(policy.stops(forServerDelay: 37))
        #expect(!policy.stops(forServerDelay: 6), "a wait of exactly maxDelay is taken")
        #expect(!policy.stops(forServerDelay: 2))
        #expect(!policy.stops(forServerDelay: nil))
        #expect(!policy.stops(forServerDelay: .nan))

        #expect(!LLMRetryPolicy.minimal.stops(forServerDelay: 37), "minimal never reads the header")
        #expect(!LLMRetryPolicy(honorsRetryAfter: false).stops(forServerDelay: 37))
        #expect(!LLMRetryPolicy(stopsWhenServerDelayExceedsMaxDelay: false).stops(forServerDelay: 37))
    }

    @Test
    func `An error's server wait is never negative, endless, or past the ceiling`() {
        #expect(LLMErrorDetail(retryAfter: 37).retryAfter == 37)
        #expect(LLMErrorDetail(retryAfter: -5).retryAfter == 0)
        #expect(LLMErrorDetail(retryAfter: 1e9).retryAfter == LLMRetryPolicy.delayCeiling)
        #expect(LLMErrorDetail(retryAfter: .infinity).retryAfter == nil)
        #expect(LLMErrorDetail(retryAfter: .nan).retryAfter == nil)
        #expect(LLMErrorDetail().retryAfter == nil)

        var detail = LLMErrorDetail(retryAfter: 2)
        detail.retryAfter = -.infinity
        #expect(detail.retryAfter == nil)
        detail.retryAfter = 1e300
        #expect(detail.retryAfter == LLMRetryPolicy.delayCeiling)
    }

    // MARK: - Error Classification

    @Test
    func `Retry classification defaults follow the error kind`() {
        #expect(KindOnlyError(kind: .modelRetired).isModelRetired)
        #expect(!KindOnlyError(kind: .pinnedModelRetired).isModelRetired, "its builder would name the same model again")
        #expect(KindOnlyError(kind: .transport).shouldCompressImagesOnRetry)
        #expect(!KindOnlyError(kind: .transport).retriesOnlyWithSmallerImages)
        #expect(KindOnlyError(kind: .requestTooLarge).shouldCompressImagesOnRetry)
        #expect(KindOnlyError(kind: .requestTooLarge).retriesOnlyWithSmallerImages)
        for kind in [LLMErrorKind.rateLimited, .serverUnavailable, .invalidRequest, .invalidResponse, .contentBlocked] {
            let error = KindOnlyError(kind: kind)
            #expect(!error.isModelRetired && !error.shouldCompressImagesOnRetry && !error.retriesOnlyWithSmallerImages, "\(kind)")
        }
    }
}
