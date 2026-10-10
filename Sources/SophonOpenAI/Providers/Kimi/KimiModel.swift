//
//  KimiModel.swift
//  SophonOpenAI
//
//  The Moonshot Kimi catalog type and its endpoints: the cases, the custom-ID
//  escape hatch, the China and international endpoint presets (each with its
//  own free access), and the client typealiases. The model list (presets,
//  metadata, lifecycle, recommended pair) lives in KimiModel+Catalog.swift.
//

import Foundation
import SophonCore

/// Moonshot Kimi presets.
public enum KimiModel: OpenAIRegionalModel {
    case kimiK3
    case kimiK26
    case kimiK27Code
    case kimiK27CodeHighSpeed
    case custom(String)

    public static func endpoint(region: OpenAIEndpointRegion) -> OpenAIEndpoint {
        switch region {
        case .international:
            // No signup credit here (a voucher comes only after $5 of top-ups).
            endpoint(baseURL: "https://api.moonshot.ai/v1", keyHint: "https://platform.kimi.ai/console/api-keys", freeAccess: .none)
        case .china:
            endpoint(baseURL: "https://api.moonshot.cn/v1", keyHint: "https://platform.kimi.com/console/api-keys", freeAccess: freeAccess)
        }
    }

    /// The two regions differ in where they answer, where a key comes from,
    /// and whether a new account gets a voucher.
    private static func endpoint(baseURL: String, keyHint: String, freeAccess: LLMProviderFreeAccess) -> OpenAIEndpoint {
        OpenAIEndpoint(
            displayName: "Kimi",
            keyPrefix: "kimi",
            baseURL: OpenAIEndpoint.url(baseURL),
            wireFormat: .chatCompletions,
            structuredOutputMode: .jsonObject,
            freeAccess: freeAccess,
            keyHintURL: URL(string: keyHint)
        )
    }

    public static let defaultEndpoint = endpoint(region: .international)

    public var customModelID: String? {
        if case let .custom(id) = self { return id }
        return nil
    }
}

/// The configuration of a Kimi client.
public typealias KimiClientConfiguration = OpenAICompatibleConfiguration<KimiModel>
/// The client for Kimi.
public typealias KimiAPIClient = OpenAICompatibleClient<KimiModel>
