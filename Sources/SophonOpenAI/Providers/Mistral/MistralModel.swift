//
//  MistralModel.swift
//  SophonOpenAI
//
//  The Mistral catalog type and its endpoint: the cases, the custom-ID escape
//  hatch, the endpoint preset, and the client typealiases. The model list
//  (presets, metadata, lifecycle, recommended pair) lives in
//  MistralModel+Catalog.swift.
//

import Foundation
import SophonCore

/// Mistral presets.
public enum MistralModel: OpenAICompatibleModel {
    case mistral5Nano
    case mistral5Flash
    case mistralMedium
    case mistralSmall
    case mistralLarge
    case ministral14B
    case ministral8B
    case ministral3B
    case custom(String)

    public static let defaultEndpoint = OpenAIEndpoint(
        displayName: "Mistral",
        keyPrefix: "mistral",
        baseURL: OpenAIEndpoint.url("https://api.mistral.ai/v1"),
        wireFormat: .chatCompletions,
        structuredOutputMode: .jsonSchema,
        freeAccess: freeAccess,
        keyHintURL: URL(string: "https://console.mistral.ai/api-keys")
    )

    public var customModelID: String? {
        if case let .custom(id) = self { return id }
        return nil
    }
}

/// The configuration of a Mistral client.
public typealias MistralClientConfiguration = OpenAICompatibleConfiguration<MistralModel>
/// The client for Mistral.
public typealias MistralAPIClient = OpenAICompatibleClient<MistralModel>
