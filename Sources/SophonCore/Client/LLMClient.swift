//
//  LLMClient.swift
//  SophonCore
//
//  The cross-provider client surface: one-call structured and plain-text
//  generation plus live model listing. Apps that let users pick a provider can
//  hold `any LLMClient`; the provider-specific builders and `send` closures
//  stay on the concrete clients.
//

import Foundation

/// A model the provider currently serves, as reported by its listing endpoint.
public struct LLMRemoteModel: Sendable, Hashable, Identifiable {
    /// The model ID, as a request names it.
    public let id: String
    /// The provider's display name for the model, when it sends one.
    public let displayName: String?
    /// The most tokens a request may carry, when the listing says.
    public let inputTokenLimit: Int?
    /// The most tokens a response may carry, when the listing says.
    public let outputTokenLimit: Int?

    public init(id: String, displayName: String? = nil, inputTokenLimit: Int? = nil, outputTokenLimit: Int? = nil) {
        self.id = id
        self.displayName = displayName
        self.inputTokenLimit = inputTokenLimit
        self.outputTokenLimit = outputTokenLimit
    }
}

/// The calls every provider client answers, for apps that let the user pick
/// a provider and hold `any LLMClient`.
@MainActor
public protocol LLMClient: AnyObject, Sendable {
    /// Human-readable provider (or endpoint) name, for pickers and logs.
    var providerDisplayName: String { get }
    /// The model ID the next request will target.
    var currentModelID: String { get }

    /// The stored API key, or nil when absent or unreadable.
    func loadAPIKey() -> String?

    /// One-call structured generation: prompt (+ optional media parts) in,
    /// decoded result out. Loads the API key itself.
    func generateStructured<T: Decodable>(
        _ type: T.Type,
        label: String,
        prompt: String,
        parts: [LLMPart],
        schema: LLMSchema?,
        temperature: Double,
        retryPolicy: LLMRetryPolicy?
    ) async throws -> T

    /// One-call plain-text generation over explicit role-tagged messages.
    func generateText(
        label: String,
        contents: [LLMMessage],
        temperature: Double,
        retryPolicy: LLMRetryPolicy?
    ) async throws -> String

    /// The models the provider serves right now, from its listing endpoint.
    func listModels() async throws -> [LLMRemoteModel]
}

public extension LLMClient {
    /// `generateStructured` with the defaults the concrete clients use: no
    /// media parts, no schema, a low temperature, the configured retry policy.
    func generateStructured<T: Decodable>(
        _ type: T.Type,
        label: String,
        prompt: String,
        parts: [LLMPart] = [],
        schema: LLMSchema? = nil,
        temperature: Double = 0.1
    ) async throws -> T {
        try await generateStructured(type, label: label, prompt: prompt, parts: parts, schema: schema, temperature: temperature, retryPolicy: nil)
    }

    /// `generateText` with the defaults the concrete clients use: a
    /// conversational temperature, the configured retry policy.
    func generateText(label: String, contents: [LLMMessage], temperature: Double = 0.3) async throws -> String {
        try await generateText(label: label, contents: contents, temperature: temperature, retryPolicy: nil)
    }
}
