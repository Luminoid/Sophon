//
//  GeminiClientConfiguration.swift
//  SophonGemini
//
//  Per-app configuration for `GeminiAPIClient`. Apps construct one of these
//  (typically as a static extension) and keep a single shared client built
//  from it; every app-specific string lives here, not in the package. The
//  availability and API-key helpers (`isAvailable`, `hasAPIKey`, `saveAPIKey`,
//  `maskedAPIKeyDisplay`, ...) come from `LLMProviderConfiguration`.
//

import Foundation
import SophonCore

/// Per-app configuration for `GeminiAPIClient`: Keychain account, defaults
/// keys, model roster, base URL, timeouts, and retry policy.
public struct GeminiClientConfiguration: Sendable, LLMProviderConfiguration {
    /// Keychain account the API key is stored under (e.g. "com.example.geminiAPIKey").
    /// Apps migrating from a hand-rolled client must keep their existing value
    /// so users' saved keys survive.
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
    /// `GeminiModel.recommendedDefault`, so a Sophon update moves it.
    public var defaultModel: GeminiModel
    /// Stable safety net when a selected model is retired. Defaults to
    /// `GeminiModel.recommendedFallback`, a current GA model so the safety net
    /// itself can't 404. Expected to be in `availableModels`.
    public var fallbackModel: GeminiModel
    /// The presets this app offers. Defaults to `GeminiModel.current` (every
    /// non-deprecated preset). A stored model outside this list resolves
    /// through `GeminiModel.successor`, then `fallbackModel`; a `defaultModel`
    /// or `fallbackModel` outside it resolves to an offered preset (see
    /// `LLMModelStore`).
    public var availableModels: [GeminiModel]
    /// Base URL of the models collection; `<model>:generateContent` and the
    /// listing query are appended. Normalized to exactly one trailing slash,
    /// so both `.../v1beta/models` and `.../v1beta/models/` work. An http(s)
    /// URL must have a host and omit credentials, query and fragment.
    /// Invalid bases fail with `GeminiError.invalidEndpoint`.
    public var apiBaseURL: String {
        didSet { apiBaseURL = LLMHTTP.normalizedBaseURL(apiBaseURL) }
    }

    /// Output-token ceiling per request (`max_output_tokens`); nil leaves the
    /// model's own default.
    public var maxOutputTokens: Int?
    /// Per-request inactivity timeout (seconds).
    public var requestTimeout: TimeInterval
    /// Overall ceiling for a single request including the upload (seconds).
    public var resourceTimeout: TimeInterval
    /// How failed requests are retried unless a call names its own policy.
    public var retryPolicy: GeminiRetryPolicy
    /// Cap on images per request; `encodeImages` drops extras with a warning log
    /// (Gemini's inline budget is ~20 MB).
    public var maxImages: Int

    public init(
        keychainAccount: String,
        enabledDefaultsKey: String = "ai.geminiEnabled",
        modelDefaultsKey: String = "ai.geminiModel",
        customModelDefaultsKey: String = "ai.geminiCustomModel",
        defaults: UserDefaults = .standard,
        defaultModel: GeminiModel = .recommendedDefault,
        fallbackModel: GeminiModel = .recommendedFallback,
        availableModels: [GeminiModel] = GeminiModel.current,
        apiBaseURL: String = "https://generativelanguage.googleapis.com/v1beta/models/",
        maxOutputTokens: Int? = nil,
        requestTimeout: TimeInterval = 120,
        resourceTimeout: TimeInterval = 180,
        retryPolicy: GeminiRetryPolicy = .default,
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
        self.maxOutputTokens = maxOutputTokens
        self.requestTimeout = requestTimeout
        self.resourceTimeout = resourceTimeout
        self.retryPolicy = retryPolicy
        self.maxImages = maxImages
    }

    /// The model store this configuration describes.
    public var modelStore: GeminiModelStore {
        GeminiModelStore(configuration: self)
    }

    /// Central availability check: the settings toggle is on AND an API key is
    /// stored. The Gemini-named spelling of `isAvailable`.
    public var isGeminiAvailable: Bool {
        isAvailable
    }
}
