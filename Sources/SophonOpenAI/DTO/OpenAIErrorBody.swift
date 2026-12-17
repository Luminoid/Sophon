//
//  OpenAIErrorBody.swift
//  SophonOpenAI
//
//  Lenient decoding of error bodies across OpenAI-compatible providers, which
//  agree on the idea (`message`, `type`, `code`) but not on the shape: most
//  wrap it in `error`, some send it flat, Mistral answers with `detail`, a
//  few put a plain string under `error`, and `code` is a string on some
//  providers and a number on others. The heuristics the status mapping needs
//  live here too.
//

import Foundation
import SophonCore

/// What an error body says, whatever shape it arrived in.
struct OpenAIErrorPayload: Decodable {
    let message: String?
    let type: String?
    let code: String?

    init(message: String?, type: String? = nil, code: String? = nil) {
        self.message = message
        self.type = type
        self.code = code
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // One field in an unexpected type must not cost the other two.
        message = (try? container.decodeIfPresent(String.self, forKey: .message)) ?? nil
        type = (try? container.decodeIfPresent(String.self, forKey: .type)) ?? nil
        if let string = try? container.decodeIfPresent(String.self, forKey: .code) {
            code = string
        } else if let number = try? container.decodeIfPresent(Int.self, forKey: .code) {
            code = String(number)
        } else {
            code = nil
        }
    }

    private enum CodingKeys: String, CodingKey {
        case message, type, code
    }

    private var markers: [String] {
        [code, type].compactMap { $0?.lowercased() }
    }

    private var loweredMessage: String {
        (message ?? "").lowercased()
    }

    /// Volcengine Ark reports both account restrictions and unknown IDs as
    /// HTTP 404. Neither tells us that a model has been retired.
    enum ModelAccessIssue {
        case activationRequired
        case endpointRequired
        case checkAccess
    }

    var modelAccessIssue: ModelAccessIssue? {
        for marker in markers {
            switch marker {
            case "modelnotopen": return .activationRequired
            case "invalidendpointormodel.modelidaccessdisabled": return .endpointRequired
            case "invalidendpointormodel.notfound": return .checkAccess
            default: continue
            }
        }
        // Some proxies strip the code but preserve Ark's wording.
        let text = loweredMessage
        if text.contains("model or endpoint"), text.contains("do not have access") { return .checkAccess }
        if text.contains("模型或者推理接入点"), text.contains("无权访问") { return .checkAccess }
        return nil
    }

    /// Codes and types providers use for an unknown or withdrawn model
    /// (OpenAI, Groq, Mistral, Zhipu, Alibaba).
    private static let unknownModelMarkers: Set<String> = [
        "model_not_found", "modelnotfound", "invalid_model", "model_decommissioned", "1211",
    ]

    /// Wordings that are about the model by themselves, for the providers
    /// that only say so in prose (OpenRouter, Moonshot, Zhipu). No bare "not
    /// found": a gateway's "endpoint not found" must not reset the user's
    /// selection, and OpenRouter's "No endpoints found matching your data
    /// policy" is an account setting, not a missing model.
    private static let unknownModelPhrases = [
        "model not found", "no such model", "invalid model", "unknown model", "not a valid model", "not found the model", "no endpoints found for", "模型不存在",
    ]

