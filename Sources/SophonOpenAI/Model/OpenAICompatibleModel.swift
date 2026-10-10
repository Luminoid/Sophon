//
//  OpenAICompatibleModel.swift
//  SophonOpenAI
//
//  A model catalog that is served over the OpenAI-compatible wire, carrying the
//  endpoint its provider answers on. One generic client and configuration
//  serve every catalog that conforms.
//

import Foundation
import SophonCore

/// A catalog whose models answer on an OpenAI-compatible endpoint.
public protocol OpenAICompatibleModel: LLMModelPreset {
    /// The endpoint a configuration uses unless told otherwise (the
    /// international region for providers that have a China split).
    static var defaultEndpoint: OpenAIEndpoint { get }
}

public extension OpenAICompatibleModel {
    /// The default endpoint's key hint, so every catalog answers
    /// `keyHintURL` the same way.
    static var keyHintURL: URL? { defaultEndpoint.keyHintURL }
}

/// A catalog whose provider runs separate China and international sites:
/// the same models and wire, different hosts, accounts, and keys.
public protocol OpenAIRegionalModel: OpenAICompatibleModel {
    /// The endpoint of one region. Both regions share a `keyPrefix`, so give
    /// each its own `keychainAccount`, and its own defaults keys when an app
    /// offers both at once.
    static func endpoint(region: OpenAIEndpointRegion) -> OpenAIEndpoint
}

public extension OpenAIRegionalModel {
    static var defaultEndpoint: OpenAIEndpoint { endpoint(region: .international) }
}
