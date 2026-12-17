//
//  LLMHTTP.swift
//  SophonCore
//
//  HTTP plumbing shared by the provider clients and their error types: the
//  session and transport step every client runs, base-URL normalizing,
//  Retry-After parsing, the transient-error classification the retry loop
//  relies on, and the cancellation check that keeps a torn-down request out
//  of the error log.
//

import Foundation

/// HTTP helpers shared by the provider clients.
public enum LLMHTTP {
    private static let retryableURLErrorCodes: Set<Int> = [
        NSURLErrorTimedOut,
        NSURLErrorNetworkConnectionLost,
        NSURLErrorCannotConnectToHost,
        NSURLErrorCannotFindHost,
        NSURLErrorDNSLookupFailed,
        NSURLErrorNotConnectedToInternet,
        NSURLErrorResourceUnavailable,
        NSURLErrorRequestBodyStreamExhausted,
    ]

    /// RFC 9110 IMF-fixdate ("Wed, 21 Oct 2015 07:28:00 GMT"), the other form
    /// a `Retry-After` header may take.
    private static let httpDateStrategy = Date.ParseStrategy(
        // swiftlint:disable:next line_length
        format: "\(weekday: .abbreviated), \(day: .twoDigits) \(month: .abbreviated) \(year: .defaultDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits) \(timeZone: .specificName(.short))",
        locale: Locale(identifier: "en_US_POSIX"),
        timeZone: .gmt
    )

    // MARK: - Session and Transport

