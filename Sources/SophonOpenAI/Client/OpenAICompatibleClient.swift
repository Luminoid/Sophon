//
//  OpenAICompatibleClient.swift
//  SophonOpenAI
//
//  Networking layer for OpenAI and every OpenAI-compatible endpoint: request
//  building for both wire formats, policy-driven retry via the shared
//  `LLMRetryLoop`, structured/plain-text decoding with brace repair for
//  responses that end early without a truncation signal, and live model
//  listing. Generic over the provider's catalog.
//

import Foundation
import SophonCore

/// The client for OpenAI and every OpenAI-compatible endpoint: one-call
/// generation, closure-based sends for requests the app builds itself, and
/// live model listing.
@MainActor
public final class OpenAICompatibleClient<Model: OpenAICompatibleModel>: LLMClient {
    public let configuration: OpenAICompatibleConfiguration<Model>
    public let modelStore: LLMModelStore<Model>
    private let transport: LLMClientSession
    /// Separate clients, including the two Kimi regions, never share context.
    private let conversationOwner = UUID()
    /// Models the provider reported retired to this client (see
    /// `LLMModelStore.recordRetirement(of:retired:)`).
    private var retiredModelIDs: Set<String> = []

    /// Build a client from a configuration. Pass a custom `session` to add
    /// debug network logging or, in tests, a `URLProtocol` mock; nil builds an
    /// ephemeral one from the configuration's timeouts (no URL cache or
    /// cookie storage, so a cached `GET /models` can never go stale).
    public init(configuration: OpenAICompatibleConfiguration<Model>, session: URLSession? = nil) {
        self.configuration = configuration
        modelStore = configuration.modelStore
        transport = LLMClientSession(injected: session, requestTimeout: configuration.requestTimeout, resourceTimeout: configuration.resourceTimeout)
    }

    public var providerDisplayName: String { configuration.endpoint.displayName }

    public var currentModelID: String { modelStore.current.modelID }

    private var endpoint: OpenAIEndpoint { configuration.endpoint }

    // MARK: - API Key

    public func loadAPIKey() -> String? {
        configuration.loadAPIKey()
    }

    /// The stored key, or `apiKeyMissing` / `apiKeyInaccessible` (locked Keychain).
    private func requireAPIKey() throws -> String {
        try Self.apiKey(from: configuration.apiKeyStatus(), provider: providerDisplayName)
    }

    /// The key a Keychain read found, or the error for why there is none.
    nonisolated static func apiKey(from status: LLMAPIKeyStatus, provider: String) throws -> String {
        try status.requireKey(missing: { OpenAIError.apiKeyMissing(provider: provider) }, inaccessible: OpenAIError.apiKeyInaccessible)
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
        var request = try makeBaseRequest(apiKey: apiKey, path: endpoint.wireFormat.generationPath, method: "POST")
        let plan = makePlan(contents: contents, modelID: modelID, responseSchema: responseSchema, temperature: temperature)
        request.httpBody = try LLMHTTP.makeBodyEncoder().encode(OpenAIRequestMapper.body(for: plan))
        return request
    }

    private func makePlan(
        contents: [LLMMessage],
        modelID: String?,
        responseSchema: LLMSchema?,
        temperature: Double,
        expectsJSON: Bool = false
    ) -> OpenAIRequestPlan {
        let resolvedModelID = modelID ?? modelStore.current.modelID
        let preset = Model.allStandardCases.first { $0.modelID == resolvedModelID } ?? Model.custom(resolvedModelID)
        if contents.contains(where: { ($0.role == .system || $0.role == .assistant) && $0.parts.contains(where: \.isMedia) }) {
            SophonLog.warning(.openAI, "\(providerDisplayName): media parts in system and assistant messages are dropped; both wire formats carry text only there")
        }
        return OpenAIRequestPlan(
            endpoint: endpoint,
            modelID: resolvedModelID,
            messages: contents,
            temperature: preset.info.supportsTemperature ? temperature : nil,
            maxOutputTokens: configuration.maxOutputTokens,
            schema: responseSchema,
            chatProvider: .init(Model.self),
            expectsJSON: expectsJSON,
            storesResponses: configuration.storesResponses,
            continuationOwner: Model.self == KimiModel.self && resolvedModelID.hasPrefix("kimi-k3") ? conversationOwner : nil
        )
    }

