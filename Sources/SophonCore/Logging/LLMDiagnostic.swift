//
//  LLMDiagnostic.swift
//  SophonCore
//

import Foundation

/// The public summary and private debug excerpt have different audiences.
/// Never pass request bodies, headers or unfiltered response envelopes as text.
package enum LLMDiagnostic {
    /// Short machine identifiers only. Do not use with model output or user input.
    package static func token(_ value: String) -> String {
        guard value.utf8.count <= 128, LLMModelID.isSafeForSelection(value) else { return "redacted" }
        if let request = currentRequest, echoesHeader(value, in: request) { return "redacted" }
        return value
    }

    package static func allSafe(_ tokens: String?...) -> Bool {
        tokens.allSatisfy { value in value.map(token) == value }
    }

    /// During synchronous decoding, compare possible excerpts with this
    /// request's credentials and input. No global history of requests.
    @TaskLocal private static var currentRequest: URLRequest?

    package static func withRequest<T>(_ request: URLRequest, _ decode: () throws -> T) rethrows -> T {
        try $currentRequest.withValue(request, operation: decode)
    }

    /// Prefer the parsed error. An unrecognized JSON envelope can contain
    /// prompts, media or thinking blocks, so preview only plain text or HTML.
    package static func debugError(_ category: SophonLog.Category, _ summary: String, status: Int, message: String?, body: Data? = nil) {
        guard SophonLog.isLogging(.debug), status != 401, status != 403, status != 407 else { return }
        if let message, !message.isEmpty {
            debugText(category, summary, message)
        } else if let body {
            let preview = LLMHTTP.bodyPreview(body, limit: 2048).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let first = preview.first, !"{[\"".contains(first), !preview.contains("\u{FFFD}"), !preview.contains("\0") else { return }
            debugText(category, summary, preview)
        }
    }

    /// The only text accepted here is a provider error, a refusal, or the
    /// visible portion of an unsuccessful response. Bound UTF-8 bytes, even
    /// when the first character consists of thousands of combining scalars.
    package static func debugText(_ category: SophonLog.Category, _ summary: String, _ text: String?) {
        guard SophonLog.isLogging(.debug), let text, !text.isEmpty else { return }
        // Screen beyond the cut so credentials spanning the boundary are caught.
        let sample = prefix(text, bytes: 2048)
        guard !isSensitive(sample), !echoesRequest(sample) else { return }
        let limit = 512
        let preview = sample.utf8.count <= limit ? sample : prefix(sample, bytes: limit - "…".utf8.count) + "…"
        SophonLog.debug(category, summary, private: preview)
    }

    /// Drop up to three bytes of an incomplete final UTF-8 scalar.
    private static func prefix(_ text: String, bytes: Int) -> String {
        let prefix = text.utf8.prefix(bytes)
        for count in 0 ... 3 {
            if let result = String(bytes: prefix.dropLast(count), encoding: .utf8) { return result }
        }
        return ""
    }

    /// Only catalog IDs go into public lines. An accepted custom ID can
    /// still identify a private deployment.
    static func debugModel(_ category: SophonLog.Category, _ summary: String, id: String, request: URLRequest) {
        guard LLMModelID.isSafeForSelection(id), !isSensitive(id), !echoesHeader(id, in: request) else { return }
        SophonLog.debug(category, summary, private: id)
    }

    private static func isSensitive(_ text: String) -> Bool {
        let lower = text.lowercased()
        let markers = [
            "authorization", "bearer ", "api key", "api_key", "api-key", "apikey", "access_token", "password", "secretkey", "private-key", "private key",
            "sk-", "gsk_", "aiza", "ghp_", "github_pat_", "akia", "eyj", "xoxb-", "xoxp-", "?key=", "&key=", "token=",
            "base64", "data:image", "inline_data", "inlinedata", "image_url", "reasoning_content", "thoughtsignature", "thought_signature",
            "<think", "<reasoning", "\"thinking\"", "\"thought\"", "\"reasoning\"", "\"messages\"", "\"prompt\"", "\"instructions\"",
        ]
        return markers.contains(where: lower.contains) || text.contains(/[A-Za-z0-9+\/_=-]{80,}/)
    }

    private static func echoesHeader(_ text: String, in request: URLRequest) -> Bool {
        // Custom gateways can rename the auth header and change its prefix.
        guard let headers = request.allHTTPHeaderFields else { return false }
        for value in headers.values {
            guard !value.isEmpty else { continue }
            if text.contains(value) { return true }
            if let last = value.split(separator: " ").last, text.contains(last) { return true }
        }
        return false
    }

    private static func echoesRequest(_ text: String) -> Bool {
        guard let request = currentRequest else { return false }
        if echoesHeader(text, in: request) || request.httpBodyStream != nil { return true }
        guard let body = request.httpBody, !body.isEmpty else { return false }
        // Fail closed for opaque or large bodies. Never parse megabytes of
        // image data on the caller's executor to produce a debug line.
        guard body.count <= 256 * 1024, let object = try? JSONSerialization.jsonObject(with: body) else { return true }
        return echoesInput(text, in: object)
    }

    private static func echoesInput(_ text: String, in object: Any) -> Bool {
        if let values = object as? [Any] {
            return values.contains { echoesInput(text, in: $0) }
        }
        guard let fields = object as? [String: Any] else { return false }
        for (key, value) in fields {
            if let input = value as? String {
                switch key {
                case "content", "text", "input", "prompt", "system", "instructions", "reasoning_content", "data":
                    guard !input.isEmpty else { continue }
                    if text.contains(input) || input.contains(text) { return true }
                default: continue
                }
            } else if echoesInput(text, in: value) {
                return true
            }
        }
        return false
    }
}
