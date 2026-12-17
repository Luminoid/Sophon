//
//  LLMRetryLoop.swift
//  SophonCore
//
//  The policy-driven send loop shared by every provider client: per-attempt
//  request variants, transient-error backoff with the server's wait (the
//  error's `detail.retryAfter`, else the `Retry-After` header; a wait the
//  policy will not take ends the call instead), and a one-shot
//  swap to the fallback model when the provider reports the selected model as
//  retired. Runs on the caller's actor (`isolation`), so a `@MainActor` client
//  can hand in its non-Sendable closures unchanged.
//

import Foundation

/// The send loop every client runs a request through.
public enum LLMRetryLoop {
    /// Drive `buildRequest` → `perform` → `decode` under `policy`.
    ///
    /// `buildRequest` is invoked once per attempt with the variant (image size +
    /// model ID) the loop wants for that attempt. Errors that conform to
    /// `LLMClientError` are classified for retry; any other error propagates as
    /// is, without retry. The persisted reset of a retired model selection is
    /// the provider's job (inside `decode`), which is why it happens under every
    /// policy while the in-call fallback retry is policy-gated.
    ///
    /// A cancelled task always leaves as `CancellationError`, whichever step it
    /// was in: before an attempt, during the request (the clients throw it from
    /// their transport step), while an error was being classified, or during
    /// the backoff wait.
    ///
    /// Pass `canDownscaleImages: false` when `buildRequest` cannot act on
    /// `useCompressedImages` (pre-encoded parts): an oversized-request error
    /// then fails immediately instead of re-sending the identical body.
    ///
    /// A success writes one `.notice` line to `SophonLog`; a failure writes one
    /// `.error` summary (error kind, HTTP status, attempts, elapsed time,
    /// request size) before it is thrown. Lines go under the `Core` category.
    /// This overload has no catalog, so public messages label both model IDs
    /// `custom`. Private debug details can include the ID used for each attempt.
    public static func run<R>(
        providerName: String,
        label: String,
        policy: LLMRetryPolicy,
        initialModelID: String,
        fallbackModelID: String,
        canDownscaleImages: Bool = true,
        isolation: isolated (any Actor)? = #isolation,
        buildRequest: (LLMRequestVariant) async throws -> URLRequest,
        perform: (URLRequest) async throws -> (Data, HTTPURLResponse),
        decode: (Data, HTTPURLResponse) throws -> R
    ) async throws -> R {
        try await run(
            providerName: providerName,
            label: label,
            policy: policy,
            initialModelID: initialModelID,
            fallbackModelID: fallbackModelID,
            canDownscaleImages: canDownscaleImages,
            category: .core,
            isolation: isolation,
            logModelID: { _ in "custom" },
            buildRequest: buildRequest,
            perform: perform,
            decode: decode
        )
    }

    /// `run` for a client that names a failing model from the request it
    /// sent: when a response's status is in `requestedModelOnStatuses`, the
    /// `model` field of the body that went out is read (off the caller's
    /// executor, since a body can run to megabytes of base64) and handed to
    /// `decode`; on every other status `decode` gets nil.
    package static func run<R>(
        providerName: String,
        label: String,
        policy: LLMRetryPolicy,
        initialModelID: String,
        fallbackModelID: String,
        canDownscaleImages: Bool = true,
        category: SophonLog.Category,
        isolation: isolated (any Actor)? = #isolation,
        logModelID: (String) -> String = LLMDiagnostic.token,
        metadata: (Data, HTTPURLResponse) -> LLMResponseMetadata,
        requestedModelOnStatuses: Set<Int>,
        buildRequest: (LLMRequestVariant) async throws -> URLRequest,
        perform: (URLRequest) async throws -> (Data, HTTPURLResponse),
        decode: (Data, HTTPURLResponse, _ requestedModelID: String?) throws -> R
    ) async throws -> R {
        // The model the answered request named: a feature can pin its own, so
        // it is read from what was sent, not from the stored selection.
        var requestedModelID: String?
        return try await run(
            providerName: providerName,
            label: label,
            policy: policy,
            initialModelID: initialModelID,
            fallbackModelID: fallbackModelID,
            canDownscaleImages: canDownscaleImages,
            category: category,
            isolation: isolation,
            logModelID: logModelID,
            metadata: metadata,
            buildRequest: buildRequest,
            perform: { request in
                let (data, response) = try await perform(request)
                try Task.checkCancellation()
                requestedModelID = requestedModelOnStatuses.contains(response.statusCode)
                    ? await LLMHTTP.modelID(inRequestBody: request.httpBody)
                    : nil
                return (data, response)
            },
            decode: { data, response in
                try decode(data, response, requestedModelID)
            }
        )
    }

