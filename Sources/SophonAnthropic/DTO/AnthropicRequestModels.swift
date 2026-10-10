//
//  AnthropicRequestModels.swift
//  SophonAnthropic
//
//  Codable models for the Messages API request body (`POST /v1/messages`).
//  Messages and parts are the provider-neutral `LLMMessage` / `LLMPart`;
//  system-role messages are lifted into the top-level `system` field (text
//  only: media in a system message is dropped), messages with no parts are
//  skipped (an empty content array is a 400), and neighboring turns of one
//  role are merged (two in a row are a 400 too). Turns that end on the
//  assistant say why, so the client can refuse them for the models that
//  reject a prefilled reply.
//

import Foundation
import SophonCore

/// Reasoning effort sent as `output_config.effort`; nil leaves the model's default.
/// Which levels a model accepts is in `AnthropicModel.supportedEfforts`.
public enum AnthropicEffort: String, Sendable, Hashable, CaseIterable {
    case low
    case medium
    case high
    case xhigh
    case max
}

struct AnthropicRequest: Encodable {
    let model: String
    let maxTokens: Int
    let system: String?
    let messages: [AnthropicMessage]
    let temperature: Double?
    let outputConfig: AnthropicOutputConfig?
    /// Plain-text documents dropped from user turns because they are not
    /// base64 of UTF-8 text (not encoded; the client warns about them).
    var undecodableDocumentCount = 0
    /// Why the turns end on an assistant turn, when they do (not encoded).
    var trailingAssistantTurn: TrailingAssistantTurn?

    /// Why a request would end on an assistant turn: a prefilled reply,
    /// which Claude 4.6 and later reject with a 400.
    enum TrailingAssistantTurn: Equatable {
        /// The caller's last user turn had nothing to send (no parts, or only
        /// plain-text documents that did not decode), so the assistant turn
        /// before it is last.
        case droppedUserTurn
        /// The caller's conversation itself ends on an assistant turn.
        case fromConversation
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(model, forKey: .model)
        try container.encode(maxTokens, forKey: .maxTokens)
        try container.encodeIfPresent(system, forKey: .system)
        try container.encode(messages, forKey: .messages)
        try container.encodeIfPresent(temperature, forKey: .temperature)
        try container.encodeIfPresent(outputConfig, forKey: .outputConfig)
    }

    private enum CodingKeys: String, CodingKey {
        case model, system, messages, temperature
        case maxTokens = "max_tokens"
        case outputConfig = "output_config"
    }

    /// Maps neutral messages onto the wire: system parts become `system`, the
    /// rest alternate `user` / `assistant` with typed content blocks. Images
    /// and documents belong to user turns only, so an assistant turn keeps its
    /// text and a turn left with no parts is skipped. The API rejects two
    /// turns in a row from the same role, which skipping a turn can produce,
    /// so neighbors of one role are merged into a single turn.
    ///
    /// `effort` is sent only when `supportedEfforts` lists it: a model that
    /// does not take the level answers with a 400. With `expectsJSON` and no
    /// schema, the last user turn is told to answer in JSON unless the
    /// conversation already says so. A plain-text document that does not
    /// decode is left out and counted in `undecodableDocumentCount` (user
    /// turns only: an assistant turn's media is dropped anyway), and turns
    /// that end on the assistant say why in `trailingAssistantTurn`.
    static func make(
        modelID: String,
        messages: [LLMMessage],
        maxTokens: Int,
        temperature: Double?,
        schema: LLMSchema?,
        effort: AnthropicEffort?,
        supportedEfforts: Set<AnthropicEffort> = Set(AnthropicEffort.allCases),
        expectsJSON: Bool = false
    ) -> Self {
        let system = messages.filter { $0.role == .system }.flatMap(\.parts).compactMap(\.text).joined(separator: "\n\n")
        var turns: [AnthropicMessage] = []
        var undecodableDocuments = 0
        for message in messages where message.role != .system {
            let fromAssistant = message.role == .assistant
            let parts = fromAssistant ? message.parts.filter { !$0.isMedia } : message.parts
            guard !parts.isEmpty else { continue }
            let role = fromAssistant ? "assistant" : "user"
            let blocks = parts.compactMap(AnthropicContentBlock.init)
            undecodableDocuments += parts.count - blocks.count
            guard !blocks.isEmpty else { continue }
            if let last = turns.last, last.role == role {
                turns[turns.count - 1] = AnthropicMessage(role: role, content: last.content + blocks)
            } else {
                turns.append(AnthropicMessage(role: role, content: blocks))
            }
        }
        if expectsJSON, schema == nil, !messages.mentionsJSON {
            turns = appending(LLMMessage.jsonOnlyInstruction, to: turns)
        }
        let sentEffort = effort.flatMap { supportedEfforts.contains($0) ? $0 : nil }
        let outputConfig: AnthropicOutputConfig? = (schema != nil || sentEffort != nil)
            ? AnthropicOutputConfig(format: schema?.encoded(as: .jsonSchema), effort: sentEffort?.rawValue)
            : nil
        var request = Self(
            model: modelID,
            maxTokens: maxTokens,
            system: system.isEmpty ? nil : system,
            messages: turns,
            // The Messages API takes 0...1; the neutral call surface allows more.
            temperature: temperature.map { min(max($0, 0), 1) },
            outputConfig: outputConfig
        )
        request.undecodableDocumentCount = undecodableDocuments
        if turns.last?.role == "assistant" {
            let callerEndsOnAssistant = messages.last { $0.role != .system }?.role == .assistant
            request.trailingAssistantTurn = callerEndsOnAssistant ? .fromConversation : .droppedUserTurn
        }
        return request
    }

