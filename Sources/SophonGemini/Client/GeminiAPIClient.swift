//
//  GeminiAPIClient.swift
//  SophonGemini
//
//  Networking layer for Gemini `generateContent` calls: request building,
//  policy-driven retry (backoff, Retry-After, 404 model fallback, image
//  downscale) via the shared `LLMRetryLoop`, structured/plain-text decoding
//  with brace repair for responses that end early without a truncation
//  signal, and live model listing.
//

import Foundation
import SophonCore

/// The Gemini client: one-call generation, closure-based sends for requests
/// the app builds itself, and live model listing.
@MainActor
public final class GeminiAPIClient: LLMClient {
    public let configuration: GeminiClientConfiguration
    public let modelStore: GeminiModelStore
    private let transport: LLMClientSession
    /// Models Gemini reported retired to this client (see
    /// `LLMModelStore.recordRetirement(of:retired:)`).
    private var retiredModelIDs: Set<String> = []

    /// Build a client from a configuration. Pass a custom `session` to add
    /// debug network logging or, in tests, a `URLProtocol` mock; nil builds an
    /// ephemeral one from the configuration's timeouts (no URL cache or
    /// cookie storage, so a cached `GET /models` can never go stale).
    public init(configuration: GeminiClientConfiguration, session: URLSession? = nil) {
        self.configuration = configuration
        modelStore = GeminiModelStore(configuration: configuration)
        transport = LLMClientSession(injected: session, requestTimeout: configuration.requestTimeout, resourceTimeout: configuration.resourceTimeout)
    }

    public var providerDisplayName: String { Self.providerName }

    public var currentModelID: String { modelStore.current.modelID }