    /// JSON-encode a request body off the calling executor. Multi-image bodies
    /// run to tens of megabytes of base64 text, and escaping them is measurable
    /// main-thread work.
    @concurrent
    nonisolated static func encodeBody(_ plan: OpenAIRequestPlan) async throws -> Data {
        try LLMHTTP.makeBodyEncoder().encode(OpenAIRequestMapper.body(for: plan))
    }

    private func makeBaseRequest(apiKey: String, path: String, method: String) throws -> URLRequest {
        // The key rides in a header, never in the URL: NSURLError userInfo
        // embeds the failing URL verbatim, so a query-string key would leak
        // into every transport-error log.
        let url = endpoint.url(path: path)
        guard LLMHTTP.isUsableEndpoint(url), url.query() == nil, url.fragment() == nil else {
            throw OpenAIError.invalidEndpoint(LLMHTTP.endpointDescription(url.absoluteString))
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        // On the request too: an injected session carries its own timeouts.
        request.timeoutInterval = configuration.requestTimeout
        // Extra headers first: header names compare case-insensitively, and an
        // endpoint's extras must never replace the content type or the key.
        for (field, value) in endpoint.extraHeaders {
            request.setValue(value, forHTTPHeaderField: field)
        }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(endpoint.authorizationValuePrefix + apiKey, forHTTPHeaderField: endpoint.authorizationHeaderField)
        if let appName = configuration.appName {
            request.setValue(appName, forHTTPHeaderField: "X-Title")
        }
        if let appURL = configuration.appURL, LLMHTTP.isUsableEndpoint(appURL), appURL.query() == nil, appURL.fragment() == nil {
            request.setValue(appURL.absoluteString, forHTTPHeaderField: "HTTP-Referer")
        }
        return request
    }

    /// Runs the request. A cancelled request throws `CancellationError`; any
    /// other transport failure throws `OpenAIError.requestFailed`.
    public func performRequest(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await LLMHTTP.perform(
            request,
            session: transport.session,
            providerName: providerDisplayName,
            category: .openAI,
            requestFailed: { OpenAIError.requestFailed($0) },
            invalidResponse: { OpenAIError.invalidResponse(.notHTTP) }
        )
    }

    // MARK: - Retry-Aware Send

    /// Send a structured (JSON) request with automatic transient-error retry and model fallback.
    /// `buildRequest` is invoked once per attempt with the variant (image size + model ID) the
    /// retry loop wants for that attempt, so a retry can re-encode smaller images or swap models.
    /// Errors the closure throws that are not `OpenAIError` propagate as-is, without retry.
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
    /// without a schema: without one the request asks for JSON mode.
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

    /// Keep the returned turn in memory for subsequent requests through this
    /// client. Only its visible text is part of LLMMessage's JSON encoding.
    public func generateReply(label: String, contents: [LLMMessage], retryPolicy: LLMRetryPolicy?) async throws -> LLMMessage {
        try await generateReply(label: label, contents: contents, retryPolicy: retryPolicy, apiKey: requireAPIKey())
    }

    func generateReply(label: String, contents: [LLMMessage], retryPolicy: LLMRetryPolicy? = nil, apiKey: String) async throws -> LLMMessage {
        let result = try await sendConversation(label: label, contents: contents, temperature: 0.3, retryPolicy: retryPolicy, apiKey: apiKey)
        return LLMMessage(assistantText: result.text, continuation: Model.self == KimiModel.self ? result.continuation : nil, owner: conversationOwner)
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
            var request = try makeBaseRequest(apiKey: apiKey, path: endpoint.wireFormat.generationPath, method: "POST")
            let plan = makePlan(
                contents: [LLMMessage(parts: parts + [.text(prompt)], role: .user)],
                modelID: variant.modelID,
                responseSchema: schema,
                temperature: temperature,
                expectsJSON: true
            )
            request.httpBody = try await Self.encodeBody(plan)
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
        try await sendConversation(label: label, contents: contents, temperature: temperature, retryPolicy: retryPolicy, apiKey: apiKey).text
    }

    private func sendConversation(
        label: String,
        contents: [LLMMessage],
        temperature: Double,
        retryPolicy: LLMRetryPolicy?,
        apiKey: String
    ) async throws -> (text: String, continuation: String?) {
        try await sendWithRetry(label: label, policy: retryPolicy ?? configuration.retryPolicy, canDownscaleImages: false, buildRequest: { [self] variant in
            var request = try makeBaseRequest(apiKey: apiKey, path: endpoint.wireFormat.generationPath, method: "POST")
            let plan = makePlan(contents: contents, modelID: variant.modelID, responseSchema: nil, temperature: temperature)
            request.httpBody = try await Self.encodeBody(plan)
            return request
        }, decode: { data, response, requestedModelID in
            try self.validatedReply(data: data, httpResponse: response, requestedModelID: requestedModelID)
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
            providerName: providerDisplayName,
            label: label,
            policy: policy,
            initialModelID: modelStore.current.modelID,
            fallbackModelID: modelStore.resolvedFallback(avoiding: retiredModelIDs).modelID,
            canDownscaleImages: canDownscaleImages,
            category: .openAI,
            logModelID: LLMModelStore<Model>.logModelID,
            metadata: Self.responseMetadata,
            // The statuses an unknown model comes with.
            requestedModelOnStatuses: [400, 404],
            buildRequest: buildRequest,
            perform: { request in try await self.performRequest(request) },
            decode: decode
        )
    }

    // MARK: - Model Listing

    /// The models the endpoint serves right now (`GET /models`). No retry.
    /// Providers list every model they serve, embedding and speech models
    /// included.
    public func listModels() async throws -> [LLMRemoteModel] {
        try await listModels(apiKey: requireAPIKey())
    }

    /// `listModels()` with an explicit key, for callers that hold the key themselves.
    public func listModels(apiKey: String) async throws -> [LLMRemoteModel] {
        let request = try makeBaseRequest(apiKey: apiKey, path: "models", method: "GET")
        let (data, httpResponse) = try await performRequest(request)
        let list = try LLMDiagnostic.withRequest(request) {
            try throwForStatus(httpResponse, data: data, resetsRetiredModel: false)
            return try LLMHTTP.decodeBody(OpenAIModelListResponse.self, from: data, describing: "the \(providerDisplayName) model list", category: .openAI) {
                OpenAIError.invalidResponse(.undecodableModelList)
            }
        }
        let models = (list.data ?? []).map(\.remoteModel)
        SophonLog.info(.openAI, "\(providerDisplayName): listed \(models.count) models")
        return models
    }

    // MARK: - Response Parsing

    /// Decode a structured response. `requestedModelID` is the model the
    /// request named, when the caller knows it: an unknown-model answer resets
    /// the stored selection only when that is the model that failed. Without
    /// it the model is read from the provider's message.
    public func decodeResponse<T: Decodable>(
        _ type: T.Type,
        data: Data,
        httpResponse: HTTPURLResponse,
        label: String,
        requestedModelID: String? = nil
    ) throws -> T {
        let responseText = try validatedReply(data: data, httpResponse: httpResponse, requestedModelID: requestedModelID).text
        return try LLMDecoding.decodeStructured(
            type,
            from: LLMJSONExtractor.extractJSON(from: responseText),
            responseText: responseText,
            providerName: providerDisplayName,
            label: label,
            category: .openAI,
            invalidResponse: { OpenAIError.invalidResponse(.schemaMismatch) }
        )
    }

    /// The response text. `requestedModelID` as in `decodeResponse`.
    public func extractPlainTextResponse(data: Data, httpResponse: HTTPURLResponse, requestedModelID: String? = nil) throws -> String {
        try validatedReply(data: data, httpResponse: httpResponse, requestedModelID: requestedModelID).text
    }

    /// What a 2xx body amounts to, in the terms both wire formats share.
    private struct Outcome {
        /// An upstream failure reported inside the body (OpenRouter sends one
        /// top-level or on a choice when the provider behind it fails).
        var bodyError: OpenAIChatBodyError?
        let text: String?
        var continuation: String?
        let refusal: String?
        let isTruncated: Bool
        let isFiltered: Bool
        /// The finish reason or status with which the provider reports that
        /// generation broke off on its side.
        let failure: String?
        /// The finish reason or status, for the log.
        let ending: String?
    }

    private func outcome(of data: Data, status: Int) throws -> Outcome {
        let subject = "the \(providerDisplayName) response"
        let failure = { OpenAIError.invalidResponse(.undecodableEnvelope) }
        switch endpoint.wireFormat {
        case .chatCompletions:
            let response = try LLMHTTP.decodeBody(OpenAIChatResponse.self, from: data, describing: subject, status: status, category: .openAI, failure: failure)
            return Outcome(
                bodyError: response.bodyError,
                text: response.extractedText,
                continuation: response.choices?.first?.message?.continuation,
                refusal: response.refusal,
                isTruncated: response.isTruncated,
                isFiltered: response.isFiltered,
                failure: response.failedFinishReason,
                ending: response.finishReason
            )
        case .responses:
            let response = try LLMHTTP.decodeBody(OpenAIResponsesResponse.self, from: data, describing: subject, status: status, category: .openAI, failure: failure)
            return Outcome(
                text: response.extractedText,
                refusal: response.refusal,
                isTruncated: response.isTruncated,
                isFiltered: response.isFiltered,
                failure: response.failedStatus,
                ending: response.incompleteDetails?.reason ?? response.status
            )
        }
    }

    /// Map HTTP status and body error/refusal/truncation states to `OpenAIError`,
    /// returning the response text when it carries some.
    private func validatedReply(data: Data, httpResponse: HTTPURLResponse, requestedModelID: String?) throws -> (text: String, continuation: String?) {
        try throwForStatus(httpResponse, data: data, resetsRetiredModel: true, requestedModelID: requestedModelID)

        let outcome = try self.outcome(of: data, status: httpResponse.statusCode)

        // Read once, and only for a failure line: the loop's success line reads its own.
        lazy var metadata = Self.responseMetadata(data: data, response: httpResponse)
        lazy var canPreview = SophonLog.isLogging(.debug) && !outcome.isFiltered && LLMDiagnostic.allSafe(metadata.requestID, outcome.ending)
        if let bodyError = outcome.bodyError {
            let payload = bodyError.payload
            let status = payload.code.flatMap(Int.init)
            let mentionsKey = payload.indicatesAuthenticationFailure
            if status == 401 || ((status == 400 || status == 403 || status == nil) && mentionsKey) {
                SophonLog.error(.openAI, "\(providerDisplayName) API key rejected in an HTTP \(httpResponse.statusCode) body")
                throw OpenAIError.invalidAPIKey(provider: providerDisplayName)
            }
            // Region denials and quota failures can also quote the key. Keep
            // their status without passing on the message.
            let message = status == 403 || mentionsKey ? nil : payload.message
            // Retried like the status it names: an upstream 502 is as transient as our own.
            let code = status ?? 500
            SophonLog.error(
                .openAI,
                "\(providerDisplayName) API error in an HTTP \(httpResponse.statusCode) body (code \(code))\(metadata.logSuffix)"
            )
            if canPreview { Self.debugProviderError(payload, status: code, requestID: metadata.requestID) }
            throw OpenAIError.serverError(code, LLMErrorDetail(providerMessage: message, requestID: metadata.requestID))
        }
        if let refusal = outcome.refusal {
            SophonLog.warning(.openAI, "\(providerDisplayName) refused the request\(metadata.logSuffix)")
            if canPreview { LLMDiagnostic.debugText(.openAI, "Model refusal", refusal) }
            throw OpenAIError.contentBlocked("refusal")
        }
        if outcome.isFiltered {
            SophonLog.warning(.openAI, "\(providerDisplayName) filtered the response\(metadata.logSuffix)")
            throw OpenAIError.contentBlocked("content_filter")
        }
        if outcome.isTruncated {
            let ending = outcome.ending.map(LLMDiagnostic.token) ?? "output token limit"
            SophonLog.warning(
                .openAI,
                "\(providerDisplayName) response truncated (\(ending)) at maxOutputTokens \(configuration.maxOutputTokens)\(metadata.logSuffix)"
            )
            if canPreview { LLMDiagnostic.debugText(.openAI, "Truncated response", outcome.text) }
            throw OpenAIError.responseTruncated
        }
        if let failure = outcome.failure {
            SophonLog.warning(.openAI, "\(providerDisplayName) response ended early (\(LLMDiagnostic.token(failure)))\(metadata.logSuffix)")
            if canPreview {
                if failure == "failed", let payload = OpenAIErrorBody.parse(data) {
                    Self.debugProviderError(payload, status: payload.code.flatMap(Int.init) ?? 500, requestID: metadata.requestID)
                } else {
                    LLMDiagnostic.debugText(.openAI, "Response ended early", outcome.text)
                }
            }
            throw OpenAIError.invalidResponse(.unexpectedFinish)
        }
        guard let text = outcome.text, !text.isEmpty else {
            SophonLog.warning(.openAI, "\(providerDisplayName) response carried no text (ending: \(outcome.ending.map(LLMDiagnostic.token) ?? "none"))\(metadata.logSuffix)")
            throw OpenAIError.invalidResponse(.emptyText)
        }
        return (text, outcome.continuation)
    }

    /// Status mapping shared by generation and listing. Only a body that names
    /// the model as unknown counts as a retired model (a mistyped base URL also
    /// 404s, and must not reset the user's selection), and only the stored
    /// selection failing resets it.
    private func throwForStatus(_ httpResponse: HTTPURLResponse, data: Data, resetsRetiredModel: Bool, requestedModelID: String? = nil) throws {
        let status = httpResponse.statusCode
        guard !(200 ... 299).contains(status) else { return }
        let payload = OpenAIErrorBody.parse(data)
        // A provider may echo a key even in a quota or rate-limit message.
        // Preserve the status, retry delay and request ID in that case.
        let mentionsKey = payload?.indicatesAuthenticationFailure == true
        let safeMessage = mentionsKey ? nil : payload?.message
        let message = safeMessage ?? "HTTP \(status)"
        let requestID = LLMHTTP.requestID(in: httpResponse)
        Self.debugProviderError(payload, status: status, requestID: requestID, body: data)
        let detail = LLMErrorDetail(
            providerMessage: safeMessage,
            retryAfter: LLMHTTP.retryAfterSeconds(from: httpResponse, cap: LLMRetryPolicy.delayCeiling),
            requestID: requestID
        )
        // Type, code, and request ID: what a public line may say about the body.
        let label = "HTTP \(status), \(payload?.logLabel ?? "no error body")\(requestID.map { ", request \(LLMDiagnostic.token($0))" } ?? "")"

        switch status {
        case 401:
            try throwKeyRejected(status: status, payload: payload)
        case 403:
            // Providers also answer 403 for an unsupported region, a plan that
            // lacks the model, an exhausted free tier, and a moderation verdict.
            guard let payload else { try throwKeyRejected(status: status, payload: nil) }
            if mentionsKey { try throwKeyRejected(status: status, payload: payload) }
            if payload.indicatesInsufficientQuota {
                SophonLog.error(.openAI, "\(providerDisplayName) reports exhausted quota (\(label))")
                throw OpenAIError.insufficientQuota
            }
            if payload.indicatesContentPolicy {
                SophonLog.warning(.openAI, "\(providerDisplayName) blocked the request (\(label))")
                throw OpenAIError.contentBlocked("content_filter")
            }
            SophonLog.error(.openAI, "\(providerDisplayName) denied the request (\(label))")
            throw OpenAIError.invalidRequest(message)
        case 402:
            // Mistral uses 2314 for a plan without API usage and 2306 for a
            // missing plan. The same 2306 on a 403 means activation is pending.
            if Model.self == MistralModel.self, let payload,
               payload.code == "2314" || payload.code == "2306" || payload.type?.lowercased() == "billing_no_api_budget_configured" {
                SophonLog.error(.openAI, "\(providerDisplayName) requires API access to be enabled (\(label))")
                throw OpenAIError.apiAccessRequired(provider: providerDisplayName)
            }
            SophonLog.error(.openAI, "\(providerDisplayName) reports insufficient credit (\(label))")
            throw OpenAIError.insufficientQuota
        case 400, 404, 422:
            if let issue = payload?.modelAccessIssue {
                SophonLog.error(.openAI, "\(providerDisplayName) model access failed (\(label)), selection unchanged")
                throw OpenAIError.invalidRequest(issue.recoveryHint)
            }
            if status != 422, resetsRetiredModel, let payload, payload.indicatesUnknownModel {
                try throwModelRetired(label: label, payload: payload, requestedModelID: requestedModelID)
            }
            // Moonshot answers its content filter with a 400 (`content_filter`), and
            // DashScope an account in arrears (`Arrearage`).
            if status == 400, let payload, payload.indicatesContentPolicy {
                SophonLog.warning(.openAI, "\(providerDisplayName) blocked the request (\(label))")
                throw OpenAIError.contentBlocked("content_filter")
            }
            if status == 400, payload?.indicatesInsufficientQuota == true {
                SophonLog.error(.openAI, "\(providerDisplayName) reports exhausted quota (\(label))")
                throw OpenAIError.insufficientQuota
            }
            SophonLog.error(.openAI, "\(providerDisplayName) rejected the request (\(label))")
            throw status == 404 ? OpenAIError.serverError(status, detail) : OpenAIError.invalidRequest(message)
        case 413:
            SophonLog.warning(.openAI, "\(providerDisplayName) API request too large (\(label))")
            throw OpenAIError.requestTooLarge
        case 429:
            if payload?.indicatesInsufficientQuota == true {
                SophonLog.error(.openAI, "\(providerDisplayName) reports exhausted quota (\(label))")
                throw OpenAIError.insufficientQuota
            }
            let wait = detail.retryAfter.map { String(format: "; the server asks for %.0fs", $0) } ?? ""
            SophonLog.warning(.openAI, "\(providerDisplayName) API rate limited (\(label))\(wait)")
            throw OpenAIError.rateLimited(detail)
        default:
            SophonLog.error(.openAI, "\(providerDisplayName) API server error (\(label))")
            throw OpenAIError.serverError(status, detail)
        }
    }

    /// The type and code go to the log, never the message: providers echo
    /// part of the rejected key in it.
    private func throwKeyRejected(status: Int, payload: OpenAIErrorPayload?) throws -> Never {
        SophonLog.error(.openAI, "\(providerDisplayName) API key rejected (HTTP \(status), \(payload?.logLabel ?? "no error body"))")
        throw OpenAIError.invalidAPIKey(provider: providerDisplayName)
    }

    /// The failing model is the one the request named; when the caller could
    /// not say, the one the message quotes; when it quotes none, the stored
    /// selection. IDs are compared whole: "gpt-4.1" is not "gpt-4.1-nano".
    private func throwModelRetired(label: String, payload: OpenAIErrorPayload, requestedModelID: String?) throws -> Never {
        let failing = requestedModelID ?? payload.quotedModelID ?? modelStore.current.modelID
        let outcome = modelStore.applyRetirement(
            of: failing, retired: &retiredModelIDs, providerName: providerDisplayName, verdict: "is unknown (\(label))", category: .openAI
        )
        throw outcome == .pinned ? OpenAIError.pinnedModelRetired(failing) : OpenAIError.modelRetired(failing)
    }

    // MARK: - Logging

    /// Credential, moderation and account-access errors can quote private input
    /// or account identifiers even when the HTTP status suggests a server error.
    private static func debugProviderError(_ payload: OpenAIErrorPayload?, status: Int, requestID: String?, body: Data? = nil) {
        guard SophonLog.isLogging(.debug),
              LLMDiagnostic.allSafe(payload?.type, payload?.code, requestID),
              payload?.indicatesAuthenticationFailure != true,
              payload?.indicatesContentPolicy != true,
              payload?.modelAccessIssue == nil,
              payload?.code != "401", payload?.code != "403", payload?.code != "407"
        else { return }
        LLMDiagnostic.debugError(.openAI, "Provider error (status \(status))", status: status, message: payload?.message, body: body)
    }

    /// The request ID (the `x-request-id` header, else the body's `id`) and
    /// token counts of a response in either wire format, for log lines.
    nonisolated static func responseMetadata(data: Data, response: HTTPURLResponse) -> LLMResponseMetadata {
        let body = try? JSONDecoder().decode(OpenAIResponseMetadata.self, from: data)
        return LLMResponseMetadata(
            requestID: LLMHTTP.requestID(in: response) ?? body?.id,
            inputTokens: body?.usage?.promptTokens ?? body?.usage?.inputTokens,
            outputTokens: body?.usage?.completionTokens ?? body?.usage?.outputTokens
        )
    }
}
