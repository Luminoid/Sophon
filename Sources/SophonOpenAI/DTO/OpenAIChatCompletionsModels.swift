//
//  OpenAIChatCompletionsModels.swift
//  SophonOpenAI
//
//  Codable models for the Chat Completions wire format
//  (`POST /chat/completions`), the dialect every OpenAI-compatible provider
//  implements.
//

import Foundation
import SophonCore

struct OpenAIChatRequest: Encodable {
    let model: String
    let messages: [OpenAIChatMessage]
    let temperature: Double?
    let maxTokens: Int?
    let maxCompletionTokens: Int?
    let responseFormat: OpenAIResponseFormat?
    let enableThinking: Bool?

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(model, forKey: .model)
        try container.encode(messages, forKey: .messages)
        try container.encodeIfPresent(temperature, forKey: .temperature)
        try container.encodeIfPresent(maxTokens, forKey: .maxTokens)
        try container.encodeIfPresent(maxCompletionTokens, forKey: .maxCompletionTokens)
        try container.encodeIfPresent(responseFormat, forKey: .responseFormat)
        try container.encodeIfPresent(enableThinking, forKey: .enableThinking)
    }

    private enum CodingKeys: String, CodingKey {
        case model, messages, temperature
        case maxTokens = "max_tokens"
        case maxCompletionTokens = "max_completion_tokens"
        case responseFormat = "response_format"
        case enableThinking = "enable_thinking"
    }
}

/// A chat message. Text-only content encodes as a plain string (the most widely
/// accepted form); mixed content encodes as an array of typed parts.
struct OpenAIChatMessage: Encodable {
    let role: String
    let parts: [OpenAIChatContentPart]
    var continuation: String?

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(role, forKey: .role)
        try container.encodeIfPresent(continuation, forKey: .continuation)
        let texts = parts.compactMap(\.plainText)
        if texts.count == parts.count {
            try container.encode(texts.joined(separator: "\n\n"), forKey: .content)
        } else {
            try container.encode(parts, forKey: .content)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case role, content
        case continuation = "reasoning_content"
    }
}

enum OpenAIChatContentPart: Encodable {
    case text(String)
    /// `{"type": "image_url", "image_url": {"url": "data:<mime>;base64,..."}}`
    case imageURL(String)
    /// `{"type": "file", "file": {"filename": ..., "file_data": "data:...;base64,..."}}`
    case file(filename: String, dataURL: String)

    var plainText: String? {
        if case let .text(text) = self { return text }
        return nil
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .text(text):
            try container.encode("text", forKey: .type)
            try container.encode(text, forKey: .text)
        case let .imageURL(url):
            try container.encode("image_url", forKey: .type)
            try container.encode(["url": url], forKey: .imageURL)
        case let .file(filename, dataURL):
            try container.encode("file", forKey: .type)
            try container.encode(["filename": filename, "file_data": dataURL], forKey: .file)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case type, text, file
        case imageURL = "image_url"
    }
}

enum OpenAIResponseFormat: Encodable {
    /// `{"type": "json_object"}`
    case jsonObject
    /// `{"type": "json_schema", "json_schema": {"name": "response", "schema": ..., "strict": true}}`
    case jsonSchema(LLMSchemaDocument)

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .jsonObject:
            try container.encode("json_object", forKey: .type)
        case let .jsonSchema(document):
            try container.encode("json_schema", forKey: .type)
            try container.encode(OpenAIJSONSchemaEnvelope(schema: document), forKey: .jsonSchema)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case type
        case jsonSchema = "json_schema"
    }
}

/// The `json_schema` envelope shared by both wire formats.
struct OpenAIJSONSchemaEnvelope: Encodable {
    static let name = "response"

    let schema: LLMSchemaDocument

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.name, forKey: .name)
        try container.encode(schema, forKey: .schema)
        try container.encode(true, forKey: .strict)
    }

    private enum CodingKeys: String, CodingKey {
        case name, schema, strict
    }
}

// MARK: - Response

