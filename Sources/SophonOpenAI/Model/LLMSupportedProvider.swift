//
//  LLMSupportedProvider.swift
//  SophonOpenAI
//

import SophonCore
import SophonGemini

/// Endpoints supported for app catalog imports. Each raw value is the exact
/// provider key in the model feed. Only a package update can add an endpoint.
public enum LLMSupportedProvider: String, CaseIterable, Sendable {
    case gemini
    case openAI
    case groq
    case deepSeek
    case glmChina = "glm.china"
    case glmInternational = "glm.international"
    case kimiChina = "kimi.china"
    case kimiInternational = "kimi.international"
    case doubao

    /// The OpenAI-compatible endpoint, or nil for the native Gemini client.
    /// Keep credentials and saved selections separate by raw value.
    public var endpoint: OpenAIEndpoint? {
        switch self {
        case .gemini: nil
        case .openAI: OpenAIModel.defaultEndpoint
        case .groq: GroqModel.defaultEndpoint
        case .doubao: DoubaoModel.defaultEndpoint
        case .deepSeek: DeepSeekModel.defaultEndpoint
        case .glmChina: GLMModel.endpoint(region: .china)
        case .glmInternational: GLMModel.endpoint(region: .international)
        case .kimiChina: KimiModel.endpoint(region: .china)
        case .kimiInternational: KimiModel.endpoint(region: .international)
        }
    }

    private var catalog: (type: any LLMModelPreset.Type, prefix: String) {
        switch self {
        case .gemini: (GeminiModel.self, "gemini-")
        case .openAI: (OpenAIModel.self, "gpt-")
        case .groq: (GroqModel.self, "openai/gpt-oss-")
        case .doubao: (DoubaoModel.self, "doubao-")
        case .deepSeek: (DeepSeekModel.self, "deepseek-")
        case .glmChina, .glmInternational: (GLMModel.self, "glm-")
        case .kimiChina, .kimiInternational: (KimiModel.self, "kimi-")
        }
    }

    /// Checks the actual catalog type as well as the provider key. Supplying
    /// another catalog under a supported key never makes it eligible.
    public func supports(_ type: (some LLMModelPreset).Type) -> Bool {
        type == catalog.type
    }

    /// Current presets plus compatible additions for this endpoint only.
    /// Use these values for typed selections. For feed display names, use `models(from:)`.
    public func models<Model: LLMModelPreset>(for type: Model.Type, from snapshot: LLMModelFeed.Snapshot? = nil) -> [Model] {
        guard supports(type) else { return [] }
        return type.current + (snapshot?.additions(for: type, provider: rawValue) ?? [])
    }

    /// Model details for a picker. Only validated additions can take a name
    /// from the feed. Built-in names always win, and unnamed IDs show as-is.
    public func models(from snapshot: LLMModelFeed.Snapshot? = nil) -> [LLMModelInfo] {
        func details(_ type: (some LLMModelPreset).Type) -> [LLMModelInfo] {
            let names = snapshot?.displayNames[rawValue]
            return models(for: type, from: snapshot).map { model in
                guard model.isCustom, let name = names?[model.modelID] else { return model.info }
                return .custom(model.modelID, displayName: name)
            }
        }
        return details(catalog.type)
    }

    /// Each supported endpoint accepts its own direct model IDs. An ID from
    /// a different provider or a router path cannot be imported under this key.
    fileprivate func accepts(_ id: String) -> Bool {
        let prefix = catalog.prefix
        // Groq uses a namespaced ID. Allow its known prefix but no further path.
        guard id.hasPrefix(prefix), id != prefix, !id.contains(":"), !id.dropFirst(prefix.count).contains("/") else { return false }
        return self != .openAI || !id.hasPrefix("gpt-oss-")
    }
}

public extension LLMModelPreset {
    /// Whether this catalog has a supported app import endpoint.
    static var isSupported: Bool {
        LLMSupportedProvider.allCases.contains { $0.supports(Self.self) }
    }
}

public extension LLMModelFeed.Snapshot {
    /// New IDs for a supported catalog and region. The same checks apply to
    /// local, downloaded and cached snapshots, including older all-provider feeds.
    func additions<Model: LLMModelPreset>(for type: Model.Type, provider: String) -> [Model] {
        guard let supported = LLMSupportedProvider(rawValue: provider), supported.supports(type) else { return [] }
        return catalogAdditions(for: type, provider: provider).filter { supported.accepts($0.modelID) }
    }
}
