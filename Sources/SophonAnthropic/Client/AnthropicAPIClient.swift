//
//  AnthropicAPIClient.swift
//  SophonAnthropic
//
//  Networking layer for Messages API calls: request building, policy-driven
//  retry via the shared `LLMRetryLoop` (backoff, Retry-After, overload,
//  retired-model fallback, image downscale), structured/plain-text decoding
//  with brace repair for responses that end early without a truncation
//  signal, and live model listing.
//

import Foundation
import SophonCore

/// The Claude client: one-call generation, closure-based sends for requests
/// the app builds itself, and live model listing.
@MainActor
public final class AnthropicAPIClient: LLMClient {
    public let configuration: AnthropicClientConfiguration
    public let modelStore: AnthropicModelStore
    private let transport: LLMClientSession
    /// Models Claude reported retired to this client (see
    /// `LLMModelStore.recordRetirement(of:retired:)`).
    private var retiredModelIDs: Set<String> = []

    /// Build a client from a configuration. Pass a custom `session` to add
    /// debug network logging or, in tests, a `URLProtocol` mock; nil builds an
    /// ephemeral one from the configuration's timeouts (no URL cache or
    /// cookie storage, so a cached `GET /models` can never go stale).
    public init(configuration: AnthropicClientConfiguration, session: URLSession? = nil) {
        self.configuration = configuration
        modelStore = configuration.modelStore
        transport = LLMClientSession(injected: session, requestTimeout: configuration.requestTimeout, resourceTimeout: configuration.resourceTimeout)
    }

    public var providerDisplayName: String { Self.providerName }

    public var currentModelID: String { modelStore.current.modelID }

    private static let providerName = "Claude"

    // MARK: - API Key

    public func loadAPIKey() -> String? {
        configuration.loadAPIKey()
    }

    /// The stored key, or `apiKeyMissing` / `apiKeyInaccessible` (locked Keychain).
    private func requireAPIKey() throws -> String {
        try Self.apiKey(from: configuration.apiKeyStatus())
    }

    /// The key a Keychain read found, or the error for why there is none.
    nonisolated static func apiKey(from status: LLMAPIKeyStatus) throws -> String {
        try status.requireKey(missing: { AnthropicError.apiKeyMissing }, inaccessible: AnthropicError.apiKeyInaccessible)
    }

    // MARK: - Request Building & Execution

    /// Build a single-turn request. Media parts (images, PDFs) go before the
    /// instruction text so the model reads the prompt in the context of the
    /// already-ingested documents. Body encoding runs on the caller's
    /// executor; the `generate*` conveniences encode off-main instead.
    public func buildRequest(
        parts: [LLMPart] = [],
        promptText: String,
        apiKey: String,
        modelID: String? = nil,
        responseSchema: LLMSchema? = nil,
        temperature: Double = 0.1
    ) throws -> URLRequest {
        try buildMultiTurnRequest(
            contents: [LLMMessage(parts: parts + [.text(promptText)], role: .user)],
            apiKey: apiKey,
            modelID: modelID,
            responseSchema: responseSchema,
            temperature: temperature
        )
    }

    /// Build a multi-turn request from explicit role-tagged messages.
    public func buildMultiTurnRequest(
        contents: [LLMMessage],
        apiKey: String,
        modelID: String? = nil,
        responseSchema: LLMSchema? = nil,
        temperature: Double = 0.3
    ) throws -> URLRequest {
        var request = try makeMessagesRequest(apiKey: apiKey)
        let body = try makeBody(contents: contents, modelID: modelID, responseSchema: responseSchema, temperature: temperature)
        request.httpBody = try LLMHTTP.makeBodyEncoder().encode(body)
        return request
    }

