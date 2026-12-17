//
//  LLMRetryLoopTests.swift
//  SophonCoreTests
//
//  Unit tests for the shared retry loop with a fake error type: transient
//  backoff, permanent short-circuit, one-shot fallback on a retired model,
//  image downscale on transport failure, the size-only retry of an oversized
//  request, unclassified errors passing through unretried, and a cancellation
//  leaving as `CancellationError` from every step.
//

import Foundation
import SophonCore
import SophonTestSupport
import Testing

private enum FakeError: LLMClientError {
    case transient
    case permanent
    case retired
    case transport
    case tooLarge

    var kind: LLMErrorKind { self == .transport ? .transport : .serverUnavailable }
    var isRetryable: Bool { self == .transient || self == .transport || self == .tooLarge }
    var isModelRetired: Bool { self == .retired }
    var shouldCompressImagesOnRetry: Bool { self == .transport || self == .tooLarge }
    var retriesOnlyWithSmallerImages: Bool { self == .tooLarge }
    var errorDescription: String? { nil }
}

private struct UnrelatedError: Error {}

/// A retryable error that names its own wait, as Gemini's body `RetryInfo` does on any status.
private struct DelayedError: LLMClientError {
    let wait: TimeInterval

    var kind: LLMErrorKind { .serverUnavailable }
    var isRetryable: Bool { true }
    var isModelRetired: Bool { false }
    var shouldCompressImagesOnRetry: Bool { false }
    var detail: LLMErrorDetail? { LLMErrorDetail(retryAfter: wait) }
    var errorDescription: String? { nil }
}

/// A count that a task and the test waiting on it can both reach.
private final class AttemptCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int { lock.withLock { count } }

    func increment() {
        lock.withLock { count += 1 }
    }
}

struct LLMRetryLoopTests {
    /// Sub-millisecond delays so the backoff path runs without slowing the suite.
    private static let fastPolicy = LLMRetryPolicy(maxAttempts: 3, baseDelay: 0.001, maxDelay: 0.002, honorsRetryAfter: true, usesJitter: false)

