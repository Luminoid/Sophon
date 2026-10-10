//
//  DeepSeekModel.swift
//  SophonOpenAI
//
//  The DeepSeek catalog type and its endpoint: the cases, the custom-ID
//  escape hatch, the endpoint preset, and the client typealiases. The model
//  list (presets, metadata, lifecycle, recommended pair) lives in
//  DeepSeekModel+Catalog.swift.
//

import Foundation
import SophonCore

/// DeepSeek presets.
public enum DeepSeekModel: OpenAICompatibleModel {
    case deepseekFlash
    case deepseekV4Pro
    case deepseekChat
    case deepseekReasoner
    case deepseekV4Flash
    case custom(String)

    public static let defaultEndpoint = OpenAIEndpoint(
        displayName: "DeepSeek",
        keyPrefix: "deepSeek",
        baseURL: OpenAIEndpoint.url("https://api.deepseek.com"),
        wireFormat: .chatCompletions,
        structuredOutputMode: .jsonObject,
        freeAccess: freeAccess,
        keyHintURL: URL(string: "https://platform.deepseek.com/api_keys")
    )

    public var customModelID: String? {
        if case let .custom(id) = self { return id }
        return nil
    }
}

/// The configuration of a DeepSeek client.
public typealias DeepSeekClientConfiguration = OpenAICompatibleConfiguration<DeepSeekModel>
/// The client for DeepSeek.
public typealias DeepSeekAPIClient = OpenAICompatibleClient<DeepSeekModel>
