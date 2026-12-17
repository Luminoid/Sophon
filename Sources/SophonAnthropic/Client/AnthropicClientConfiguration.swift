//
//  AnthropicClientConfiguration.swift
//  SophonAnthropic
//
//  Per-app configuration for `AnthropicAPIClient`. Apps construct one of these
//  (typically as a static extension) and keep a single shared client built
//  from it; every app-specific string lives here, not in the package. The
//  availability and API-key helpers (`isAvailable`, `hasAPIKey`, `saveAPIKey`,
//  `maskedAPIKeyDisplay`, ...) come from `LLMProviderConfiguration`.
//

import Foundation
import SophonCore

/// Per-app configuration for `AnthropicAPIClient`: Keychain account, defaults
/// keys, model roster, base URL, timeouts, and retry policy.
public struct AnthropicClientConfiguration: Sendable, LLMProviderConfiguration {
    /// Keychain account the API key is stored under (e.g. "com.example.anthropicAPIKey").
    public var keychainAccount: String
    /// UserDefaults key of the user's feature toggle.
    public var enabledDefaultsKey: String
    /// UserDefaults key of the selected model's storage key.
    public var modelDefaultsKey: String
    /// UserDefaults key of a custom model ID.
    public var customModelDefaultsKey: String
    /// `UserDefaults` is documented thread-safe but not marked `Sendable`, so
    /// this one property opts out of the check; the rest stay checked.
    public nonisolated(unsafe) var defaults: UserDefaults
    /// Model for new installs with no stored selection. Defaults to
    /// `AnthropicModel.recommendedDefault`, so a Sophon update moves it.
    public var defaultModel: AnthropicModel
    /// Stable safety net when a selected model is retired. Expected to be in
    /// `availableModels`.
    public var fallbackModel: AnthropicModel
    /// The presets this app offers. Defaults to `AnthropicModel.current`. A
    /// `defaultModel` or `fallbackModel` outside it resolves to an offered
    /// preset (see `LLMModelStore`).
    public var availableModels: [AnthropicModel]
    /// Base URL of the API version; `messages` and `models` are appended.
    /// Normalized to exactly one trailing slash, so both `.../v1` and
    /// `.../v1/` work. An http(s) URL must have a host and omit credentials,
    /// query and fragment. Invalid bases fail with `AnthropicError.invalidEndpoint`.
    public var apiBaseURL: String {
        didSet { apiBaseURL = LLMHTTP.normalizedBaseURL(apiBaseURL) }
    }

    /// The `anthropic-version` header, a date in YYYY-MM-DD format. Starting
    /// with version 2026-10-21, the API rejects temperature on every model.
    public var apiVersion: String
    /// Required by the Messages API: the output-token ceiling per request.
    public var maxOutputTokens: Int
    /// Reasoning effort; nil leaves the model's default. Sent only to models
    /// that accept the level (`AnthropicModel.supportedEfforts`), so a
    /// fallback to a model without effort still answers.
    public var effort: AnthropicEffort?
    /// Headers added to every request, for example `anthropic-beta`.
    public var extraHeaders: [String: String]
    /// Per-request inactivity timeout (seconds).
    public var requestTimeout: TimeInterval
    /// Overall ceiling for a single request including the upload (seconds).
    public var resourceTimeout: TimeInterval
    /// How failed requests are retried unless a call names its own policy.
    public var retryPolicy: LLMRetryPolicy
    /// Cap on images per request; `encodeImages` drops extras with a warning log.
    public var maxImages: Int

    public init(
        keychainAccount: String,
        enabledDefaultsKey: String = "ai.anthropicEnabled",
        modelDefaultsKey: String = "ai.anthropicModel",
        customModelDefaultsKey: String = "ai.anthropicCustomModel",
        defaults: UserDefaults = .standard,
        defaultModel: AnthropicModel = .recommendedDefault,
        fallbackModel: AnthropicModel = .recommendedFallback,
        availableModels: [AnthropicModel] = AnthropicModel.current,
        apiBaseURL: String = "https://api.anthropic.com/v1/",
        apiVersion: String = "2023-06-01",
        maxOutputTokens: Int = 16000,
        effort: AnthropicEffort? = nil,
        extraHeaders: [String: String] = [:],
        requestTimeout: TimeInterval = 120,
        resourceTimeout: TimeInterval = 180,
        retryPolicy: LLMRetryPolicy = .default,
        maxImages: Int = 6
    ) {
        self.keychainAccount = keychainAccount
        self.enabledDefaultsKey = enabledDefaultsKey
        self.modelDefaultsKey = modelDefaultsKey
        self.customModelDefaultsKey = customModelDefaultsKey
        self.defaults = defaults
        self.defaultModel = defaultModel
        self.fallbackModel = fallbackModel
        self.availableModels = availableModels
        self.apiBaseURL = LLMHTTP.normalizedBaseURL(apiBaseURL)
        self.apiVersion = apiVersion
        self.maxOutputTokens = maxOutputTokens
        self.effort = effort
        self.extraHeaders = extraHeaders
        self.requestTimeout = requestTimeout
        self.resourceTimeout = resourceTimeout
        self.retryPolicy = retryPolicy
        self.maxImages = maxImages
    }

    /// The model store this configuration describes.
    public var modelStore: AnthropicModelStore {
        AnthropicModelStore(
            defaults: defaults,
            modelDefaultsKey: modelDefaultsKey,
            customModelDefaultsKey: customModelDefaultsKey,
            defaultModel: defaultModel,
            fallbackModel: fallbackModel,
            availableModels: availableModels
        )
    }
}