    /// `run` with the lines written under the client's own category, and
    /// `metadata` reading the request ID and token usage out of a response
    /// for the success and failure lines. It runs only when a line needs it.
    package static func run<R>(
        providerName: String,
        label: String,
        policy: LLMRetryPolicy,
        initialModelID: String,
        fallbackModelID: String,
        canDownscaleImages: Bool = true,
        category: SophonLog.Category,
        isolation _: isolated (any Actor)? = #isolation,
        logModelID: (String) -> String = LLMDiagnostic.token,
        metadata: (Data, HTTPURLResponse) -> LLMResponseMetadata = { _, response in LLMResponseMetadata(requestID: LLMHTTP.requestID(in: response)) },
        buildRequest: (LLMRequestVariant) async throws -> URLRequest,
        perform: (URLRequest) async throws -> (Data, HTTPURLResponse),
        decode: (Data, HTTPURLResponse) throws -> R
    ) async throws -> R {
        var compressImages = false
        var modelID = initialModelID
        var triedFallbackModel = false
        var transientRetries = 0
        var attempts = 0
        let started = ContinuousClock.now
        let call = "\(providerName) \(label)"

        while true {
            try Task.checkCancellation()
            attempts += 1
            let attemptStarted = ContinuousClock.now
            var requestBytes: Int?
            var lastExchange: (data: Data, response: HTTPURLResponse, request: URLRequest)?
            // The one failure line per call, written just before the error leaves the loop.
            func logFailure(_ error: any Error) {
                let exchange = lastExchange
                let summary = FailureSummary(
                    error: error,
                    modelID: logModelID(modelID),
                    attempts: attempts,
                    elapsed: elapsed(since: started),
                    requestBytes: requestBytes,
                    status: exchange?.response.statusCode,
                    metadata: exchange.map { response in
                        LLMDiagnostic.withRequest(response.request) { metadata(response.data, response.response).logSuffix }
                    } ?? ""
                )
                // Summary only: a wrapped transport error's full description carries the failing URL
                // with its query, and provider messages can quote user input.
                SophonLog.error(category, "\(call): \(summary.text) [\(SophonLog.describe(error).summary)]")
            }

            do {
                let variant = LLMRequestVariant(useCompressedImages: compressImages, modelID: modelID)
                let request = try await buildRequest(variant)
                try Task.checkCancellation()
                requestBytes = request.httpBody?.count ?? 0
                if SophonLog.isLogging(.debug) {
                    LLMDiagnostic.debugModel(category, "\(call): model selected for attempt \(attempts)", id: modelID, request: request)
                }
                let (data, response) = try await perform(request)
                // A transport can still return a response after cancellation.
                // Decoding a retired-model error would change the saved selection.
                try Task.checkCancellation()
                lastExchange = (data, response, request)
                let result = try LLMDiagnostic.withRequest(request) { try decode(data, response) }
                try Task.checkCancellation()
                // The one happy-path line per call; failures are summarized before they leave.
                if SophonLog.isLogging(.notice) {
                    let retries = attempts > 1 ? " after \(attempts) attempts; final attempt took \(elapsed(since: attemptStarted))" : ""
                    let details = LLMDiagnostic.withRequest(request) { metadata(data, response).logSuffix }
                    SophonLog.notice(category, "\(call): \(logModelID(modelID)) succeeded in \(elapsed(since: started)) (HTTP \(response.statusCode))\(retries)\(details)")
                }
                return result
            } catch let error as any LLMClientError {
                // A cancelled call has nothing to recover: report the cancellation, not
                // whatever the provider answered while the task was being torn down.
                try Task.checkCancellation()

                // Retired model: retry once against the configured fallback model.
                if policy.retriesWithFallbackModelWhenRetired, error.isModelRetired, !triedFallbackModel,
                   fallbackModelID != modelID {
                    triedFallbackModel = true
                    SophonLog.notice(category, "\(call): \(logModelID(modelID)) is retired; retrying with fallback model \(logModelID(fallbackModelID))")
                    modelID = fallbackModelID
                    continue
                }

                // Transient (429 / 5xx / timeout / too large): exponential backoff, bounded retries.
                if error.isRetryable, transientRetries < policy.maxRetries {
                    let downscales = policy.downscalesImagesOnRetry && canDownscaleImages
                        && error.shouldCompressImagesOnRetry && !compressImages
                    // A 413 is only worth re-sending with smaller images; an
                    // identical body would just fail again.
                    if error.retriesOnlyWithSmallerImages, !downscales {
                        logFailure(error)
                        throw error
                    }
                    if error.retriesOnlyWithSmallerImages {
                        transientRetries += 1
                        compressImages = true
                        SophonLog.info(category, "\(call): request too large, retry \(transientRetries)/\(policy.maxRetries) with smaller images")
                        continue
                    }
                    // The wait the error carries (a provider's body hint, such as Gemini's
                    // `RetryInfo`, on any status), else the response's own header.
                    let retryAfter = error.detail?.retryAfter
                        ?? lastExchange.flatMap { LLMHTTP.retryAfterSeconds(from: $0.response, cap: LLMRetryPolicy.delayCeiling) }
                    // The server named a time the policy will not wait for; a retry before it is refused again.
                    if policy.stops(forServerDelay: retryAfter) {
                        let asked = String(format: "%.0f", retryAfter ?? 0)
                        SophonLog.notice(
                            category,
                            "\(call): the server asks for \(asked)s, more than the \(String(format: "%.0f", policy.maxDelay))s this policy waits; not retrying"
                        )
                        logFailure(error)
                        throw error
                    }
                    transientRetries += 1
                    if downscales {
                        compressImages = true
                    }
                    // The policy keeps its own delays in range; the clamp also covers a policy
                    // type that computes the wait differently.
                    let delay = min(max(0, policy.backoffDelay(retry: transientRetries, retryAfter: retryAfter)), LLMRetryPolicy.delayCeiling)
                    let timing = "attempt \(attempts) took \(elapsed(since: attemptStarted))"
                    SophonLog.info(category, "\(call): transient error, retry \(transientRetries)/\(policy.maxRetries) in \(String(format: "%.1f", delay))s (\(timing))")
                    try await Task.sleep(for: .seconds(delay))
                    continue
                }

                logFailure(error)
                throw error
            } catch {
                // Not a provider error: a cancellation, or a failure in the caller's own
                // closures (a request body that would not encode, an app's builder).
                if Task.isCancelled || LLMHTTP.isCancellation(error) { throw CancellationError() }
                logFailure(error)
                throw error
            }
        }
    }