    var indicatesUnknownModel: Bool {
        guard modelAccessIssue == nil else { return false }
        if markers.contains(where: Self.unknownModelMarkers.contains) { return true }
        let lowered = loweredMessage
        if Self.unknownModelPhrases.contains(where: lowered.contains) { return true }
        // "model", then the verdict within a few words: "The model `x` does not
        // exist", "Model Not Exist", "The model or endpoint x does not exist".
        // The order and the distance keep out a request problem that merely
        // mentions the model ("Tool 'lookup' does not exist for this model").
        return lowered.contains(/model\W+(?:\S+\W+){0,3}?(?:does not exist|doesn't exist|not exist|has been decommissioned|is no longer (?:available|supported))/)
    }

    /// The model ID the message quotes ("The model `gpt-x` does not exist"),
    /// which is the one the request asked for; nil when it quotes none. The
    /// fallback for callers that cannot say which model they requested.
    var quotedModelID: String? {
        message?.firstMatch(of: /[`'"]([A-Za-z0-9][A-Za-z0-9._:\/-]*)[`'"]/).map { String($0.1) }
    }

    /// Matched as substrings of the lowercased code and type. From the
    /// providers' documented error shapes: Moonshot's 429
    /// `exceeded_current_quota_error`, Volcengine Ark's 403
    /// `AccountOverdueError`, DashScope's 400 `Arrearage`.
    private static let quotaMarkers = [
        "insufficient_quota", "insufficient_credits", "insufficient_balance", "billing",
        "credit_balance_exhausted", "spend_limit_exceeded", "usage_limit_exceeded", "freetieronly",
        "exceeded_current_quota", "accountoverdue", "arrearage",
    ]

    /// The account is out of credit or over a spending cap: waiting will not help.
    var indicatesInsufficientQuota: Bool {
        markers.contains { marker in
            Self.quotaMarkers.contains { marker.contains($0) }
                || marker == "1113" // Zhipu: account balance exhausted
        }
    }

    private static let authenticationMarkers = ["invalid_api_key", "invalid_key", "authentication", "unauthorized", "permission"]

    /// The body blames the credential, as opposed to a region block, a plan
    /// that lacks the model, or a moderation verdict, all of which providers
    /// also answer with a 403.
    var indicatesAuthenticationFailure: Bool {
        if markers.contains(where: { marker in Self.authenticationMarkers.contains { marker.contains($0) } }) { return true }
        let lowered = loweredMessage
        return lowered.contains("api key") || lowered.contains("api_key") || lowered.contains("apikey")
    }

    private static let contentPolicyMarkers = ["content_policy", "content_filter", "moderation", "refusal", "guardrail", "sensitive"]

    /// The provider refused the content itself.
    var indicatesContentPolicy: Bool {
        markers.contains { marker in Self.contentPolicyMarkers.contains { marker.contains($0) } }
    }

    /// The type and code, for a log line that must not quote the message: a
    /// rejection of a key may echo part of it.
    var logLabel: String {
        let parts = [type, code].compactMap(\.self).filter { !$0.isEmpty }.map(LLMDiagnostic.token)
        return parts.isEmpty ? "no error type" : parts.joined(separator: ", ")
    }
}

enum OpenAIErrorBody {
    private struct Wrapped: Decodable {
        let error: OpenAIErrorPayload
    }

    private struct WrappedString: Decodable {
        let error: String
    }

    /// The error payload of a body in any of the shapes above, if it has one.
    static func parse(_ data: Data) -> OpenAIErrorPayload? {
        let decoder = JSONDecoder()
        if let wrapped = try? decoder.decode(Wrapped.self, from: data) {
            return wrapped.error
        }
        if let wrapped = try? decoder.decode(WrappedString.self, from: data), !wrapped.error.isEmpty {
            return OpenAIErrorPayload(message: wrapped.error)
        }
        if let flat = try? decoder.decode(OpenAIErrorPayload.self, from: data), flat.message != nil || flat.code != nil {
            return flat
        }
        if let detail = try? decoder.decode(OpenAIErrorDetail.self, from: data), let message = detail.message, !message.isEmpty {
            return OpenAIErrorPayload(message: message, type: detail.type)
        }
        return nil
    }
}

/// Mistral: `{"detail": "Invalid API Key"}`, or a list of validation issues
/// `{"detail": [{"msg": "...", "type": "..."}]}`.
private struct OpenAIErrorDetail: Decodable {
    struct Issue: Decodable {
        let msg: String?
        let type: String?
    }

    let message: String?
    let type: String?

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let text = try? container.decode(String.self, forKey: .detail) {
            message = text
            type = nil
        } else {
            let issues = try container.decode([Issue].self, forKey: .detail)
            message = issues.compactMap(\.msg).joined(separator: "; ")
            type = issues.compactMap(\.type).first
        }
    }

    private enum CodingKeys: String, CodingKey {
        case detail
    }
}
