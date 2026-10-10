//
//  GeminiRequestModels.swift
//  SophonGemini
//
//  Codable models for the Gemini REST API request body. Messages and parts are
//  the provider-neutral `LLMMessage` / `LLMPart` (aliased `GeminiContent` /
//  `GeminiPart` in `GeminiCompatibility.swift`); parts already encode in
//  Gemini's `{"text"}` / `{"inlineData"}` shape, and this file maps roles onto
//  `user` / `model` and lifts system messages into `system_instruction`.
//

import Foundation
import SophonCore

/// The body of a `generateContent` request.
public struct GeminiRequest: Encodable, Sendable {
    public let contents: [GeminiContent]
    public let generationConfig: GeminiGenerationConfig

    public init(contents: [GeminiContent], generationConfig: GeminiGenerationConfig) {
        self.contents = contents
        self.generationConfig = generationConfig
    }

    /// System-role messages are lifted into `system_instruction`; the rest
    /// become `contents` with Gemini's `user` / `model` role names. Messages
    /// with no parts are skipped: the API rejects an empty `parts` array.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        let systemParts = contents.filter { $0.role == .system }.flatMap(\.parts)
        let turns = contents.filter { $0.role != .system && !$0.parts.isEmpty }
        try container.encode(turns.map { GeminiContentPayload(message: $0) }, forKey: .contents)
        if !systemParts.isEmpty {
            try container.encode(GeminiContentPayload(message: LLMMessage(parts: systemParts)), forKey: .systemInstruction)
        }
        try container.encode(generationConfig, forKey: .generationConfig)
    }

    private enum CodingKeys: String, CodingKey {
        case contents
        case systemInstruction = "system_instruction"
        case generationConfig
    }
}

/// The `generationConfig` of a `generateContent` request.
public struct GeminiGenerationConfig: Encodable, Sendable {
    public let responseMimeType: String
    /// Sampling temperature; nil leaves it out, for models that ignore or
    /// reject it (`LLMModelInfo.supportsTemperature`).
    public let temperature: Double?
    public let responseSchema: GeminiSchema?
    /// Output-token ceiling; nil leaves the model's own default.
    public let maxOutputTokens: Int?

    public init(responseMimeType: String, temperature: Double?, responseSchema: GeminiSchema? = nil, maxOutputTokens: Int? = nil) {
        self.responseMimeType = responseMimeType
        self.temperature = temperature
        self.responseSchema = responseSchema
        self.maxOutputTokens = maxOutputTokens
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(responseMimeType, forKey: .responseMimeType)
        try container.encodeIfPresent(temperature, forKey: .temperature)
        try container.encodeIfPresent(responseSchema?.encoded(as: .openAPI), forKey: .responseSchema)
        try container.encodeIfPresent(maxOutputTokens, forKey: .maxOutputTokens)
    }

    private enum CodingKeys: String, CodingKey {
        case responseMimeType = "response_mime_type"
        case temperature
        case responseSchema = "response_schema"
        case maxOutputTokens = "max_output_tokens"
    }
}

/// Gemini wire form of a message: `{"role": "user" | "model", "parts": [...]}`.
struct GeminiContentPayload: Encodable {
    let message: LLMMessage

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if let role = message.role {
            try container.encode(Self.wireRole(role), forKey: .role)
        }
        try container.encode(message.parts, forKey: .parts)
    }

    static func wireRole(_ role: LLMRole) -> String {
        switch role {
        case .user, .system: "user"
        case .assistant: "model"
        }
    }

    private enum CodingKeys: String, CodingKey {
        case role, parts
    }
}
