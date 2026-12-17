//
//  DoubaoModel.swift
//  SophonOpenAI
//
//  The ByteDance Doubao (Volcengine Ark) catalog type and its endpoint: the
//  cases, the custom-ID escape hatch, the endpoint preset, and the client
//  typealiases. The model list (presets, metadata, lifecycle, recommended
//  pair) lives in DoubaoModel+Catalog.swift.
//

import Foundation
import SophonCore

/// Volcengine Ark (Doubao) presets.
public enum DoubaoModel: OpenAICompatibleModel {
    case seed22Turbo
    case seedEvolving
    case seed21Pro
    case seed21Turbo
    case seed21Lite
    case custom(String)

    public static let defaultEndpoint = OpenAIEndpoint(
        displayName: "Doubao",
        keyPrefix: "doubao",
        baseURL: OpenAIEndpoint.url("https://ark.cn-beijing.volces.com/api/v3"),
        wireFormat: .chatCompletions,
        structuredOutputMode: .jsonSchema,
        freeAccess: freeAccess,
        keyHintURL: URL(string: "https://console.volcengine.com/ark/region:ark+cn-beijing/apiKey")
    )

    public var customModelID: String? {
        if case let .custom(id) = self { return id }
        return nil
    }
}

/// The configuration of a Doubao client.
public typealias DoubaoClientConfiguration = OpenAICompatibleConfiguration<DoubaoModel>
/// The client for Doubao.
public typealias DoubaoAPIClient = OpenAICompatibleClient<DoubaoModel>