    /// The request body for the resolved model. Throws, before anything is
    /// sent, for a conversation that would end on an assistant turn when the
    /// model rejects a prefilled reply (Claude 4.6 and later answer it with a
    /// 400): `emptyInput` when the caller's last user turn had nothing to
    /// send, `invalidRequest` when the caller's conversation ends that way.
    private func makeBody(
        contents: [LLMMessage],
        modelID: String?,
        responseSchema: LLMSchema?,
        temperature: Double,
        expectsJSON: Bool = false
    ) throws -> AnthropicRequest {
        let resolvedModelID = modelID ?? modelStore.current.modelID
        let preset = AnthropicModel.allStandardCases.first { $0.modelID == resolvedModelID } ?? .custom(resolvedModelID)
        let logModelID = preset.isCustom ? "custom" : resolvedModelID
        if contents.contains(where: { ($0.role == .system || $0.role == .assistant) && $0.parts.contains(where: \.isMedia) }) {
            SophonLog.warning(.anthropic, "Claude: media parts in system and assistant messages are dropped; images and documents go in user turns only")
        }
        if let effort = configuration.effort, !preset.supportedEfforts.contains(effort) {
            SophonLog.once(
                "anthropic.effort.\(logModelID).\(effort.rawValue)",
                .warning,
                .anthropic,
                "Claude: \(logModelID) does not take effort '\(effort.rawValue)'; requests to it leave it out"
            )
        }
        let body = AnthropicRequest.make(
            modelID: resolvedModelID,
            messages: contents,
            maxTokens: configuration.maxOutputTokens,
            temperature: configuration.apiVersion < "2026-10-21" && preset.info.supportsTemperature ? temperature : nil,
            schema: responseSchema,
            effort: configuration.effort,
            supportedEfforts: preset.supportedEfforts,
            expectsJSON: expectsJSON
        )
        if body.undecodableDocumentCount > 0 {
            SophonLog.warning(.anthropic, "Claude: dropped \(body.undecodableDocumentCount) plain-text document(s) that are not base64 of UTF-8 text")
        }
        if let trailing = body.trailingAssistantTurn, !preset.acceptsPrefill {
            let error: AnthropicError = switch trailing {
            case .droppedUserTurn:
                .emptyInput
            case .fromConversation:
                .invalidRequest("The conversation ends on an assistant turn, which \(resolvedModelID) does not accept; end it on a user turn")
            }
            SophonLog.warning(.anthropic, "Claude: \(logModelID) does not accept a conversation that ends on an assistant turn; the request is not sent")
            throw error
        }
        return body
    }

    /// JSON-encode a request body off the calling executor. Multi-image bodies
    /// run to tens of megabytes of base64 text, and escaping them is measurable
    /// main-thread work.
    @concurrent
    nonisolated static func encodeBody(_ body: AnthropicRequest) async throws -> Data {
        try LLMHTTP.makeBodyEncoder().encode(body)
    }

    private func makeMessagesRequest(apiKey: String) throws -> URLRequest {
        try makeBaseRequest(apiKey: apiKey, url: endpointURL(path: "messages"), method: "POST")
    }

