//
//  OpenAIRequestPlan.swift
//  SophonOpenAI
//
//  The resolved inputs of a request body and the body itself in either wire
//  format; `OpenAIRequestMapper` maps one onto the other.
//

import Foundation
import SophonCore

/// Everything a request body needs, resolved on the client's actor so encoding
/// can run off-main.
struct OpenAIRequestPlan {
    let endpoint: OpenAIEndpoint
    let modelID: String
    let messages: [LLMMessage]
    /// nil when the model does not accept sampling parameters.
    let temperature: Double?
    let maxOutputTokens: Int
    let schema: LLMSchema?
    var chatProvider: ChatProvider = .other
    /// The caller decodes the response as JSON, schema or not
    /// (`generateStructured`): the request then asks for JSON mode.
    var expectsJSON = false
    /// Whether the Responses API keeps the response for later retrieval.
    var storesResponses = false
    /// Non-nil only when Kimi K3 accepts a continuation from this client.
    var continuationOwner: UUID?
    /// Provider-specific Chat Completions fields follow the typed client.
    /// A generic gateway can serve the same IDs with different wire rules.
    enum ChatProvider {
        case glm, qwen, other

        init(_ type: (some OpenAICompatibleModel).Type) {
            if type == GLMModel.self {
                self = .glm
            } else if type == QwenModel.self {
                self = .qwen
            } else {
                self = .other
            }
        }
    }

    /// GLM added response_format in 5.3. Compare numeric components so
    /// aliases like glm-4.6v-flash and future 5.10 IDs sort correctly.
    var usesPromptOnlyJSON: Bool {
        guard chatProvider == .glm, endpoint.wireFormat == .chatCompletions, modelID.hasPrefix("glm-") else { return false }
        let version = modelID.dropFirst("glm-".count).prefix { $0.isNumber || $0 == "." }
        return !version.isEmpty && String(version).compare("5.3", options: .numeric) == .orderedAscending
    }

    /// GLM accepts values in 0...1 with at most two decimal places.
    var chatTemperature: Double? {
        guard chatProvider == .glm, let temperature else { return temperature }
        guard temperature.isFinite else { return nil }
        return (min(1, max(0, temperature)) * 100).rounded() / 100
    }

    /// JSON mode requires non-thinking inference on Qwen 3.5 and 3.6 text
    /// models, including dated snapshots. Omni uses a different contract.
    var enableThinking: Bool? {
        guard chatProvider == .qwen, expectsJSON || schema != nil,
              modelID.hasPrefix("qwen3.5-") || modelID.hasPrefix("qwen3.6-"),
              !modelID.contains("-omni-") else { return nil }
        return false
    }
}

enum OpenAIRequestBody: Encodable {
    case chat(OpenAIChatRequest)
    case responses(OpenAIResponsesRequest)

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case let .chat(request): try container.encode(request)
        case let .responses(request): try container.encode(request)
        }
    }
}
