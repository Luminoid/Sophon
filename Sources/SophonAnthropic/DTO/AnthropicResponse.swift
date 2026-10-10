//
//  AnthropicResponse.swift
//  SophonAnthropic
//
//  Decodable models for the Messages API response.
//

import Foundation

struct AnthropicResponse: Decodable {
    let content: [AnthropicResponseBlock]?
    /// "end_turn", "stop_sequence", "max_tokens", "model_context_window_exceeded",
    /// "refusal", "tool_use", "pause_turn".
    let stopReason: String?
    /// Present with a refusal: which safeguard declined the request.
    let stopDetails: AnthropicStopDetails?

    private enum CodingKeys: String, CodingKey {
        case content
        case stopReason = "stop_reason"
        case stopDetails = "stop_details"
    }

    /// All text blocks joined; thinking blocks are skipped.
    var extractedText: String? {
        let text = (content ?? []).filter { $0.type == "text" }.compactMap(\.text).joined()
        return text.isEmpty ? nil : text
    }

    var isRefusal: Bool { stopReason == "refusal" }

    /// Cut off by the output-token limit or by the context window.
    var isTruncated: Bool { Self.truncatedStopReasons.contains(stopReason ?? "") }

    /// A stop reason that is neither a normal end, a refusal, nor a
    /// truncation ("pause_turn", "tool_use", one added after this was
    /// written): the turn is not finished, and its text is not a complete answer.
    var unexpectedStopReason: String? {
        guard let stopReason, !stopReason.isEmpty,
              !Self.completedStopReasons.contains(stopReason),
              !Self.truncatedStopReasons.contains(stopReason),
              !isRefusal else { return nil }
        return stopReason
    }

    private static let completedStopReasons: Set<String> = ["end_turn", "stop_sequence"]
    private static let truncatedStopReasons: Set<String> = ["max_tokens", "model_context_window_exceeded"]
}

struct AnthropicResponseBlock: Decodable {
    let type: String?
    let text: String?
}

struct AnthropicStopDetails: Decodable {
    let category: String?
    /// Why the safeguard declined, in the API's words (log-only, private).
    let explanation: String?
}

/// The part of a Messages response the log lines read: the token counts.
/// Thinking is billed as output, so `output_tokens` includes it.
struct AnthropicResponseMetadata: Decodable {
    let usage: AnthropicUsage?
}

/// A Messages response's `usage` object.
struct AnthropicUsage: Decodable {
    let inputTokens: Int?
    let outputTokens: Int?

    private enum CodingKeys: String, CodingKey {
        case inputTokens = "input_tokens"
        case outputTokens = "output_tokens"
    }
}
