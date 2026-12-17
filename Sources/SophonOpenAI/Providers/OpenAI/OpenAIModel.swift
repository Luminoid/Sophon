//
//  OpenAIModel.swift
//  SophonOpenAI
//
//  The OpenAI catalog type and its endpoint: the cases, the custom-ID escape
//  hatch, the endpoint preset, and the client typealiases. The model list
//  (presets, metadata, lifecycle, recommended pair) lives in
//  OpenAIModel+Catalog.swift.
//

import Foundation
import SophonCore

/// OpenAI presets.
public enum OpenAIModel: OpenAICompatibleModel {
    case gpt63Astra
    case gpt62Astra
    case gpt62Sol
    case gpt61Terra
    case gpt6Astra
    case gpt61Sol
    case gpt6Sol
    case gpt6Luna
    case gpt56Sol
    case gpt56Terra
    case gpt56Luna
    case gpt55
    case gpt54
    case gpt54Mini
    case gpt54Nano
    case gpt5
    case gpt5Mini
    case gpt5Nano
    case gpt41
    case gpt41Mini
    case gpt41Nano
    case gpt4o
    case gpt4oMini
    case custom(String)

    public static let defaultEndpoint = OpenAIEndpoint(
        displayName: "OpenAI",
        keyPrefix: "openAI",
        baseURL: OpenAIEndpoint.url("https://api.openai.com/v1"),
        wireFormat: .responses,
        structuredOutputMode: .jsonSchema,
        maxTokensField: .maxCompletionTokens,
        freeAccess: freeAccess,
        keyHintURL: URL(string: "https://platform.openai.com/api-keys")
    )

    public var customModelID: String? {
        if case let .custom(id) = self { return id }
        return nil
    }
}

/// The configuration of an OpenAI client.
public typealias OpenAIClientConfiguration = OpenAICompatibleConfiguration<OpenAIModel>
/// The client for OpenAI.
public typealias OpenAIAPIClient = OpenAICompatibleClient<OpenAIModel>
