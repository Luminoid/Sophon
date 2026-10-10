//
//  GeminiResponse.swift
//  SophonGemini
//
//  Codable models for the Gemini REST API response body, including block-reason
//  and truncation surfacing.
//

import Foundation

/// The body of a `generateContent` response.
public struct GeminiResponse: Decodable, Sendable {
    public let candidates: [GeminiCandidate]?
    public let promptFeedback: GeminiPromptFeedback?
    public let error: GeminiAPIError?

    public struct GeminiCandidate: Decodable, Sendable {
        public let content: GeminiResponseContent?
        /// "STOP", "MAX_TOKENS", "SAFETY", "RECITATION", etc. Absent on older/partial responses.
        public let finishReason: String?
    }

    public struct GeminiResponseContent: Decodable, Sendable {
        public let parts: [GeminiResponsePart]?
    }

    public struct GeminiResponsePart: Decodable, Sendable {
        public let text: String?
        /// True on "thought summary" parts thinking models can emit; excluded
        /// from `extractedText`.
        public let thought: Bool?
    }

    /// Present when Gemini blocks the prompt itself (before generating any candidate).
    public struct GeminiPromptFeedback: Decodable, Sendable {
        public let blockReason: String?
    }

    /// The `error` object of a failed call.
    public struct GeminiAPIError: Decodable, Sendable {
        public let message: String?
        public let code: Int?
        /// The canonical status name: "INVALID_ARGUMENT", "RESOURCE_EXHAUSTED", ...
        public let status: String?
        public let details: [GeminiAPIErrorDetail]?

        /// A wrong or expired key arrives as HTTP 400 with the reason
        /// `API_KEY_INVALID`, not as a 401.
        public var indicatesInvalidAPIKey: Bool {
            (details ?? []).contains { $0.reason == "API_KEY_INVALID" }
        }

        /// How long the API asks the caller to wait before retrying, from a
        /// `google.rpc.RetryInfo` detail ("37s", "1.5s"); nil when it names none.
        public var retryDelaySeconds: Double? {
            for detail in details ?? [] {
                guard let raw = detail.retryDelay, raw.hasSuffix("s"),
                      let seconds = Double(raw.dropLast()), seconds.isFinite, seconds >= 0 else { continue }
                return seconds
            }
            return nil
        }

        /// The ID of a per-day quota a `google.rpc.QuotaFailure` detail
        /// reports as exhausted ("GenerateRequestsPerDayPerProjectPerModel-FreeTier"),
        /// or nil when no violation is a daily one. A daily violation wins
        /// over a per-minute one listed beside it: the minute's window
        /// reopens first, and the day's cap still refuses the retry.
        public var exhaustedDailyQuotaID: String? {
            (details ?? []).flatMap { $0.violations ?? [] }.first(where: \.isDaily)?.quotaId
        }
    }

    /// One entry of an error's `details`: `google.rpc.ErrorInfo` carries a
    /// `reason`, `google.rpc.RetryInfo` a `retryDelay`, and
    /// `google.rpc.QuotaFailure` the exceeded quotas in `violations`.
    public struct GeminiAPIErrorDetail: Decodable, Sendable {
        public let reason: String?
        public let retryDelay: String?
        /// The quotas a `QuotaFailure` names; nil on the other details. Read
        /// leniently: an entry that is not an object is skipped and a value
        /// that is not a list reads as nil, so an unexpected shape never costs
        /// the rest of the error.
        public let violations: [GeminiQuotaViolation]?
    }

    /// One quota a `google.rpc.QuotaFailure` reports as exceeded. Every field
    /// is read leniently: nil when absent or of another type.
    public struct GeminiQuotaViolation: Decodable, Sendable, Hashable {
        /// Which quota ran out: "GenerateRequestsPerDayPerProjectPerModel-FreeTier"
        /// (the free tier's daily cap), "GenerateRequestsPerMinutePerProjectPerModel-FreeTier", ...
        public let quotaId: String?
        /// The metric the quota counts ("generativelanguage.googleapis.com/generate_content_free_tier_requests").
        public let quotaMetric: String?
        /// The limit as the API spells it ("50"; a JSON number is read as its digits).
        public let quotaValue: String?