    private static let providerName = "Gemini"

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
        try status.requireKey(missing: { GeminiError.apiKeyMissing }, inaccessible: GeminiError.apiKeyInaccessible)
    }

    // MARK: - Request Building & Execution

    /// Build a single-turn `generateContent` request. Media parts (images, PDFs)
    /// go before the instruction text so the model reads the prompt in the
    /// context of the already-ingested documents. Body encoding runs on the
    /// caller's executor; the `generate*` conveniences encode off-main instead.
    public func buildRequest(
        parts: [GeminiPart] = [],
        promptText: String,
        apiKey: String,
        modelID: String? = nil,
        responseSchema: GeminiSchema? = nil,
        temperature: Double = 0.1,
        responseMimeType: String = "application/json"
    ) throws -> URLRequest {
        var request = try makeBaseRequest(apiKey: apiKey, modelID: modelID)
        let body = singleTurnBody(
            parts: parts,
            promptText: promptText,
            modelID: modelID,
            responseSchema: responseSchema,
            temperature: temperature,
            responseMimeType: responseMimeType
        )
        request.httpBody = try LLMHTTP.makeBodyEncoder().encode(body)
        return request
    }

    /// Build a multi-turn request from explicit role-tagged contents.
    public func buildMultiTurnRequest(
        contents: [GeminiContent],
        apiKey: String,
        modelID: String? = nil,
        responseSchema: GeminiSchema? = nil,
        responseMimeType: String = "text/plain",
        temperature: Double = 0.3
    ) throws -> URLRequest {
        var request = try makeBaseRequest(apiKey: apiKey, modelID: modelID)
        let body = multiTurnBody(
            contents: contents,
            modelID: modelID,
            responseSchema: responseSchema,
            responseMimeType: responseMimeType,
            temperature: temperature
        )
        request.httpBody = try LLMHTTP.makeBodyEncoder().encode(body)
        return request
    }

    private func singleTurnBody(
        parts: [GeminiPart],
        promptText: String,
        modelID: String?,
        responseSchema: GeminiSchema?,
        temperature: Double,
        responseMimeType: String
    ) -> GeminiRequest {
        GeminiRequest(
            contents: [GeminiContent(parts: parts + [.text(promptText)])],
            generationConfig: GeminiGenerationConfig(
                responseMimeType: responseMimeType,
                temperature: sentTemperature(temperature, modelID: modelID),
                responseSchema: responseSchema,
                maxOutputTokens: configuration.maxOutputTokens
            )
        )
    }

    private func multiTurnBody(
        contents: [GeminiContent],
        modelID: String?,
        responseSchema: GeminiSchema?,
        responseMimeType: String,
        temperature: Double
    ) -> GeminiRequest {
        GeminiRequest(
            contents: contents,
            generationConfig: GeminiGenerationConfig(
                responseMimeType: responseMimeType,
                temperature: sentTemperature(temperature, modelID: modelID),
                responseSchema: responseSchema,
                maxOutputTokens: configuration.maxOutputTokens
            )
        )
    }

    /// `temperature`, or nil for a model that takes none: Google documents
    /// it as ignored from 3.5 Flash-Lite and 3.6 Flash on and as a 400 in
    /// later generations, so the catalog's `supportsTemperature` decides, as
    /// on the other wires. A custom ID may be such a model, so it gets none.
    private func sentTemperature(_ temperature: Double, modelID: String?) -> Double? {
        let preset = modelID.map { id in GeminiModel.allStandardCases.first { $0.modelID == id } ?? .custom(id) } ?? modelStore.current
        return preset.info.supportsTemperature ? temperature : nil
    }

    /// JSON-encode a request body off the calling executor. Multi-image bodies
    /// run to tens of megabytes of base64 text, and escaping them is measurable
    /// main-thread work.
    @concurrent
    nonisolated static func encodeBody(_ body: GeminiRequest) async throws -> Data {
        try LLMHTTP.makeBodyEncoder().encode(body)
    }

    private func makeBaseRequest(apiKey: String, modelID: String?) throws -> URLRequest {
        // The key rides in a header, never in the URL: NSURLError userInfo
        // embeds the failing URL verbatim, so a query-string key would leak
        // into every transport-error log.
        let resolvedModelID = modelID ?? modelStore.current.modelID
        guard let base = URL(string: configuration.apiBaseURL), LLMHTTP.isUsableEndpoint(base), base.query() == nil, base.fragment() == nil else {
            throw GeminiError.invalidEndpoint(configuration.apiBaseURL)
        }
        // Percent-encode the (possibly user-typed) ID so a stray `?` or `#`
        // fails the URL guard instead of silently becoming a query or fragment.
        guard let encodedModelID = resolvedModelID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              !encodedModelID.isEmpty,
              let url = URL(string: "\(configuration.apiBaseURL)\(encodedModelID):generateContent") else {
            throw GeminiError.invalidModelID(resolvedModelID)
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        // On the request too: an injected session carries its own timeouts.
        request.timeoutInterval = configuration.requestTimeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        return request
    }

    /// Runs the request. A cancelled request throws `CancellationError`; any
    /// other transport failure throws `GeminiError.requestFailed`.
    public func performRequest(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await LLMHTTP.perform(
            request,
            session: transport.session,
            providerName: Self.providerName,
            category: .gemini,
            requestFailed: { GeminiError.requestFailed($0) },
            invalidResponse: { GeminiError.invalidResponse(.notHTTP) }
        )
    }

    // MARK: - Retry-Aware Send

    /// Send a structured (JSON) request with automatic transient-error retry and model fallback.
    /// `buildRequest` is invoked once per attempt with the variant (image size + model ID) the
    /// retry loop wants for that attempt, so a retry can re-encode smaller images or swap models.
    /// Errors the closure throws that are not `GeminiError` propagate as-is, without retry.
    public func send<T: Decodable>(
        _ type: T.Type,
        label: String,
        retryPolicy: GeminiRetryPolicy? = nil,
        buildRequest: (GeminiRequestVariant) async throws -> URLRequest
    ) async throws -> T {
        try await sendWithRetry(label: label, policy: retryPolicy ?? configuration.retryPolicy, canDownscaleImages: true, buildRequest: buildRequest) { data, response in
            try self.decodeResponse(type, data: data, httpResponse: response, label: label)
        }
    }

    /// Send a multi-turn / plain-text request with the same retry behavior.
    public func sendPlainText(
        label: String,
        retryPolicy: GeminiRetryPolicy? = nil,
        buildRequest: (GeminiRequestVariant) async throws -> URLRequest
    ) async throws -> String {
        try await sendWithRetry(label: label, policy: retryPolicy ?? configuration.retryPolicy, canDownscaleImages: true, buildRequest: buildRequest) { data, response in
            try self.extractPlainTextResponse(data: data, httpResponse: response)
        }
    }

    // MARK: - Conveniences

    /// One-call structured generation: prompt (+ optional media parts) in,
    /// decoded result out. Loads the API key itself and encodes the request body
    /// off-main. The parts are pre-encoded, so an oversized request fails at
    /// once rather than re-sending the same body. The response is JSON with or
    /// without a schema.
    public func generateStructured<T: Decodable>(
        _ type: T.Type,
        label: String,
        prompt: String,
        parts: [GeminiPart] = [],
        schema: GeminiSchema? = nil,
        temperature: Double = 0.1,
        retryPolicy: GeminiRetryPolicy? = nil
    ) async throws -> T {
        try await generateStructured(type, label: label, prompt: prompt, parts: parts, schema: schema, temperature: temperature, retryPolicy: retryPolicy, apiKey: requireAPIKey())
    }

    /// One-call plain-text generation over explicit role-tagged contents
    /// (multi-turn conversations, free-form reports). Encodes the request body
    /// off-main.
    public func generateText(
        label: String,
        contents: [GeminiContent],
        temperature: Double = 0.3,
        retryPolicy: GeminiRetryPolicy? = nil
    ) async throws -> String {
        try await generateText(label: label, contents: contents, temperature: temperature, retryPolicy: retryPolicy, apiKey: requireAPIKey())
    }

    /// `generateStructured` with the key handed in, so tests reach the path
    /// without a Keychain.
    func generateStructured<T: Decodable>(
        _ type: T.Type,
        label: String,
        prompt: String,
        parts: [GeminiPart],
        schema: GeminiSchema?,
        temperature: Double,
        retryPolicy: GeminiRetryPolicy?,
        apiKey: String
    ) async throws -> T {
        try await sendWithRetry(label: label, policy: retryPolicy ?? configuration.retryPolicy, canDownscaleImages: false, buildRequest: { [self] variant in
            var request = try makeBaseRequest(apiKey: apiKey, modelID: variant.modelID)
            let body = singleTurnBody(
                parts: parts,
                promptText: prompt,
                modelID: variant.modelID,
                responseSchema: schema,
                temperature: temperature,
                responseMimeType: "application/json"
            )
            request.httpBody = try await Self.encodeBody(body)
            return request
        }, decode: { data, response in
            try self.decodeResponse(type, data: data, httpResponse: response, label: label)
        })
    }

    /// `generateText` with the key handed in, so tests reach the path without a Keychain.
    func generateText(
        label: String,
        contents: [GeminiContent],
        temperature: Double,
        retryPolicy: GeminiRetryPolicy?,
        apiKey: String
    ) async throws -> String {
        try await sendWithRetry(label: label, policy: retryPolicy ?? configuration.retryPolicy, canDownscaleImages: false, buildRequest: { [self] variant in
            var request = try makeBaseRequest(apiKey: apiKey, modelID: variant.modelID)
            let body = multiTurnBody(
                contents: contents,
                modelID: variant.modelID,
                responseSchema: nil,
                responseMimeType: "text/plain",
                temperature: temperature
            )
            request.httpBody = try await Self.encodeBody(body)
            return request
        }, decode: { data, response in
            try self.extractPlainTextResponse(data: data, httpResponse: response)
        })
    }

    private func sendWithRetry<R>(
        label: String,
        policy: GeminiRetryPolicy,
        canDownscaleImages: Bool,
        buildRequest: (GeminiRequestVariant) async throws -> URLRequest,
        decode: (Data, HTTPURLResponse) throws -> R
    ) async throws -> R {
        try await LLMRetryLoop.run(
            providerName: Self.providerName,
            label: label,
            policy: policy,
            initialModelID: modelStore.current.modelID,
            fallbackModelID: modelStore.resolvedFallback(avoiding: retiredModelIDs).modelID,
            canDownscaleImages: canDownscaleImages,
            category: .gemini,
            metadata: Self.responseMetadata,
            buildRequest: buildRequest,
            // Gemini states how long to wait in the body (`google.rpc.RetryInfo`),
            // not in a header; the error's `detail.retryAfter` carries it to the loop.
            perform: { request in try await self.performRequest(request) },
            decode: decode
        )
    }

    // MARK: - Model Listing

    /// The generation models the API serves right now (`GET /v1beta/models`,
    /// filtered to `generateContent`). Pages through the listing; no retry.
    public func listModels() async throws -> [LLMRemoteModel] {
        try await listModels(apiKey: requireAPIKey())
    }

    /// `listModels()` with an explicit key, for callers that hold the key themselves.
    public func listModels(apiKey: String) async throws -> [LLMRemoteModel] {
        var models: [LLMRemoteModel] = []
        var pageToken: String?
        var pagesFetched = 0
        repeat {
            let request = try makeListRequest(apiKey: apiKey, pageToken: pageToken)
            let (data, httpResponse) = try await performRequest(request)
            try throwForStatus(httpResponse, data: data, resetsRetiredModel: false)
            let page = try LLMHTTP.decodeBody(GeminiModelListResponse.self, from: data, describing: "the Gemini model list", category: .gemini) {
                GeminiError.invalidResponse(.undecodableModelList)
            }
            models += (page.models ?? []).filter(\.isGenerationModel).map(\.remoteModel)
            pageToken = page.nextPageToken
            pagesFetched += 1
        } while pageToken != nil && pagesFetched < Self.maxListPages
        SophonLog.info(.gemini, "Gemini: listed \(models.count) generation models")
        return models
    }

    private static let maxListPages = 10

    private func makeListRequest(apiKey: String, pageToken: String?) throws -> URLRequest {
        // The configuration keeps exactly one trailing slash; the collection URL has none.
        let base = String(configuration.apiBaseURL.dropLast())
        guard var components = URLComponents(string: base),
              let baseURL = components.url, LLMHTTP.isUsableEndpoint(baseURL) else {
            throw GeminiError.invalidEndpoint(configuration.apiBaseURL)
        }
        var items = [URLQueryItem(name: "pageSize", value: "200")]
        if let pageToken { items.append(URLQueryItem(name: "pageToken", value: pageToken)) }
        components.queryItems = items
        guard let url = components.url else { throw GeminiError.invalidEndpoint(configuration.apiBaseURL) }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = configuration.requestTimeout
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        return request
    }

    // MARK: - Response Parsing

    public func decodeResponse<T: Decodable>(
        _ type: T.Type,
        data: Data,
        httpResponse: HTTPURLResponse,
        label: String
    ) throws -> T {
        let responseText = try validatedText(data: data, httpResponse: httpResponse)
        return try LLMDecoding.decodeStructured(
            type,
            from: LLMJSONExtractor.extractJSON(from: responseText),
            responseText: responseText,
            providerName: Self.providerName,
            label: label,
            category: .gemini,
            invalidResponse: { GeminiError.invalidResponse(.schemaMismatch) }
        )
    }

    public func extractPlainTextResponse(data: Data, httpResponse: HTTPURLResponse) throws -> String {
        try validatedText(data: data, httpResponse: httpResponse)
    }

    /// Map HTTP status and response-body error/block/truncation states to
    /// `GeminiError`, returning the response text when it carries some.
    private func validatedText(data: Data, httpResponse: HTTPURLResponse) throws -> String {
        try throwForStatus(httpResponse, data: data, resetsRetiredModel: true)

        let geminiResponse = try LLMHTTP.decodeBody(
            GeminiResponse.self, from: data, describing: "the Gemini response", status: httpResponse.statusCode, category: .gemini
        ) { GeminiError.invalidResponse(.undecodableEnvelope) }

        if let apiError = geminiResponse.error {
            let code = apiError.code ?? 500
            let detail = LLMErrorDetail(providerMessage: apiError.message, retryAfter: apiError.retryDelaySeconds)
            if code == 429, let quotaID = apiError.exhaustedDailyQuotaID {
                throw Self.dailyQuotaExceeded(quotaID: quotaID, context: "code 429 in an HTTP \(httpResponse.statusCode) body", detail: detail)
            }
            SophonLog.error(.gemini, "Gemini API error in an HTTP \(httpResponse.statusCode) body (code \(code), \(apiError.status ?? "no status"))", private: apiError.message)
            throw GeminiError.serverError(code, detail)
        }
        // Read once, and only for a failure line: the loop's success line reads its own.
        lazy var metadata = Self.responseMetadata(data: data, response: httpResponse).logSuffix
        if let blockReason = geminiResponse.blockReason {
            SophonLog.warning(.gemini, "Gemini response blocked: \(blockReason)\(metadata)")
            throw GeminiError.contentBlocked(blockReason)
        }
        if geminiResponse.isTruncated {
            let limit = configuration.maxOutputTokens.map { "maxOutputTokens \($0)" } ?? "the model's default output limit"
            SophonLog.warning(.gemini, "Gemini response truncated (MAX_TOKENS) at \(limit)\(metadata)")
            throw GeminiError.responseTruncated
        }
        // Any other early stop (OTHER, MALFORMED_RESPONSE, a tool call nobody asked
        // for) leaves partial text at best, which must not pass for a complete answer.
        if let reason = geminiResponse.unexpectedFinishReason {
            SophonLog.warning(.gemini, "Gemini response ended early (\(reason))\(metadata)")
            throw GeminiError.invalidResponse(.unexpectedFinish)
        }
        guard let text = geminiResponse.extractedText, !text.isEmpty else {
            SophonLog.warning(.gemini, "Gemini response carried no text (finish reason: \(geminiResponse.finishReason ?? "none"))\(metadata)")
            throw GeminiError.invalidResponse(.emptyText)
        }
        return text
    }

    /// Status mapping shared by generation and listing. Every 404 on
    /// generation counts as a retired model; the stored selection is reset
    /// only when it is the model the request named, so a feature that pins
    /// its own model cannot cost the user theirs.
    private func throwForStatus(_ httpResponse: HTTPURLResponse, data: Data, resetsRetiredModel: Bool) throws {
        let status = httpResponse.statusCode
        guard !(200 ... 299).contains(status) else { return }
        let apiError = Self.apiError(in: data)
        // The API's message can quote the request, so it only ever goes to the private part.
        let providerText = apiError?.message ?? (data.isEmpty ? nil : "body is not an API error: \(LLMHTTP.unrecognizedBodyDetail(data, status: status))")
        let detail = LLMErrorDetail(
            providerMessage: apiError?.message,
            retryAfter: LLMHTTP.retryAfterSeconds(from: httpResponse, cap: LLMRetryPolicy.delayCeiling)
                ?? apiError?.retryDelaySeconds.map { min($0, LLMRetryPolicy.delayCeiling) },
            requestID: LLMHTTP.requestID(in: httpResponse)
        )
        let statusName = apiError?.status.map { ", \($0)" } ?? ""

        switch status {
        case 400:
            // Gemini answers a wrong or expired key with a 400, not a 401.
            if apiError?.indicatesInvalidAPIKey == true {
                SophonLog.error(.gemini, "Gemini API key rejected (HTTP 400, API_KEY_INVALID)")
                throw GeminiError.invalidAPIKey
            }
            SophonLog.error(.gemini, "Gemini API rejected the request (HTTP 400\(statusName))", private: providerText)
            throw GeminiError.invalidRequest(apiError?.message ?? "HTTP 400")
        case 401, 403:
            // The status name, not the message: a rejection may quote what was sent.
            SophonLog.error(.gemini, "Gemini API key rejected (HTTP \(status)\(statusName))")
            throw GeminiError.invalidAPIKey
        case 404 where resetsRetiredModel:
            let requested = Self.requestedModelID(in: httpResponse.url, apiBaseURL: configuration.apiBaseURL) ?? modelStore.current.modelID
            let outcome = modelStore.applyRetirement(
                of: requested, retired: &retiredModelIDs, providerName: Self.providerName, verdict: "returned 404 (retired)", category: .gemini
            )
            throw outcome == .pinned ? GeminiError.pinnedModelRetired(requested) : GeminiError.modelRetired(requested)
        case 413:
            SophonLog.warning(.gemini, "Gemini API request too large (HTTP 413\(statusName))", private: providerText)
            throw GeminiError.requestTooLarge
        case 429:
            if let quotaID = apiError?.exhaustedDailyQuotaID {
                throw Self.dailyQuotaExceeded(quotaID: quotaID, context: "HTTP 429\(statusName)", detail: detail)
            }
            let wait = detail.retryAfter.map { String(format: "; the server asks for %.0fs", $0) } ?? ""
            SophonLog.warning(.gemini, "Gemini API rate limited (HTTP 429\(statusName))\(wait)", private: providerText)
            throw GeminiError.rateLimited(detail)
        default:
            SophonLog.error(.gemini, "Gemini API server error (HTTP \(status)\(statusName))", private: providerText)
            throw GeminiError.serverError(status, detail)
        }
    }

    /// A 429 whose `QuotaFailure` names a per-day quota, which a retry cannot
    /// clear. Google's rate-limits page (https://ai.google.dev/gemini-api/docs/rate-limits,
    /// checked 2026-10-10): "Requests per day (RPD) quotas reset at midnight
    /// Pacific time." The `RetryInfo` delay such a body often carries ("18s")
    /// is not when the cap lifts, so the detail drops the wait and keeps the
    /// message and request ID.
    private static func dailyQuotaExceeded(quotaID: String, context: String, detail: LLMErrorDetail) -> GeminiError {
        SophonLog.error(.gemini, "Gemini API daily quota exhausted (\(context), quota \(quotaID))", private: detail.providerMessage)
        return .dailyQuotaExceeded(LLMErrorDetail(providerMessage: detail.providerMessage, requestID: detail.requestID))
    }

    /// The model a `<base><model>:generateContent` URL names, or nil for any
    /// other URL. Everything after the base path counts, so an ID with a slash
    /// in it ("tunedModels/x") comes back whole, not as its last component.
    nonisolated static func requestedModelID(in url: URL?, apiBaseURL: String) -> String? {
        guard let path = url?.path(percentEncoded: false),
              let basePath = URL(string: apiBaseURL)?.path(percentEncoded: false),
              path.hasPrefix(basePath), path.hasSuffix(":generateContent") else { return nil }
        let modelID = String(path.dropFirst(basePath.count).dropLast(":generateContent".count))
        return modelID.isEmpty ? nil : modelID
    }

    /// The error object of an error body, if the body is one.
    private nonisolated static func apiError(in data: Data) -> GeminiResponse.GeminiAPIError? {
        (try? JSONDecoder().decode(GeminiResponse.self, from: data))?.error
    }

    // MARK: - Logging

    /// The response ID and token counts of a `generateContent` body, for log
    /// lines. Gemini sends no request-ID header; the ID is in the body.
    nonisolated static func responseMetadata(data: Data, response: HTTPURLResponse) -> LLMResponseMetadata {
        let body = try? JSONDecoder().decode(GeminiResponseMetadata.self, from: data)
        let usage = body?.usageMetadata
        let output = usage.flatMap { usage in
            usage.candidatesTokenCount.map { $0 + (usage.thoughtsTokenCount ?? 0) } ?? usage.thoughtsTokenCount
        }
        return LLMResponseMetadata(
            requestID: body?.responseId ?? LLMHTTP.requestID(in: response),
            inputTokens: usage?.promptTokenCount,
            outputTokens: output
        )
    }
}
