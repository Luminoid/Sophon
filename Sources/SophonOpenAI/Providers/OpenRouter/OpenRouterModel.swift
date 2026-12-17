//
//  OpenRouterModel.swift
//  SophonOpenAI
//
//  The OpenRouter catalog type and its endpoint: the cases, the custom-ID
//  escape hatch, the endpoint preset, and the client typealiases. The model
//  list (presets, metadata, lifecycle, recommended pair) lives in
//  OpenRouterModel+Catalog.swift.
//

import Foundation
import SophonCore

/// OpenRouter presets: its two routers and a snapshot of the free roster.
public enum OpenRouterModel: OpenAICompatibleModel {
    /// OpenRouter's own router: picks a paid model per request.
    case auto
    /// OpenRouter's free router: picks one of today's `:free` models per request.
    case freeRouter
    case nemotron35LightningFree
    case nemotron35SuperVLFree
    case glm53Free
    case nexN25ProFree
    case qwen38Free
    case custom(String)

    public static let defaultEndpoint = OpenAIEndpoint(
        displayName: "OpenRouter",
        keyPrefix: "openRouter",
        baseURL: OpenAIEndpoint.url("https://openrouter.ai/api/v1"),
        wireFormat: .chatCompletions,
        structuredOutputMode: .jsonObject,
        freeAccess: freeAccess,
        keyHintURL: URL(string: "https://openrouter.ai/keys")
    )

    public var customModelID: String? {
        if case let .custom(id) = self { return id }
        return nil
    }
}

/// The configuration of a OpenRouter client.
public typealias OpenRouterClientConfiguration = OpenAICompatibleConfiguration<OpenRouterModel>
/// The client for OpenRouter.
public typealias OpenRouterAPIClient = OpenAICompatibleClient<OpenRouterModel>
