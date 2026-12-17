//
//  OpenAICompatibleConfiguration.swift
//  SophonOpenAI
//
//  Per-app configuration for an `OpenAICompatibleClient`. Apps construct one
//  per provider (typically as a static extension) and keep a single shared
//  client built from it; every app-specific string lives here, not in the
//  package. Defaults keys derive from the endpoint's key prefix.
//

import Foundation
import SophonCore

/// Per-app configuration for an `OpenAICompatibleClient`: Keychain account,
/// endpoint, defaults keys, model roster, timeouts, and retry policy.
public struct OpenAICompatibleConfiguration<Model: OpenAICompatibleModel>: Sendable, LLMProviderConfiguration {
    /// Keychain account the API key is stored under. Region variants of one
    /// provider each need their own.
    public var keychainAccount: String
    /// Where requests go, and in which dialect.
    public var endpoint: OpenAIEndpoint
    /// UserDefaults key of the user's feature toggle.
    public var enabledDefaultsKey: String
    /// UserDefaults key of the selected model's storage key.
    public var modelDefaultsKey: String
    /// UserDefaults key of a custom model ID.
    public var customModelDefaultsKey: String
    /// `UserDefaults` is documented thread-safe but not marked `Sendable`, so
    /// this one property opts out of the check; the rest stay checked.
    public nonisolated(unsafe) var defaults: UserDefaults
    /// Model for new installs with no stored selection. Defaults to the
    /// catalog's `recommendedDefault`, so a Sophon update moves it.
    public var defaultModel: Model
    /// Stable safety net when a selected model is retired. Defaults to the
    /// catalog's `recommendedFallback`.
    public var fallbackModel: Model
    /// The presets this app offers. Defaults to the catalog's `current`.
    public var availableModels: [Model]
    /// Output-token ceiling per request (`max_output_tokens` on the Responses
    /// API, `max_completion_tokens` / `max_tokens` on Chat Completions).
    public var maxOutputTokens: Int
    /// Per-request inactivity timeout (seconds).
    public var requestTimeout: TimeInterval
    /// Overall ceiling for a single request including the upload (seconds).
    public var resourceTimeout: TimeInterval
    /// How failed requests are retried unless a call names its own policy.
    public var retryPolicy: LLMRetryPolicy
    /// Cap on images per request; `encodeImages` drops extras with a warning log.
    public var maxImages: Int
    /// Whether the Responses API keeps each response for later retrieval
    /// (`store`). Off by default: the API's own default keeps responses for
    /// 30 days, and nothing in Sophon reads them back. No effect on Chat
    /// Completions endpoints.
    public var storesResponses: Bool
    /// App attribution some gateways ask for (OpenRouter's `X-Title`); sent only when set.
    public var appName: String?
    /// App attribution (`HTTP-Referer`). Only HTTP(S) URLs without credentials, query or fragment are sent.
    public var appURL: URL?

    public init(
        keychainAccount: String,
        endpoint: OpenAIEndpoint = Model.defaultEndpoint,
        enabledDefaultsKey: String? = nil,
        modelDefaultsKey: String? = nil,
        customModelDefaultsKey: String? = nil,
        defaults: UserDefaults = .standard,
        defaultModel: Model = Model.recommendedDefault,
        fallbackModel: Model = Model.recommendedFallback,
        availableModels: [Model] = Model.current,
        maxOutputTokens: Int = 16000,
        requestTimeout: TimeInterval = 120,
        resourceTimeout: TimeInterval = 180,
        retryPolicy: LLMRetryPolicy = .default,
        maxImages: Int = 6,
        storesResponses: Bool = false,
        appName: String? = nil,
        appURL: URL? = nil
    ) {
        self.keychainAccount = keychainAccount
        self.endpoint = endpoint
        self.enabledDefaultsKey = enabledDefaultsKey ?? endpoint.enabledDefaultsKey
        self.modelDefaultsKey = modelDefaultsKey ?? endpoint.modelDefaultsKey
        self.customModelDefaultsKey = customModelDefaultsKey ?? endpoint.customModelDefaultsKey
        self.defaults = defaults
        self.defaultModel = defaultModel
        self.fallbackModel = fallbackModel
        self.availableModels = availableModels
        self.maxOutputTokens = maxOutputTokens
        self.requestTimeout = requestTimeout
        self.resourceTimeout = resourceTimeout
        self.retryPolicy = retryPolicy
        self.maxImages = maxImages
        self.storesResponses = storesResponses
        self.appName = appName
        self.appURL = appURL
    }

    /// The model store this configuration describes.
    public var modelStore: LLMModelStore<Model> {
        LLMModelStore(
            defaults: defaults,
            modelDefaultsKey: modelDefaultsKey,
            customModelDefaultsKey: customModelDefaultsKey,
            defaultModel: defaultModel,
            fallbackModel: fallbackModel,
            availableModels: availableModels
        )
    }
}