    private static func makeResponse(headers: [String: String]? = nil) throws -> HTTPURLResponse {
        let url = try #require(URL(string: "https://example.com"))
        return try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: headers))
    }

    /// Runs the loop with `outcomes` consumed one per attempt: nil means decode
    /// succeeds, an error means decode throws it. The loop's lines go to `recorder`.
    private static func run(
        policy: LLMRetryPolicy = fastPolicy,
        canDownscaleImages: Bool = true,
        outcomes: [Error?],
        headers: [String: String]? = nil,
        recorder: LLMLogRecorder = LLMLogRecorder(),
        metadata: LLMResponseMetadata? = nil
    ) async throws -> (result: String, variants: [LLMRequestVariant]) {
        var remaining = outcomes
        var variants: [LLMRequestVariant] = []
        let response = try makeResponse(headers: headers)
        let result = try await recorder.record {
            try await LLMRetryLoop.run(
                providerName: "Fake",
                label: "test",
                policy: policy,
                initialModelID: "primary",
                fallbackModelID: "fallback",
                canDownscaleImages: canDownscaleImages,
                category: .core,
                metadata: { _, response in metadata ?? LLMResponseMetadata(requestID: LLMHTTP.requestID(in: response)) },
                buildRequest: { variant in
                    variants.append(variant)
                    var request = URLRequest(url: response.url ?? URL(fileURLWithPath: "/"))
                    request.httpBody = Data("{}".utf8)
                    return request
                },
                perform: { _ in (Data(), response) },
                decode: { _, _ in
                    let outcome = remaining.isEmpty ? nil : remaining.removeFirst()
                    if let outcome { throw outcome }
                    return "ok"
                }
            )
        }
        return (result, variants)
    }

    @Test(arguments: [false, true])
    func `The public retry loop keeps both model IDs in private debug details only`(fallbackFails: Bool) async throws {
        let recorder = LLMLogRecorder()
        let response = try Self.makeResponse()
        let url = try #require(response.url)
        let primary = "tunedModels/private-garden"
        let fallback = "vendor/private-orchard"
        var requested: [String] = []

        do {
            let result = try await recorder.record {
                try await LLMRetryLoop.run(
                    providerName: "Fake",
                    label: "test",
                    policy: Self.fastPolicy,
                    initialModelID: primary,
                    fallbackModelID: fallback,
                    buildRequest: { variant in
                        requested.append(variant.modelID)
                        return URLRequest(url: url)
                    },
                    perform: { _ in (Data(), response) },
                    decode: { _, _ in
                        if requested.count == 1 { throw FakeError.retired }
                        if fallbackFails { throw FakeError.permanent }
                        return "ok"
                    }
                )
            }
            #expect(!fallbackFails && result == "ok")
            #expect(recorder.contains("custom succeeded"))
        } catch FakeError.permanent {
            #expect(fallbackFails)
            #expect(recorder.contains("custom failed"))
        }

        #expect(requested == [primary, fallback])
        #expect(recorder.contains("custom is retired; retrying with fallback model custom"))
        #expect(!recorder.contains(primary))
        #expect(!recorder.contains(fallback))
        #expect(recorder.entries(at: .debug).compactMap(\.privateDetail) == requested)
        #expect(recorder.entries.filter { $0.level != .debug }.allSatisfy { $0.privateDetail == nil })
    }

    @Test
    func `A success logs one notice naming the model, the status, the attempts, the request ID, and the tokens`() async throws {
        let recorder = LLMLogRecorder()
        let metadata = LLMResponseMetadata(requestID: "req_123", inputTokens: 1200, outputTokens: 340)
        _ = try await Self.run(outcomes: [FakeError.transient, nil], recorder: recorder, metadata: metadata)
        let successLines = recorder.entries.filter { $0.message.contains("succeeded") }
        #expect(successLines.count == 1)
        #expect(successLines.first?.level == .notice)
        #expect(successLines.first?.category == "Core")
        #expect(successLines.first?.message.contains("Fake test: primary succeeded in") == true)
        #expect(recorder.messages(at: .info).first?.contains("attempt 1 took ") == true)
        #expect(successLines.first?.message.contains("(HTTP 200) after 2 attempts; final attempt took ") == true)
        #expect(successLines.first?.message.hasSuffix("s; request req_123; tokens 1200 in, 340 out") == true)
    }

    @Test
    func `A first-attempt success logs no attempt count, and the request ID comes from the response header by default`() async throws {
        let recorder = LLMLogRecorder()
        _ = try await Self.run(outcomes: [nil], recorder: recorder)
        #expect(recorder.entries(at: .notice).count == 1)
        #expect(recorder.entries(at: .notice).first?.message.hasSuffix("(HTTP 200)") == true)
        #expect(recorder.entries(at: .debug).first?.privateDetail == "primary")

        let withHeader = LLMLogRecorder()
        _ = try await Self.run(outcomes: [nil], headers: ["x-request-id": "req_abc"], recorder: withHeader)
        #expect(withHeader.entries(at: .notice).first?.message.hasSuffix("(HTTP 200); request req_abc") == true)
    }

    @Test
    func `A call that fails logs one error summary before the error leaves`() async {
        let recorder = LLMLogRecorder()
        await #expect(throws: FakeError.transient) {
            _ = try await Self.run(
                outcomes: [FakeError.transient, FakeError.transient, FakeError.transient],
                headers: ["request-id": "req_9"],
                recorder: recorder
            )
        }
        let errors = recorder.entries(at: .error)
        #expect(errors.count == 1)
        let line = errors.first?.message ?? ""
        #expect(line.hasPrefix("Fake test: primary failed after 3 attempts in "))
        #expect(line.contains(": serverUnavailable (HTTP 200, 2 request bytes); request req_9"))
        #expect(line.contains("FakeError.transient"), "the error's own summary is attached")
        #expect(recorder.messages(at: .info).count(where: { $0.contains("transient error, retry") }) == 2)
    }

    @Test
    func `A permanent failure is summarized after one attempt`() async {
        let recorder = LLMLogRecorder()
        await #expect(throws: FakeError.permanent) {
            _ = try await Self.run(outcomes: [FakeError.permanent], recorder: recorder)
        }
        #expect(recorder.messages(at: .error).count == 1)
        #expect(recorder.messages(at: .error).first?.contains("failed after 1 attempt in ") == true)
    }

    @Test
    func `An error that is not a provider error is summarized as unclassified`() async {
        let recorder = LLMLogRecorder()
        await #expect(throws: UnrelatedError.self) {
            _ = try await Self.run(outcomes: [UnrelatedError()], recorder: recorder)
        }
        #expect(recorder.messages(at: .error).count == 1)
        #expect(recorder.messages(at: .error).first?.contains(": unclassified error (HTTP 200, 2 request bytes)") == true)
    }

    @Test
    func `The fallback swap is a notice naming both models`() async throws {
        let recorder = LLMLogRecorder()
        _ = try await Self.run(outcomes: [FakeError.retired, nil], recorder: recorder)
        #expect(recorder.messages(at: .notice).contains("Fake test: primary is retired; retrying with fallback model fallback"))
        #expect(recorder.messages(at: .error).isEmpty)
    }

    @Test
    func `Transient errors are retried up to the policy's attempts`() async throws {
        let (result, variants) = try await Self.run(outcomes: [FakeError.transient, FakeError.transient, nil])
        #expect(result == "ok")
        #expect(variants.count == 3)
        #expect(variants.allSatisfy { $0.modelID == "primary" })
    }

    @Test
    func `Exhausting the attempts rethrows the transient error`() async {
        await #expect(throws: FakeError.transient) {
            _ = try await Self.run(outcomes: [FakeError.transient, FakeError.transient, FakeError.transient, nil])
        }
    }

    @Test
    func `One attempt means no backoff retry`() async {
        let single = LLMRetryPolicy(maxAttempts: 1, baseDelay: 0.001, maxDelay: 0.002)
        await #expect(throws: FakeError.transient) {
            _ = try await Self.run(policy: single, outcomes: [FakeError.transient, nil])
        }
    }

    @Test
    func `Permanent errors are not retried`() async throws {
        var attempts = 0
        do {
            _ = try await Self.run(outcomes: [FakeError.permanent, nil])
        } catch FakeError.permanent {
            attempts = 1
        }
        #expect(attempts == 1)
    }

    @Test
    func `A retired model retries once on the fallback model`() async throws {
        let (result, variants) = try await Self.run(outcomes: [FakeError.retired, nil])
        #expect(result == "ok")
        #expect(variants.map(\.modelID) == ["primary", "fallback"])
    }

    @Test
    func `A retired fallback is not retried again`() async {
        await #expect(throws: FakeError.retired) {
            _ = try await Self.run(outcomes: [FakeError.retired, FakeError.retired, nil])
        }
    }

    @Test
    func `Fallback retry is policy-gated`() async {
        let policy = LLMRetryPolicy(maxAttempts: 3, baseDelay: 0.001, maxDelay: 0.002, retriesWithFallbackModelWhenRetired: false)
        await #expect(throws: FakeError.retired) {
            _ = try await Self.run(policy: policy, outcomes: [FakeError.retired, nil])
        }
    }

    @Test
    func `Transport failures request compressed images on the retry`() async throws {
        let (_, variants) = try await Self.run(outcomes: [FakeError.transport, nil])
        #expect(variants.map(\.useCompressedImages) == [false, true])

        let policy = LLMRetryPolicy(maxAttempts: 3, baseDelay: 0.001, maxDelay: 0.002, downscalesImagesOnRetry: false)
        let (_, plain) = try await Self.run(policy: policy, outcomes: [FakeError.transport, nil])
        #expect(plain.map(\.useCompressedImages) == [false, false])
    }

    @Test
    func `Transport failures are still retried when the body cannot shrink`() async throws {
        let (result, variants) = try await Self.run(canDownscaleImages: false, outcomes: [FakeError.transport, nil])
        #expect(result == "ok")
        #expect(variants.map(\.useCompressedImages) == [false, false])
    }

    @Test
    func `An oversized request is retried only with smaller images, and only once`() async throws {
        let (result, variants) = try await Self.run(outcomes: [FakeError.tooLarge, nil])
        #expect(result == "ok")
        #expect(variants.map(\.useCompressedImages) == [false, true])

        // Still too large after the re-encode: no third, identical upload.
        var attempts = 0
        let response = try Self.makeResponse()
        do {
            _ = try await LLMRetryLoop.run(
                providerName: "Fake",
                label: "test",
                policy: Self.fastPolicy,
                initialModelID: "primary",
                fallbackModelID: "fallback",
                buildRequest: { _ in
                    attempts += 1
                    return URLRequest(url: response.url ?? URL(fileURLWithPath: "/"))
                },
                perform: { _ in (Data(), response) },
                decode: { _, _ -> String in throw FakeError.tooLarge }
            )
            Issue.record("Expected the second 413 to be final")
        } catch FakeError.tooLarge {
            // expected
        }
        #expect(attempts == 2)
    }

    @Test
    func `An oversized request fails at once when the builder cannot vary the body`() async throws {
        var attempts = 0
        do {
            _ = try await Self.run(canDownscaleImages: false, outcomes: [FakeError.tooLarge, nil])
            Issue.record("Expected tooLarge")
        } catch FakeError.tooLarge {
            attempts = 1
        }
        #expect(attempts == 1)

        let noDownscale = LLMRetryPolicy(maxAttempts: 3, baseDelay: 0.001, maxDelay: 0.002, downscalesImagesOnRetry: false)
        await #expect(throws: FakeError.tooLarge) {
            _ = try await Self.run(policy: noDownscale, outcomes: [FakeError.tooLarge, nil])
        }
    }

    @Test
    func `Errors outside LLMClientError propagate without retry`() async {
        await #expect(throws: UnrelatedError.self) {
            _ = try await Self.run(outcomes: [UnrelatedError(), nil])
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func `A Retry-After within maxDelay is the wait the loop takes`() async throws {
        // A computed backoff would print 0.0s; only the header explains 0.3s.
        let policy = LLMRetryPolicy(maxAttempts: 3, baseDelay: 0.001, maxDelay: 0.5, usesJitter: false)
        let recorder = LLMLogRecorder()
        let (result, variants) = try await Self.run(
            policy: policy,
            outcomes: [FakeError.transient, nil],
            headers: ["Retry-After": "0.3"],
            recorder: recorder
        )
        #expect(result == "ok")
        #expect(variants.count == 2)
        #expect(recorder.contains("transient error, retry 1/2 in 0.3s"))

        // Ignored when the policy says so: the computed backoff stands.
        let deaf = LLMRetryPolicy(maxAttempts: 3, baseDelay: 0.001, maxDelay: 0.5, honorsRetryAfter: false, usesJitter: false)
        #expect(deaf.backoffDelay(retry: 1, retryAfter: 0.4) == 0.001)
        #expect(Self.fastPolicy.backoffDelay(retry: 1, retryAfter: 0.0015) == 0.0015)
    }

    @Test(.timeLimit(.minutes(1)))
    func `A server wait beyond maxDelay ends the call instead of retrying early`() async {
        let recorder = LLMLogRecorder()
        do {
            _ = try await Self.run(
                outcomes: [FakeError.transient, nil],
                headers: ["Retry-After": "37"],
                recorder: recorder
            )
            Issue.record("Expected the transient error")
        } catch FakeError.transient {
            // expected: the error the server answered with, at once
        } catch {
            Issue.record("Expected the transient error, got \(error)")
        }
        #expect(recorder.messages(at: .notice).contains { $0.contains("the server asks for 37s") })
        #expect(!recorder.contains("transient error, retry"), "no retry goes out before the time the server named")
        #expect(recorder.messages(at: .error).count == 1, "the refusal to wait still ends in one failure summary")
    }

    @Test(.timeLimit(.minutes(1)))
    func `A wait the error carries is the one the loop takes, with no header`() async throws {
        // A computed backoff would print 0.0s; only the error's own wait explains 0.3s.
        let policy = LLMRetryPolicy(maxAttempts: 3, baseDelay: 0.001, maxDelay: 0.5, usesJitter: false)
        let recorder = LLMLogRecorder()
        let (result, variants) = try await Self.run(policy: policy, outcomes: [DelayedError(wait: 0.3), nil], recorder: recorder)
        #expect(result == "ok")
        #expect(variants.count == 2)
        #expect(recorder.contains("transient error, retry 1/2 in 0.3s"))
    }

    @Test(.timeLimit(.minutes(1)))
    func `A long wait the error carries ends the call, as a header's would`() async {
        let recorder = LLMLogRecorder()
        do {
            _ = try await Self.run(outcomes: [DelayedError(wait: 37), nil], recorder: recorder)
            Issue.record("Expected the delayed error")
        } catch is DelayedError {
            // expected: the error the server answered with, at once
        } catch {
            Issue.record("Expected the delayed error, got \(error)")
        }
        #expect(recorder.messages(at: .notice).contains { $0.contains("the server asks for 37s") })
        #expect(!recorder.contains("transient error, retry"))
        #expect(recorder.messages(at: .error).first?.contains("server asked to wait 37s") == true)
    }

    @Test(.timeLimit(.minutes(1)))
    func `The error's wait wins over the header`() async throws {
        let policy = LLMRetryPolicy(maxAttempts: 3, baseDelay: 0.001, maxDelay: 0.5, usesJitter: false)
        let recorder = LLMLogRecorder()
        _ = try await Self.run(policy: policy, outcomes: [DelayedError(wait: 0.2), nil], headers: ["Retry-After": "0.4"], recorder: recorder)
        #expect(recorder.contains("transient error, retry 1/2 in 0.2s"))
    }

    @Test(.timeLimit(.minutes(1)))
    func `A policy can clamp a long server wait and retry anyway`() async throws {
        // Retry-After of 9999s must not stall the test: the policy caps it at 2 ms.
        var clamping = Self.fastPolicy
        clamping.stopsWhenServerDelayExceedsMaxDelay = false
        let recorder = LLMLogRecorder()
        let (result, variants) = try await Self.run(
            policy: clamping,
            outcomes: [FakeError.transient, nil],
            headers: ["Retry-After": "9999"],
            recorder: recorder
        )
        #expect(result == "ok")
        #expect(variants.count == 2)
        #expect(recorder.contains("transient error, retry 1/2 in 0.0s"))

        // A policy that ignores the header never stops for it either.
        var deaf = Self.fastPolicy
        deaf.honorsRetryAfter = false
        let (ignored, _) = try await Self.run(policy: deaf, outcomes: [FakeError.transient, nil], headers: ["Retry-After": "9999"])
        #expect(ignored == "ok")
    }

    // MARK: - Requested Model

    @Test
    func `The sent body's model reaches decode only on the statuses that name a model`() async throws {
        var seen: [String?] = []
        for status in [404, 200, 400] {
            let url = try #require(URL(string: "https://example.com"))
            let response = try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
            _ = try await LLMRetryLoop.run(
                providerName: "Fake",
                label: "test",
                policy: Self.fastPolicy,
                initialModelID: "primary",
                fallbackModelID: "fallback",
                category: .core,
                metadata: { _, _ in LLMResponseMetadata() },
                requestedModelOnStatuses: [400, 404],
                buildRequest: { variant in
                    var request = URLRequest(url: url)
                    request.httpBody = Data(#"{"messages":[],"model":"\#(variant.modelID)"}"#.utf8)
                    return request
                },
                perform: { _ in (Data(), response) },
                decode: { _, _, requestedModelID in
                    seen.append(requestedModelID)
                    return "ok"
                }
            )
        }
        #expect(seen == ["primary", nil, "primary"])
    }

    // MARK: - Cancellation

    @Test(arguments: [1, 2, 3])
    func `Cancellation stops after the current step even when it returns successfully`(cancelAt: Int) async throws {
        let recorder = LLMLogRecorder()
        let steps = AttemptCounter()
        let response = try Self.makeResponse()
        let url = try #require(response.url)
        let task = Task {
            func step() {
                steps.increment()
                if steps.value == cancelAt { withUnsafeCurrentTask { $0?.cancel() } }
            }
            return try await recorder.record {
                try await LLMRetryLoop.run(
                    providerName: "Fake",
                    label: "test",
                    policy: Self.fastPolicy,
                    initialModelID: "primary",
                    fallbackModelID: "fallback",
                    buildRequest: { _ in
                        step()
                        return URLRequest(url: url)
                    },
                    perform: { _ in
                        step()
                        return (Data(), response)
                    },
                    decode: { _, _ in
                        step()
                        return "ok"
                    }
                )
            }
        }

        await #expect(throws: CancellationError.self) { _ = try await task.value }
        #expect(steps.value == cancelAt)
        #expect(recorder.entries.allSatisfy { $0.level == .debug })
    }

    @Test
    func `A URL cancellation from a caller closure leaves as CancellationError`() async {
        let recorder = LLMLogRecorder()
        await #expect(throws: CancellationError.self) {
            _ = try await Self.run(outcomes: [URLError(.cancelled)], recorder: recorder)
        }
        #expect(recorder.entries.allSatisfy { $0.level == .debug })
    }

    @Test(.timeLimit(.minutes(1)))
    func `A task cancelled during an attempt stops there`() async throws {
        let attempts = AttemptCounter()
        let response = try Self.makeResponse()
        let policy = Self.fastPolicy
        let task = Task {
            try await LLMRetryLoop.run(
                providerName: "Fake",
                label: "test",
                policy: policy,
                initialModelID: "primary",
                fallbackModelID: "fallback",
                buildRequest: { _ in
                    attempts.increment()
                    return URLRequest(url: response.url ?? URL(fileURLWithPath: "/"))
                },
                perform: { _ in (Data(), response) },
                decode: { _, _ -> String in
                    withUnsafeCurrentTask { $0?.cancel() }
                    throw FakeError.transient
                }
            )
        }
        await #expect(throws: CancellationError.self) {
            _ = try await task.value
        }
        #expect(attempts.value == 1, "a cancelled call is reported as cancelled, not retried")
    }

    @Test(.timeLimit(.minutes(1)))
    func `A task cancelled during the backoff wait leaves at once`() async throws {
        // Five seconds of backoff: only a cancellation ends this test in time.
        let slow = LLMRetryPolicy(maxAttempts: 3, baseDelay: 5, maxDelay: 5, usesJitter: false)
        let started = ContinuousClock.now
        let recorder = LLMLogRecorder()
        let task = Task {
            try await Self.run(policy: slow, outcomes: [FakeError.transient, nil], recorder: recorder)
        }
        // Wait for the loop to reach the backoff, counting polls rather than time:
        // a busy test host can hold the task back for longer than any fixed sleep.
        var polls = 0
        while !recorder.contains("transient error, retry 1/"), polls < 500 {
            polls += 1
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(recorder.contains("transient error, retry 1/"), "the loop never reached its backoff wait")
        task.cancel()
        await #expect(throws: CancellationError.self) {
            _ = try await task.value
        }
        #expect(ContinuousClock.now - started < .seconds(4))
        #expect(recorder.messages(at: .error).isEmpty, "a cancellation is not a failure")
    }

    @Test(.timeLimit(.minutes(1)))
    func `A task cancelled before it starts never builds a request`() async throws {
        let attempts = AttemptCounter()
        let response = try Self.makeResponse()
        let policy = Self.fastPolicy
        let task = Task {
            // Cancelled by the time the loop is entered: only its own check can notice.
            withUnsafeCurrentTask { $0?.cancel() }
            return try await LLMRetryLoop.run(
                providerName: "Fake",
                label: "test",
                policy: policy,
                initialModelID: "primary",
                fallbackModelID: "fallback",
                buildRequest: { _ in
                    attempts.increment()
                    return URLRequest(url: response.url ?? URL(fileURLWithPath: "/"))
                },
                perform: { _ in (Data(), response) },
                decode: { _, _ -> String in "ok" }
            )
        }
        await #expect(throws: CancellationError.self) {
            _ = try await task.value
        }
        #expect(attempts.value == 0)
    }
}