    private func makeListRequest(apiKey: String, afterID: String?) throws -> URLRequest {
        let base = try endpointURL(path: "models")
        guard var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            throw AnthropicError.invalidEndpoint(LLMHTTP.endpointDescription(configuration.apiBaseURL))
        }
        var items = [URLQueryItem(name: "limit", value: "1000")]
        if let afterID { items.append(URLQueryItem(name: "after_id", value: afterID)) }
        components.queryItems = items
        guard let url = components.url else { throw AnthropicError.invalidEndpoint(LLMHTTP.endpointDescription(configuration.apiBaseURL)) }
        return try makeBaseRequest(apiKey: apiKey, url: url, method: "GET")
    }

    /// `path` under the base URL. A base with a query or a fragment is
    /// refused rather than spliced: appending to its string would carry the
    /// path into the query (`/v1?x=y` would ask for `/v1` with `x=y/messages`).
    private func endpointURL(path: String) throws -> URL {
        guard let base = URL(string: configuration.apiBaseURL), LLMHTTP.isUsableEndpoint(base),
              base.query() == nil, base.fragment() == nil else {
            throw AnthropicError.invalidEndpoint(LLMHTTP.endpointDescription(configuration.apiBaseURL))
        }
        return base.appending(path: path)
    }

    private func makeBaseRequest(apiKey: String, url: URL, method: String) throws -> URLRequest {
        // Keep the key in a header. A transport error can include the entire failing URL.
        guard LLMHTTP.isUsableEndpoint(url) else {
            throw AnthropicError.invalidEndpoint(LLMHTTP.endpointDescription(url.absoluteString))
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        // On the request too: an injected session carries its own timeouts.
        request.timeoutInterval = configuration.requestTimeout
        for (field, value) in configuration.extraHeaders {
            request.setValue(value, forHTTPHeaderField: field)
        }
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue(configuration.apiVersion, forHTTPHeaderField: "anthropic-version")
        return request
    }

    /// Runs the request. A cancelled request throws `CancellationError`; any
    /// other transport failure throws `AnthropicError.requestFailed`.
    public func performRequest(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await LLMHTTP.perform(
            request,
            session: transport.session,
            providerName: Self.providerName,
            category: .anthropic,
            requestFailed: { AnthropicError.requestFailed($0) },
            invalidResponse: { AnthropicError.invalidResponse(.notHTTP) }
        )
    }

    // MARK: - Retry-Aware Send

    /// Send a structured (JSON) request with automatic transient-error retry and model fallback.
    /// `buildRequest` is invoked once per attempt with the variant (image size + model ID) the
    /// retry loop wants for that attempt, so a retry can re-encode smaller images or swap models.
    /// Errors the closure throws that are not `AnthropicError` propagate as-is, without retry.
    public func send<T: Decodable>(
        _ type: T.Type,
        label: String,
        retryPolicy: LLMRetryPolicy? = nil,
        buildRequest: (LLMRequestVariant) async throws -> URLRequest
    ) async throws -> T {
        try await sendWithRetry(label: label, policy: retryPolicy ?? configuration.retryPolicy, canDownscaleImages: true, buildRequest: buildRequest) { data, response, requestedModelID in
            try self.decodeResponse(type, data: data, httpResponse: response, label: label, requestedModelID: requestedModelID)
        }
    }

    /// Send a multi-turn / plain-text request with the same retry behavior.
    public func sendPlainText(
        label: String,
        retryPolicy: LLMRetryPolicy? = nil,
        buildRequest: (LLMRequestVariant) async throws -> URLRequest
    ) async throws -> String {
        try await sendWithRetry(label: label, policy: retryPolicy ?? configuration.retryPolicy, canDownscaleImages: true, buildRequest: buildRequest) { data, response, requestedModelID in
            try self.extractPlainTextResponse(data: data, httpResponse: response, requestedModelID: requestedModelID)
        }
    }

    // MARK: - Conveniences

    /// One-call structured generation: prompt (+ optional media parts) in,
    /// decoded result out. Loads the API key itself and encodes the request body
    /// off-main. The parts are pre-encoded, so an oversized request fails at
    /// once rather than re-sending the same body. The response is JSON with or
    /// without a schema: without one the prompt asks for it.
    public func generateStructured<T: Decodable>(
        _ type: T.Type,
        label: String,
        prompt: String,
        parts: [LLMPart] = [],
        schema: LLMSchema? = nil,
        temperature: Double = 0.1,
        retryPolicy: LLMRetryPolicy? = nil
    ) async throws -> T {
        try await generateStructured(type, label: label, prompt: prompt, parts: parts, schema: schema, temperature: temperature, retryPolicy: retryPolicy, apiKey: requireAPIKey())
    }

    /// One-call plain-text generation over explicit role-tagged messages
    /// (multi-turn conversations, free-form reports). Encodes the request body
    /// off-main.
    public func generateText(
        label: String,
        contents: [LLMMessage],
        temperature: Double = 0.3,
        retryPolicy: LLMRetryPolicy? = nil
    ) async throws -> String {
        try await generateText(label: label, contents: contents, temperature: temperature, retryPolicy: retryPolicy, apiKey: requireAPIKey())
    }

    /// `generateStructured` with the key handed in, so tests reach the path
    /// without a Keychain.
    func generateStructured<T: Decodable>(
        _ type: T.Type,
        label: String,
        prompt: String,
        parts: [LLMPart],
        schema: LLMSchema?,
        temperature: Double,
        retryPolicy: LLMRetryPolicy?,
        apiKey: String
    ) async throws -> T {
        try await sendWithRetry(label: label, policy: retryPolicy ?? configuration.retryPolicy, canDownscaleImages: false, buildRequest: { [self] variant in
            var request = try makeMessagesRequest(apiKey: apiKey)
            let body = try makeBody(
                contents: [LLMMessage(parts: parts + [.text(prompt)], role: .user)],
                modelID: variant.modelID,
                responseSchema: schema,
                temperature: temperature,
                expectsJSON: true
            )
            request.httpBody = try await Self.encodeBody(body)
            return request
        }, decode: { data, response, requestedModelID in
            try self.decodeResponse(type, data: data, httpResponse: response, label: label, requestedModelID: requestedModelID)
        })
    }

    /// `generateText` with the key handed in, so tests reach the path without a Keychain.
    func generateText(
        label: String,
        contents: [LLMMessage],
        temperature: Double,
        retryPolicy: LLMRetryPolicy?,
        apiKey: String
    ) async throws -> String {
        try await sendWithRetry(label: label, policy: retryPolicy ?? configuration.retryPolicy, canDownscaleImages: false, buildRequest: { [self] variant in
            var request = try makeMessagesRequest(apiKey: apiKey)
            let body = try makeBody(contents: contents, modelID: variant.modelID, responseSchema: nil, temperature: temperature)
            request.httpBody = try await Self.encodeBody(body)
            return request
        }, decode: { data, response, requestedModelID in
            try self.extractPlainTextResponse(data: data, httpResponse: response, requestedModelID: requestedModelID)
        })
    }

    private func sendWithRetry<R>(
        label: String,
        policy: LLMRetryPolicy,
        canDownscaleImages: Bool,
        buildRequest: (LLMRequestVariant) async throws -> URLRequest,
        decode: (Data, HTTPURLResponse, _ requestedModelID: String?) throws -> R
    ) async throws -> R {
        try await LLMRetryLoop.run(
            providerName: Self.providerName,
            label: label,
            policy: policy,
            initialModelID: modelStore.current.modelID,
            fallbackModelID: modelStore.resolvedFallback(avoiding: retiredModelIDs).modelID,
            canDownscaleImages: canDownscaleImages,
            category: .anthropic,
            logModelID: LLMModelStore<AnthropicModel>.logModelID,
            metadata: Self.responseMetadata,
            // The status an unknown model comes with.
            requestedModelOnStatuses: [404],
            buildRequest: buildRequest,
            perform: { request in try await self.performRequest(request) },
            decode: decode
        )
    }

    // MARK: - Model Listing

    /// The models the API serves right now (`GET /v1/models`). Pages through
    /// the listing; no retry.
    public func listModels() async throws -> [LLMRemoteModel] {
        try await listModels(apiKey: requireAPIKey())
    }

    /// `listModels()` with an explicit key, for callers that hold the key themselves.
    public func listModels(apiKey: String) async throws -> [LLMRemoteModel] {
        var models: [LLMRemoteModel] = []
        var afterID: String?
        var pagesFetched = 0
        repeat {
            let request = try makeListRequest(apiKey: apiKey, afterID: afterID)
            let (data, httpResponse) = try await performRequest(request)
            let page = try LLMDiagnostic.withRequest(request) {
                try throwForStatus(httpResponse, data: data, resetsRetiredModel: false)
                return try LLMHTTP.decodeBody(AnthropicModelListResponse.self, from: data, describing: "the Claude model list", status: httpResponse.statusCode, category: .anthropic) {
                    AnthropicError.invalidResponse(.undecodableModelList)
                }
            }
            models += (page.data ?? []).map(\.remoteModel)
            afterID = page.hasMore == true ? page.lastID : nil
            pagesFetched += 1
        } while afterID != nil && pagesFetched < Self.maxListPages
        SophonLog.info(.anthropic, "Claude: listed \(models.count) models")
        return models
    }

    private static let maxListPages = 10

    // MARK: - Response Parsing

    /// Decode a structured response. `requestedModelID` is the model the
    /// request named, when the caller knows it: an unknown-model answer resets
    /// the stored selection only when that is the model that failed. Without
    /// it the model is read from the API's message.
    public func decodeResponse<T: Decodable>(
        _ type: T.Type,
        data: Data,
        httpResponse: HTTPURLResponse,
        label: String,
        requestedModelID: String? = nil
    ) throws -> T {
        let responseText = try validatedText(data: data, httpResponse: httpResponse, requestedModelID: requestedModelID)
        return try LLMDecoding.decodeStructured(
            type,
            from: LLMJSONExtractor.extractJSON(from: responseText),
            responseText: responseText,
            providerName: Self.providerName,
            label: label,
            category: .anthropic,
            invalidResponse: { AnthropicError.invalidResponse(.schemaMismatch) }
        )
    }

    /// The response text. `requestedModelID` as in `decodeResponse`.
    public func extractPlainTextResponse(data: Data, httpResponse: HTTPURLResponse, requestedModelID: String? = nil) throws -> String {
        try validatedText(data: data, httpResponse: httpResponse, requestedModelID: requestedModelID)
    }

    /// Map HTTP status and body refusal/truncation states to `AnthropicError`,
    /// returning the response text when it carries some.
    private func validatedText(data: Data, httpResponse: HTTPURLResponse, requestedModelID: String?) throws -> String {
        try throwForStatus(httpResponse, data: data, resetsRetiredModel: true, requestedModelID: requestedModelID)

        let response = try LLMHTTP.decodeBody(
            AnthropicResponse.self, from: data, describing: "the Claude response", status: httpResponse.statusCode, category: .anthropic
        ) { AnthropicError.invalidResponse(.undecodableEnvelope) }

        // Read once, and only for a failure line: the loop's success line reads its own.
        lazy var metadata = Self.responseMetadata(data: data, response: httpResponse)
        func debugResponse(_ summary: String) {
            guard SophonLog.isLogging(.debug) else { return }
            guard LLMDiagnostic.allSafe(response.stopReason, response.stopDetails?.category, metadata.requestID) else { return }
            LLMDiagnostic.debugText(.anthropic, summary, response.extractedText)
        }
        if response.isRefusal {
            debugResponse("Claude refusal text")
            SophonLog.warning(.anthropic, "Claude refused the request\(response.stopDetails?.category.map { " (\(LLMDiagnostic.token($0)))" } ?? "")\(metadata.logSuffix)")
            throw AnthropicError.contentBlocked("refusal")
        }
        if response.isTruncated {
            debugResponse("Claude truncated response text")
            let reason = response.stopReason.map(LLMDiagnostic.token) ?? "max_tokens"
            SophonLog.warning(.anthropic, "Claude response truncated (\(reason)) at maxOutputTokens \(configuration.maxOutputTokens)\(metadata.logSuffix)")
            throw AnthropicError.responseTruncated
        }
        // A paused or tool-calling turn is not finished; its text is partial.
        if let reason = response.unexpectedStopReason {
            debugResponse("Claude unfinished response text")
            SophonLog.warning(.anthropic, "Claude response ended early (\(LLMDiagnostic.token(reason)))\(metadata.logSuffix)")
            throw AnthropicError.invalidResponse(.unexpectedFinish)
        }
        guard let text = response.extractedText, !text.isEmpty else {
            SophonLog.warning(.anthropic, "Claude response carried no text (stop reason: \(response.stopReason.map(LLMDiagnostic.token) ?? "none"))\(metadata.logSuffix)")
            throw AnthropicError.invalidResponse(.emptyText)
        }
        return text
    }

    /// Status mapping shared by generation and listing. Only a 404 whose body
    /// names the model counts as a retired model (a mistyped base URL also
    /// 404s, and must not reset the user's selection), and only the stored
    /// selection failing resets it.
    private func throwForStatus(_ httpResponse: HTTPURLResponse, data: Data, resetsRetiredModel: Bool, requestedModelID: String? = nil) throws {
        let status = httpResponse.statusCode
        guard !(200 ... 299).contains(status) else { return }
        let payload = AnthropicErrorBody.parse(data)
        let message = payload?.message ?? "HTTP \(status)"
        let requestID = LLMHTTP.requestID(in: httpResponse)
        if SophonLog.isLogging(.debug), LLMDiagnostic.allSafe(payload?.type, requestID),
           !["authentication_error", "permission_error", "invalid_api_key"].contains(payload?.type?.lowercased() ?? "") {
            LLMDiagnostic.debugError(.anthropic, "Claude API error details (HTTP \(status))", status: status, message: payload?.message, body: data)
        }
        let detail = LLMErrorDetail(
            providerMessage: payload?.message,
            retryAfter: LLMHTTP.retryAfterSeconds(from: httpResponse, cap: LLMRetryPolicy.delayCeiling),
            requestID: requestID
        )
        let errorType = payload?.type.map(LLMDiagnostic.token) ?? "no error body"
        let label = "HTTP \(status), \(errorType)\(requestID.map { ", request \(LLMDiagnostic.token($0))" } ?? "")"

        switch status {
        case 401, 403:
            // The error type goes to the log, never the message: a rejection
            // may quote what was sent.
            SophonLog.error(.anthropic, "Claude API key rejected (HTTP \(status), \(errorType))")
            throw AnthropicError.invalidAPIKey
        case 402:
            SophonLog.error(.anthropic, "Claude API reports a billing problem (\(label))")
            throw AnthropicError.insufficientQuota
        case 404:
            if resetsRetiredModel, let payload, payload.indicatesUnknownModel {
                try throwModelRetired(payload: payload, requestedModelID: requestedModelID)
            }
            SophonLog.error(.anthropic, "Claude API endpoint not found (\(label))")
            throw AnthropicError.serverError(404, detail)
        case 400:
            if payload?.indicatesInsufficientCredit == true {
                SophonLog.error(.anthropic, "Claude API reports an exhausted credit balance (\(label))")
                throw AnthropicError.insufficientQuota
            }
            SophonLog.error(.anthropic, "Claude API rejected the request (\(label))")
            throw AnthropicError.invalidRequest(message)
        case 413:
            SophonLog.warning(.anthropic, "Claude API request too large (\(label))")
            throw AnthropicError.requestTooLarge
        case 429:
            let wait = detail.retryAfter.map { String(format: "; the server asks for %.0fs", $0) } ?? ""
            SophonLog.warning(.anthropic, "Claude API rate limited (\(label))\(wait)")
            throw AnthropicError.rateLimited(detail)
        case 529:
            SophonLog.warning(.anthropic, "Claude API overloaded (\(label))")
            throw AnthropicError.overloaded
        default:
            SophonLog.error(.anthropic, "Claude API server error (\(label))")
            throw AnthropicError.serverError(status, detail)
        }
    }

    /// The failing model is the one the request named; when the caller could
    /// not say, the one the message names; when it names none, the stored
    /// selection. IDs are compared whole: "claude-opus-5" is not "claude-opus-5-5".
    private func throwModelRetired(payload: AnthropicErrorPayload, requestedModelID: String?) throws -> Never {
        let failing = requestedModelID ?? payload.namedModelID ?? modelStore.current.modelID
        let outcome = modelStore.applyRetirement(
            of: failing, retired: &retiredModelIDs, providerName: Self.providerName, verdict: "returned 404 (retired)", category: .anthropic
        )
        throw outcome == .pinned ? AnthropicError.pinnedModelRetired(failing) : AnthropicError.modelRetired(failing)
    }

    // MARK: - Logging

    /// The request ID (the `request-id` header) and token counts of a
    /// Messages response, for log lines.
    nonisolated static func responseMetadata(data: Data, response: HTTPURLResponse) -> LLMResponseMetadata {
        let usage = (try? JSONDecoder().decode(AnthropicResponseMetadata.self, from: data))?.usage
        return LLMResponseMetadata(
            requestID: LLMHTTP.requestID(in: response),
            inputTokens: usage?.inputTokens,
            outputTokens: usage?.outputTokens
        )
    }
}