        /// Whether the quota is a daily one: "PerDay" in its ID, in any case.
        public var isDaily: Bool {
            quotaId?.range(of: "PerDay", options: .caseInsensitive) != nil
        }
    }

    /// Extract the text content from the first candidate, joining all of its
    /// non-thought parts: long responses can legitimately arrive split across
    /// several parts, and reading only the first would silently drop the rest.
    public var extractedText: String? {
        guard let parts = candidates?.first?.content?.parts else { return nil }
        let text = parts.filter { $0.thought != true }.compactMap(\.text).joined()
        return text.isEmpty ? nil : text
    }

    /// The reason the first candidate stopped, as the API names it.
    public var finishReason: String? {
        candidates?.first?.finishReason
    }

    /// A block reason if the prompt or first candidate was refused, else nil.
    public var blockReason: String? {
        if let promptBlock = promptFeedback?.blockReason, !promptBlock.isEmpty {
            return promptBlock
        }
        if let finish = finishReason, Self.blockingFinishReasons.contains(finish) {
            return finish
        }
        return nil
    }

    /// True when the first candidate was cut off by the output-token limit.
    public var isTruncated: Bool {
        finishReason == Self.truncatedFinishReason
    }

    /// A finish reason that is neither a normal stop, a block, nor a
    /// truncation ("OTHER", "MALFORMED_RESPONSE", "UNEXPECTED_TOOL_CALL", a
    /// reason added after this was written): the candidate ended early, and
    /// whatever text it carries is not a complete answer.
    public var unexpectedFinishReason: String? {
        guard let finish = finishReason, !finish.isEmpty,
              !Self.completedFinishReasons.contains(finish),
              !Self.blockingFinishReasons.contains(finish),
              finish != Self.truncatedFinishReason else { return nil }
        return finish
    }

    private static let completedFinishReasons: Set<String> = ["STOP", "FINISH_REASON_UNSPECIFIED"]
    private static let truncatedFinishReason = "MAX_TOKENS"
    /// Every reason the API documents for content it refused or filtered.
    private static let blockingFinishReasons: Set<String> = [
        "SAFETY", "RECITATION", "LANGUAGE", "BLOCKLIST", "PROHIBITED_CONTENT", "SPII",
        "IMAGE_SAFETY", "IMAGE_PROHIBITED_CONTENT", "IMAGE_RECITATION", "ESCALATION", "PUP_LIMITED_DISABLED",
    ]
}

// MARK: - Lenient Quota Decoding

extension GeminiResponse.GeminiAPIErrorDetail {
    private enum CodingKeys: String, CodingKey {
        case reason, retryDelay, violations
    }

    /// A list entry that decodes to nil instead of failing the list.
    private struct LenientViolation: Decodable {
        let violation: GeminiResponse.GeminiQuotaViolation?

        init(from decoder: any Decoder) throws {
            violation = try? GeminiResponse.GeminiQuotaViolation(from: decoder)
        }
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        reason = try container.decodeIfPresent(String.self, forKey: .reason)
        retryDelay = try container.decodeIfPresent(String.self, forKey: .retryDelay)
        violations = (try? container.decodeIfPresent([LenientViolation].self, forKey: .violations))?.compactMap(\.violation)
    }
}

extension GeminiResponse.GeminiQuotaViolation {
    private enum CodingKeys: String, CodingKey {
        case quotaId, quotaMetric, quotaValue
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        quotaId = try? container.decodeIfPresent(String.self, forKey: .quotaId)
        quotaMetric = try? container.decodeIfPresent(String.self, forKey: .quotaMetric)
        quotaValue = (try? container.decodeIfPresent(String.self, forKey: .quotaValue))
            ?? (try? container.decodeIfPresent(Int64.self, forKey: .quotaValue)).map { String($0) }
    }
}

/// The parts of a `generateContent` body the log lines read: the response
/// ID and the token counts.
struct GeminiResponseMetadata: Decodable {
    let responseId: String?
    let usageMetadata: Usage?

    struct Usage: Decodable {
        let promptTokenCount: Int?
        let candidatesTokenCount: Int?
        /// Thinking tokens, billed as output and counted against `maxOutputTokens`.
        let thoughtsTokenCount: Int?
    }
}