    /// `instruction` as a text block at the end of the last user turn, or as
    /// a user turn of its own when the conversation ends on the assistant.
    private static func appending(_ instruction: String, to turns: [AnthropicMessage]) -> [AnthropicMessage] {
        var turns = turns
        if let last = turns.last, last.role == "user" {
            turns[turns.count - 1] = AnthropicMessage(role: "user", content: last.content + [.text(instruction)])
        } else {
            turns.append(AnthropicMessage(role: "user", content: [.text(instruction)]))
        }
        return turns
    }
}

struct AnthropicMessage: Encodable {
    let role: String
    let content: [AnthropicContentBlock]
}

enum AnthropicContentBlock: Encodable {
    case text(String)
    /// `{"type": "image", "source": {"type": "base64", "media_type": ..., "data": ...}}`
    case image(mediaType: String, data: String)
    /// `{"type": "document", "source": {"type": "base64", "media_type": ..., "data": ...}}` (PDF).
    case document(mediaType: String, data: String)
    /// `{"type": "document", "source": {"type": "text", "media_type": "text/plain", "data": ...}}`:
    /// the API takes plain-text documents decoded, not base64.
    case textDocument(String)

    /// nil for a plain-text document whose data is not base64 of UTF-8 text:
    /// sending it empty would hand the model a document that says nothing.
    init?(_ part: LLMPart) {
        switch part {
        case let .text(text):
            self = .text(text)
        case let .inlineData(mimeType, data):
            if mimeType.hasPrefix("image/") {
                self = .image(mediaType: mimeType, data: data)
            } else if mimeType == "text/plain" {
                guard let decoded = LLMPart.decodedPlainText(data) else { return nil }
                self = .textDocument(decoded)
            } else {
                self = .document(mediaType: mimeType, data: data)
            }
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .text(text):
            try container.encode("text", forKey: .type)
            try container.encode(text, forKey: .text)
        case let .image(mediaType, data):
            try container.encode("image", forKey: .type)
            try container.encode(AnthropicBase64Source(mediaType: mediaType, data: data), forKey: .source)
        case let .document(mediaType, data):
            try container.encode("document", forKey: .type)
            try container.encode(AnthropicBase64Source(mediaType: mediaType, data: data), forKey: .source)
        case let .textDocument(text):
            try container.encode("document", forKey: .type)
            try container.encode(AnthropicTextSource(data: text), forKey: .source)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case type, text, source
    }
}

struct AnthropicBase64Source: Encodable {
    let mediaType: String
    let data: String

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode("base64", forKey: .type)
        try container.encode(mediaType, forKey: .mediaType)
        try container.encode(data, forKey: .data)
    }

    private enum CodingKeys: String, CodingKey {
        case type, data
        case mediaType = "media_type"
    }
}

struct AnthropicTextSource: Encodable {
    let data: String

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode("text", forKey: .type)
        try container.encode("text/plain", forKey: .mediaType)
        try container.encode(data, forKey: .data)
    }

    private enum CodingKeys: String, CodingKey {
        case type, data
        case mediaType = "media_type"
    }
}

/// `output_config`: structured-output format and/or reasoning effort.
struct AnthropicOutputConfig: Encodable {
    let format: LLMSchemaDocument?
    let effort: String?

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if let format {
            try container.encode(AnthropicJSONSchemaFormat(schema: format), forKey: .format)
        }
        try container.encodeIfPresent(effort, forKey: .effort)
    }

    private enum CodingKeys: String, CodingKey {
        case format, effort
    }
}

/// `{"type": "json_schema", "schema": {...}}`
struct AnthropicJSONSchemaFormat: Encodable {
    let schema: LLMSchemaDocument

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode("json_schema", forKey: .type)
        try container.encode(schema, forKey: .schema)
    }

    private enum CodingKeys: String, CodingKey {
        case type, schema
    }
}
