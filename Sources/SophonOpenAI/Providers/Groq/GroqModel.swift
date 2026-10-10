//
//  GroqModel.swift
//  SophonOpenAI
//
//  The Groq catalog type and its endpoint: the cases, the custom-ID escape
//  hatch, the endpoint preset, and the client typealiases. The model list
//  (presets, metadata, lifecycle, recommended pair) lives in
//  GroqModel+Catalog.swift.
//

import Foundation
import SophonCore

/// Groq presets.
public enum GroqModel: OpenAICompatibleModel {
    case gptOSS120B
    case gptOSS20B
    case llama3370BVersatile
    case llama318BInstant
    case custom(String)

    public static let defaultEndpoint = OpenAIEndpoint(
        displayName: "Groq",
        keyPrefix: "groq",
        baseURL: OpenAIEndpoint.url("https://api.groq.com/openai/v1"),
        wireFormat: .chatCompletions,
        structuredOutputMode: .jsonSchema,
        freeAccess: freeAccess,
        keyHintURL: URL(string: "https://console.groq.com/keys")
    )

    public var customModelID: String? {
        if case let .custom(id) = self { return id }
        return nil
    }
}

/// The configuration of a Groq client.
public typealias GroqClientConfiguration = OpenAICompatibleConfiguration<GroqModel>
/// The client for Groq.
public typealias GroqAPIClient = OpenAICompatibleClient<GroqModel>