struct OpenAIChatResponse: Decodable {
    let choices: [OpenAIChatChoice]?
    /// An upstream failure reported in a 2xx body.
    let error: OpenAIChatBodyError?

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        choices = try container.decodeIfPresent([OpenAIChatChoice].self, forKey: .choices)
        // An error in a shape this does not know must not cost the choices.
        error = (try? container.decodeIfPresent(OpenAIChatBodyError.self, forKey: .error)) ?? nil
    }

    private enum CodingKeys: String, CodingKey {
        case choices, error
    }

    /// The failure a 2xx body reports, top-level or on the first choice
    /// (OpenRouter documents both for a provider that failed upstream).
    var bodyError: OpenAIChatBodyError? {
        error ?? choices?.first?.error
    }

    /// The first choice's text, joined from a string or array `content`.
    var extractedText: String? {
        guard let text = choices?.first?.message?.content, !text.isEmpty else { return nil }
        return text
    }

    var refusal: String? {
        guard let refusal = choices?.first?.message?.refusal, !refusal.isEmpty else { return nil }
        return refusal
    }

    var finishReason: String? {
        choices?.first?.finishReason
    }

    /// "length" everywhere; Mistral adds "model_length" for the context limit.
    var isTruncated: Bool { Self.truncatedFinishReasons.contains(finishReason ?? "") }
    /// "content_filter" everywhere; Zhipu says "sensitive".
    var isFiltered: Bool { Self.filteredFinishReasons.contains(finishReason ?? "") }

    /// A finish reason with which the provider reports that generation broke
    /// off on its side ("error", Zhipu's "network_error", DeepSeek's
    /// "insufficient_system_resource") or handed the turn to a tool call
    /// nobody asked for ("tool_calls", the older "function_call"): whatever
    /// text came with it is partial.
    var failedFinishReason: String? {
        guard let finishReason, Self.failedFinishReasons.contains(finishReason) else { return nil }
        return finishReason
    }

    private static let truncatedFinishReasons: Set<String> = ["length", "model_length"]
    private static let filteredFinishReasons: Set<String> = ["content_filter", "sensitive"]
    private static let failedFinishReasons: Set<String> = ["error", "network_error", "insufficient_system_resource", "tool_calls", "function_call"]
}

struct OpenAIChatChoice: Decodable {
    let message: OpenAIChatResponseMessage?
    let finishReason: String?
    /// An upstream failure on this choice.
    let error: OpenAIChatBodyError?

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        message = try container.decodeIfPresent(OpenAIChatResponseMessage.self, forKey: .message)
        finishReason = try container.decodeIfPresent(String.self, forKey: .finishReason)
        error = (try? container.decodeIfPresent(OpenAIChatBodyError.self, forKey: .error)) ?? nil
    }

    private enum CodingKeys: String, CodingKey {
        case message, error
        case finishReason = "finish_reason"
    }
}

/// `{"code": 502, "message": "..."}` inside a 2xx body. The code is an HTTP
/// status on OpenRouter. Keep string codes and types for key rejections.
struct OpenAIChatBodyError: Decodable {
    let payload: OpenAIErrorPayload

    init(from decoder: any Decoder) throws {
        if let text = try? decoder.singleValueContainer().decode(String.self) {
            payload = OpenAIErrorPayload(message: text)
        } else {
            payload = try OpenAIErrorPayload(from: decoder)
        }
    }
}

struct OpenAIChatResponseMessage: Decodable {
    let content: String?
    let refusal: String?
    let continuation: String?

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        refusal = try container.decodeIfPresent(String.self, forKey: .refusal)
        continuation = try? container.decode(String.self, forKey: .continuation)
        // A few providers return `content` as an array of text parts.
        if let text = try? container.decodeIfPresent(String.self, forKey: .content) {
            content = text
        } else if let parts = try? container.decodeIfPresent([OpenAIChatTextPart].self, forKey: .content) {
            content = parts.filter { $0.type == nil || $0.type == "text" || $0.type == "output_text" }.compactMap(\.text).joined()
        } else {
            content = nil
        }
    }

    private enum CodingKeys: String, CodingKey {
        case content, refusal
        case continuation = "reasoning_content"
    }
}

struct OpenAIChatTextPart: Decodable {
    let type: String?
    let text: String?
}