    /// "1.23s" since `start`, for log lines.
    private static func elapsed(since start: ContinuousClock.Instant) -> String {
        let duration = ContinuousClock.now - start
        let seconds = Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
        return String(format: "%.2fs", seconds)
    }
}

/// The public text of a failed call's summary line: model, attempts, elapsed
/// time, error kind, HTTP status, request size, and what the response said
/// about itself. The underlying error may contain private text and is omitted.
private struct FailureSummary {
    let error: any Error
    let modelID: String
    let attempts: Int
    let elapsed: String
    let requestBytes: Int?
    let status: Int?
    let metadata: String

    var text: String {
        let clientError = error as? any LLMClientError
        var kind = clientError.map { "\($0.kind)" } ?? "unclassified error"
        if let reason = clientError?.invalidResponseReason {
            kind += "/\(reason.rawValue)"
        }
        var parts = [status.map { "HTTP \($0)" } ?? "no response"]
        parts.append(requestBytes.map { "\($0) request bytes" } ?? "request not built")
        if let retryAfter = clientError?.detail?.retryAfter {
            parts.append("server asked to wait \(String(format: "%.0f", retryAfter))s")
        }
        let attemptText = attempts == 1 ? "1 attempt" : "\(attempts) attempts"
        return "\(modelID) failed after \(attemptText) in \(elapsed): \(kind) (\(parts.joined(separator: ", ")))\(metadata)"
    }
}
