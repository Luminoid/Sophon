//
//  OpenAIResponsesModels.swift
//  SophonOpenAI
//
//  Codable models for OpenAI's Responses API (`POST /responses`).
//

import Foundation
import SophonCore

struct OpenAIResponsesRequest: Encodable {
    let model: String
    let input: [OpenAIResponsesInputMessage]
    /// System prompt; the Responses API takes it top-level.
    let instructions: String?
    let temperature: Double?
    let maxOutputTokens: Int?
    let textFormat: OpenAIResponsesTextFormat?
    /// Whether OpenAI keeps the response for later retrieval. Always sent:
    /// the API's own default is to keep it for 30 days.
    let store: Bool

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(model, forKey: .model)
        try container.encode(store, forKey: .store)
        try container.encode(input, forKey: .input)
        try container.encodeIfPresent(instructions, forKey: .instructions)
        try container.encodeIfPresent(temperature, forKey: .temperature)
        try container.encodeIfPresent(maxOutputTokens, forKey: .maxOutputTokens)
        if let textFormat {
            try container.encode(["format": textFormat], forKey: .text)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case model, input, instructions, temperature, text, store
        case maxOutputTokens = "max_output_tokens"
    }
}

struct OpenAIResponsesInputMessage: Encodable {
    let role: String
    let content: [OpenAIResponsesContentPart]
}

enum OpenAIResponsesContentPart: Encodable {
    case inputText(String)
    /// A prior assistant turn's text: `{"type": "output_text", "text": ...}`.
    /// The API rejects `input_text` under the assistant role.
    case outputText(String)
    /// `{"type": "input_image", "image_url": "data:<mime>;base64,..."}`
    case inputImage(dataURL: String)
    /// `{"type": "input_file", "filename": ..., "file_data": "data:...;base64,..."}`
    case inputFile(filename: String, dataURL: String)

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .inputText(text):
            try container.encode("input_text", forKey: .type)
            try container.encode(text, forKey: .text)
        case let .outputText(text):
            try container.encode("output_text", forKey: .type)
            try container.encode(text, forKey: .text)
        case let .inputImage(dataURL):
            try container.encode("input_image", forKey: .type)
            try container.encode(dataURL, forKey: .imageURL)
        case let .inputFile(filename, dataURL):
            try container.encode("input_file", forKey: .type)
            try container.encode(filename, forKey: .filename)
            try container.encode(dataURL, forKey: .fileData)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case type, text, filename
        case imageURL = "image_url"
        case fileData = "file_data"
    }
}

enum OpenAIResponsesTextFormat: Encodable {
    /// `{"type": "json_object"}`
    case jsonObject
    /// `{"type": "json_schema", "name": "response", "schema": ..., "strict": true}`
    case jsonSchema(LLMSchemaDocument)

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .jsonObject:
            try container.encode("json_object", forKey: .type)
        case let .jsonSchema(document):
            try container.encode("json_schema", forKey: .type)
            try container.encode(OpenAIJSONSchemaEnvelope.name, forKey: .name)
            try container.encode(document, forKey: .schema)
            try container.encode(true, forKey: .strict)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case type, name, schema, strict
    }
}

// MARK: - Response

struct OpenAIResponsesResponse: Decodable {
    let output: [OpenAIResponsesOutputItem]?
    let status: String?
    let incompleteDetails: OpenAIResponsesIncompleteDetails?

    private enum CodingKeys: String, CodingKey {
        case output, status
        case incompleteDetails = "incomplete_details"
    }

    private var messageContent: [OpenAIResponsesContentItem] {
        (output ?? []).filter { $0.type == "message" }.flatMap { $0.content ?? [] }
    }

    /// All `output_text` items of the message outputs, joined.
    var extractedText: String? {
        let text = messageContent.filter { $0.type == "output_text" }.compactMap(\.text).joined()
        return text.isEmpty ? nil : text
    }

    var refusal: String? {
        messageContent.first { $0.type == "refusal" }?.refusal
    }

    /// An incomplete response that was not filtered was cut short: by the
    /// output-token limit ("max_output_tokens") or any limit added since.
    var isTruncated: Bool {
        status == "incomplete" && !isFiltered
    }

    var isFiltered: Bool {
        incompleteDetails?.reason == "content_filter"
    }

    /// "failed" or "cancelled": the response never completed, and whatever
    /// output it carries is partial.
    var failedStatus: String? {
        guard let status, status == "failed" || status == "cancelled" else { return nil }
        return status
    }
}

struct OpenAIResponsesOutputItem: Decodable {
    let type: String?
    let content: [OpenAIResponsesContentItem]?
}

struct OpenAIResponsesContentItem: Decodable {
    let type: String?
    let text: String?
    let refusal: String?
}

struct OpenAIResponsesIncompleteDetails: Decodable {
    let reason: String?
}

// MARK: - Both Wire Formats

/// The parts of a response body the log lines read, in either wire format:
/// the response ID and the token counts (Chat Completions says
/// `prompt_tokens` / `completion_tokens`, the Responses API `input_tokens` /
/// `output_tokens`).
struct OpenAIResponseMetadata: Decodable {
    let id: String?
    let usage: OpenAIUsage?
}

/// A response's `usage` object in either wire format.
struct OpenAIUsage: Decodable {
    let promptTokens: Int?
    let completionTokens: Int?
    let inputTokens: Int?
    let outputTokens: Int?

    private enum CodingKeys: String, CodingKey {
        case promptTokens = "prompt_tokens"
        case completionTokens = "completion_tokens"
        case inputTokens = "input_tokens"
        case outputTokens = "output_tokens"
    }
}