    /// The session a client owns: ephemeral, with the configured timeouts and
    /// no URL cache or cookie storage, since requests carry an API key and
    /// nothing in a response is worth keeping between calls.
    public static func makeSession(requestTimeout: TimeInterval, resourceTimeout: TimeInterval) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = requestTimeout
        configuration.timeoutIntervalForResource = resourceTimeout
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        return URLSession(configuration: configuration)
    }

    /// Runs `request` and hands back the body with its HTTP response.
    ///
    /// A cancelled request (a cancelled task or an invalidated session) logs
    /// at `.info` and throws `CancellationError`, so callers see one error
    /// type for a cancellation wherever it lands. Any other transport failure
    /// logs at `.error` with the `URLError` code and throws
    /// `requestFailed(error)`; a response that is not HTTP logs at `.error`
    /// and throws `invalidResponse()`. Runs on the caller's actor, so a
    /// `@MainActor` client can pass its own closures. Lines go under the
    /// `Core` category of `SophonLog`.
    public static func perform(
        _ request: URLRequest,
        session: URLSession,
        providerName: String,
        isolation: isolated (any Actor)? = #isolation,
        requestFailed: (any Error) -> any Error,
        invalidResponse: () -> any Error
    ) async throws -> (Data, HTTPURLResponse) {
        try await perform(
            request,
            session: session,
            providerName: providerName,
            category: .core,
            isolation: isolation,
            requestFailed: requestFailed,
            invalidResponse: invalidResponse
        )
    }

    /// `perform` with the lines written under the client's own category.
    package static func perform(
        _ request: URLRequest,
        session: URLSession,
        providerName: String,
        category: SophonLog.Category,
        isolation _: isolated (any Actor)? = #isolation,
        requestFailed: (any Error) -> any Error,
        invalidResponse: () -> any Error
    ) async throws -> (Data, HTTPURLResponse) {
        let data: Data
        let response: URLResponse
        let started = ContinuousClock.now
        SophonLog.debug(
            category,
            "\(providerName) \(request.httpMethod ?? "GET") start (\(request.httpBody?.count ?? 0) request bytes, timeout \(request.timeoutInterval)s)",
            private: request.url.map { endpointDescription($0.absoluteString) }
        )
        do {
            (data, response) = try await session.data(for: request, delegate: SameOriginRedirects())
        } catch {
            SophonLog.debug(category, "\(providerName) transport ended after \(elapsed(since: started))")
            if isCancellation(error) {
                SophonLog.info(category, "\(providerName) API request cancelled")
                throw CancellationError()
            }
            // The error's summary only (URLError domain and code): its full description carries the
            // failing URL with its query, which a custom base URL can use for a key.
            SophonLog.error(
                category,
                "\(providerName) API request failed (\(request.httpMethod ?? "GET"), \(request.httpBody?.count ?? 0) request bytes) [\(SophonLog.describe(error).summary)]"
            )
            throw requestFailed(error)
        }
        guard let httpResponse = response as? HTTPURLResponse else {
            SophonLog.error(category, "\(providerName) API answered with a non-HTTP response (\(type(of: response)), \(data.count) bytes)")
            throw invalidResponse()
        }
        SophonLog.debug(category, "\(providerName) HTTP \(httpResponse.statusCode) in \(elapsed(since: started)) (\(data.count) response bytes)")
        return (data, httpResponse)
    }

    private static func elapsed(since start: ContinuousClock.Instant) -> String {
        let duration = (ContinuousClock.now - start).components
        return String(format: "%.3fs", Double(duration.seconds) + Double(duration.attoseconds) / 1e18)
    }

    /// `baseURL` trimmed and ending in exactly one slash, so a path can be
    /// appended to it whatever the caller typed.
    public static func normalizedBaseURL(_ baseURL: String) -> String {
        var base = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") {
            base.removeLast()
        }
        return base + "/"
    }

    /// Whether `url` is something a request can go to: an http(s) scheme, a host and no credentials.
    public static func isUsableEndpoint(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else { return false }
        return url.host()?.isEmpty == false && url.user() == nil && url.password() == nil
    }

    /// Keep malformed URLs, user information, custom paths and queries out of errors.
    package static func endpointDescription(_ value: String) -> String {
        guard let url = URL(string: value), isUsableEndpoint(url), let scheme = url.scheme, let host = url.host() else { return "invalid URL" }
        return "\(scheme)://\(host)" + (url.port.map { ":\($0)" } ?? "")
    }

    /// Redirects may replay API keys and prompt bodies, including custom headers.
    package static func allowsRedirect(from source: URL, to destination: URL) -> Bool {
        guard isUsableEndpoint(source), isUsableEndpoint(destination),
              source.scheme?.lowercased() == destination.scheme?.lowercased(),
              source.host()?.lowercased() == destination.host()?.lowercased() else { return false }
        let defaultPort = source.scheme?.lowercased() == "https" ? 443 : 80
        return (source.port ?? defaultPort) == (destination.port ?? defaultPort)
    }

    // MARK: - Retry Classification

    /// Parse a `Retry-After` header, in delay-seconds or HTTP-date form, into a
    /// delay clamped to `0...cap`; nil when absent or unparseable. The date
    /// form is measured against the response's own `Date` header when it has
    /// one, so a device clock that runs ahead or behind does not skew the wait.
    public static func retryAfterSeconds(from response: HTTPURLResponse, cap: TimeInterval) -> TimeInterval? {
        guard let raw = response.value(forHTTPHeaderField: "Retry-After")?.trimmingCharacters(in: .whitespaces) else {
            return nil
        }
        if let seconds = TimeInterval(raw) {
            guard seconds >= 0 else { return nil }
            return min(seconds, cap)
        }
        guard let date = try? Date(raw, strategy: httpDateStrategy) else { return nil }
        let serverNow = response.value(forHTTPHeaderField: "Date").flatMap { try? Date($0, strategy: httpDateStrategy) }
        return min(max(0, date.timeIntervalSince(serverNow ?? Date())), cap)
    }

    /// HTTP statuses worth an automatic backoff retry: request timeout, too
    /// early, rate limited, and every server error except the two that state
    /// a permanent condition (501 Not Implemented, 505 HTTP Version Not
    /// Supported). Gateways in front of a provider answer with 520-529 when
    /// the origin is briefly unreachable.
    public static func isRetryableServerCode(_ code: Int) -> Bool {
        switch code {
        case 408, 425, 429: true
        case 501, 505: false
        case 500 ... 599: true
        default: false
        }
    }

    /// Recoverable transport failures (timeouts, lost connections, DNS) qualify
    /// for a retry; cancellations and TLS/policy failures do not.
    public static func isRetryableURLError(_ error: Error) -> Bool {
        let nsError = error as NSError
        guard nsError.domain == NSURLErrorDomain else { return false }
        return retryableURLErrorCodes.contains(nsError.code)
    }

    /// A cancellation is the caller's doing (a cancelled task, an invalidated
    /// session), never a transport failure: it is logged quietly and never retried.
    public static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        let nsError = error as NSError
        return nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled
    }

    // MARK: - Bodies

    /// The start of a response body as text, for a log line about a body that
    /// is not the provider's error shape. Decoding is lossy on purpose: the
    /// body may not be UTF-8 at all, and the cut can land inside a character.
    /// Not for a 401 or 403: a rejection may quote the key it was sent.
    public static func bodyPreview(_ data: Data, limit: Int = 300) -> String {
        // swiftlint:disable:next optional_data_string_conversion
        String(decoding: data.prefix(max(0, limit)), as: UTF8.self)
    }

    /// What a log line may say about an error body the parser did not
    /// recognize: its first bytes, or only its size when the status is a
    /// rejected credential.
    public static func unrecognizedBodyDetail(_ data: Data, status: Int) -> String {
        status == 401 || status == 403 ? "\(data.count) bytes, not shown for this status" : bodyPreview(data)
    }

    /// The encoder every request body goes through. Keys are sorted:
    /// `JSONEncoder` keeps no key order otherwise, not even a struct's
    /// declaration order, so the same request would encode to different bytes
    /// from one launch to the next, and a schema spelled out in the prompt
    /// would change the prompt itself (defeating provider-side prompt caching).
    package static func makeBodyEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    /// The top-level `model` field of a JSON request body: the model the
    /// request asked for, which is not always the stored selection (a feature
    /// can pin its own). Parses the whole body, which can run to megabytes of
    /// base64, so it runs off the caller's executor and callers read it only
    /// when an error makes the answer matter. A prefix scan is no shortcut:
    /// the encoder does not put `model` first.
    @concurrent
    public static func modelID(inRequestBody body: Data?) async -> String? {
        guard let body else { return nil }
        return (try? JSONDecoder().decode(RequestedModel.self, from: body))?.model
    }

    private struct RequestedModel: Decodable {
        let model: String
    }

    // MARK: - Responses

    /// `type` decoded from a provider's body. On failure the error line names
    /// `subject` ("the Gemini response"), the HTTP status when given, the
    /// body's size, and the decoding error's kind and path, omitting details
    /// that can quote the payload. Then `failure()` is thrown.
    package static func decodeBody<T: Decodable>(
        _ type: T.Type,
        from data: Data,
        describing subject: String,
        status: Int? = nil,
        category: SophonLog.Category,
        failure: () -> any Error
    ) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            let size = status.map { "HTTP \($0), \(data.count) bytes" } ?? "\(data.count) bytes"
            SophonLog.error(
                category,
                "Failed to decode \(subject) (\(size)): \(LLMJSONExtractor.decodingErrorSummary(error))"
            )
            LLMDiagnostic.debugError(category, "Unexpected body for \(subject)", status: status ?? 0, message: nil, body: data)
            throw failure()
        }
    }

    /// The request ID a provider sent back in a header: `request-id` on
    /// Claude, `x-request-id` on OpenAI and most OpenAI-compatible endpoints.
    package static func requestID(in response: HTTPURLResponse) -> String? {
        for field in ["request-id", "x-request-id"] {
            if let value = response.value(forHTTPHeaderField: field)?.trimmingCharacters(in: .whitespaces), !value.isEmpty {
                return value
            }
        }
        return nil
    }
}

private final class SameOriginRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_: URLSession, task: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? {
        guard let source = task.originalRequest?.url, let destination = request.url,
              LLMHTTP.allowsRedirect(from: source, to: destination) else { return nil }
        return request
    }
}
