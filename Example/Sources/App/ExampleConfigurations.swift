//
//  ExampleConfigurations.swift
//  SophonExample
//
//  The example app's Sophon wiring for the providers with their own wire
//  protocol: one configuration and one shared client each, plus the URL
//  session every client in the app shares. Real apps do exactly this for the
//  providers they ship, with their own Keychain accounts, model catalogs, and
//  retry policies. Logging is not part of a configuration: SophonLog is set
//  once for the whole package (see ExampleLog). The OpenAI-compatible clients
//  are built in ExampleProviders.
//

import Foundation
import SophonAnthropic
import SophonCore
import SophonGemini

// MARK: - Session

enum ExampleSession {
    /// The configurations' default timeouts, in seconds. Each client also
    /// sets its request timeout on the request itself.
    private static let requestTimeout: TimeInterval = 120
    private static let resourceTimeout: TimeInterval = 180

    /// One session for every client. A client that is handed none builds its
    /// own, and the app offers fourteen clients while it talks to one
    /// provider at a time.
    static let shared = LLMHTTP.makeSession(requestTimeout: requestTimeout, resourceTimeout: resourceTimeout)
}

// MARK: - Gemini

extension GeminiClientConfiguration {
    /// Everything but the Keychain account is a package default: Sophon's
    /// recommended default and fallback models, every current preset,
    /// `.default` retry policy, `ai.*` UserDefaults keys.
    static let example = GeminiClientConfiguration(
        keychainAccount: "dev.luminoid.sophon.example.geminiAPIKey"
    )
}

extension GeminiAPIClient {
    static let shared = GeminiAPIClient(configuration: .example, session: ExampleSession.shared)
}

// MARK: - Anthropic

extension AnthropicClientConfiguration {
    static let example = AnthropicClientConfiguration(
        keychainAccount: "dev.luminoid.sophon.example.anthropicAPIKey"
    )
}

extension AnthropicAPIClient {
    static let shared = AnthropicAPIClient(configuration: .example, session: ExampleSession.shared)
}
