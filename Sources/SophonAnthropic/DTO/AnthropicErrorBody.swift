//
//  AnthropicErrorBody.swift
//  SophonAnthropic
//
//  Decoding of the Messages API error envelope and the body heuristics the
//  status mapping needs: a 404 that names the model, which model it names,
//  and a billing problem.
//

import Foundation

/// `{"type": "error", "error": {"type": "not_found_error", "message": "..."}}`
struct AnthropicErrorBody: Decodable {
    let error: AnthropicErrorPayload?

    static func parse(_ data: Data) -> AnthropicErrorPayload? {
        (try? JSONDecoder().decode(Self.self, from: data))?.error
    }
}

struct AnthropicErrorPayload: Decodable {
    let type: String?
    let message: String?

    /// A 404 whose message names the model ("model: claude-x"), as opposed to
    /// a wrong base URL. Only `not_found_error` qualifies: a 400
    /// `invalid_request_error` that mentions the model ("temperature is not
    /// supported by this model") is a request problem, not a retired model.
    var indicatesUnknownModel: Bool {
        guard type == "not_found_error" else { return false }
        return (message ?? "").lowercased().contains("model")
    }

    /// A billing problem: `billing_error` (HTTP 402), or the 400
    /// `invalid_request_error` the API answers an empty credit balance with.
    var indicatesInsufficientCredit: Bool {
        if type == "billing_error" { return true }
        let lowered = (message ?? "").lowercased()
        return lowered.contains("credit balance") || lowered.contains("billing")
    }

    /// The model ID the message names ("model: claude-x"), which is the one
    /// the request asked for; nil when it names none. The fallback for callers
    /// that cannot say which model they requested.
    var namedModelID: String? {
        message?.firstMatch(of: /model:\s*([A-Za-z0-9][A-Za-z0-9._:-]*)/).map { String($0.1) }
    }
}
