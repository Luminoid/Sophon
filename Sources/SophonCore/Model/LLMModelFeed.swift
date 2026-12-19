//
//  LLMModelFeed.swift
//  SophonCore
//

import Foundation

/// A data-only catalog of extra model IDs and optional display names. Keep one feed per cache
/// file. Only `refresh()` contacts the host, with no provider credentials.
public actor LLMModelFeed {
    public enum Failure: Error, Equatable {
        case invalidSource
        case httpStatus(Int)
        case tooLarge
        case invalidCatalog
        case staleRevision
    }

    /// A validated snapshot. Import models through `LLMSupportedProvider` in
    /// SophonOpenAI. Feed data cannot add a provider, endpoint or default.
    public struct Snapshot: Sendable, Equatable {
        public let revision: Int
        private let providers: [String: [String]]
        package let displayNames: [String: [String: String]]

        /// Validates a v1 JSON document, including feeds distributed by the app itself.
        public init(data: Data) throws {
            guard data.count <= LLMModelFeed.byteLimit else { throw Failure.tooLarge }
            guard let document = try? JSONDecoder().decode(Document.self, from: data),
                  document.schemaVersion == 1, document.revision > 0, !document.providers.isEmpty else {
                throw Failure.invalidCatalog
            }
            for (key, ids) in document.providers {
                guard LLMModelID.isSafeForSelection(key), ids.count <= 256, ids.count == Set(ids).count, ids.allSatisfy(LLMModelID.isSafeForSelection) else {
                    throw Failure.invalidCatalog
                }
            }
            let names = document.displayNames ?? [:]
            for (key, labels) in names {
                guard let ids = document.providers[key], Set(labels.keys).isSubset(of: ids),
                      labels.values.allSatisfy(Self.isValidDisplayName) else {
                    throw Failure.invalidCatalog
                }
            }
            revision = document.revision
            providers = document.providers
            displayNames = names
        }

        /// Keep picker titles on one line and reject invisible formatting controls.
        private static func isValidDisplayName(_ name: String) -> Bool {
            (1 ... 256).contains(name.utf8.count)
                && name == name.trimmingCharacters(in: .whitespacesAndNewlines)
                && name.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil
        }

        /// Provider modules check the model type and endpoint before exposing
        /// these choices to apps. Skip even hidden or retired presets.
        package func catalogAdditions<Model: LLMModelPreset>(for _: Model.Type, provider: String) -> [Model] {
            guard let ids = providers[provider] else { return [] }
            let known = Set(Model.allStandardCases.map(\.modelID))
            return ids.compactMap { id in
                let model = Model.custom(id)
                // Require the canonical spelling that will reach the wire.
                guard model.modelID == id, !known.contains(id) else { return nil }
                return model
            }
        }
    }

    private struct Document: Decodable {
        let schemaVersion: Int
        let revision: Int
        let providers: [String: [String]]
        let displayNames: [String: [String: String]]?
    }

    private struct Cache: Codable {
        let source: URL
        let data: Data
    }

    private static let byteLimit = 256 * 1024
    private let url: URL
    private let cacheFile: URL
    private let transport: LLMClientSession

    /// Use a direct, trusted HTTPS URL without credentials or a query.
    /// Supply a dedicated file in an existing, app-controlled cache directory.
    public init(url: URL, cacheFile: URL) {
        self.init(url: url, cacheFile: cacheFile, session: nil)
    }

    init(url: URL, cacheFile: URL, session: URLSession?) {
        self.url = url
        self.cacheFile = cacheFile
        transport = LLMClientSession(injected: session, requestTimeout: 15, resourceTimeout: 30)
    }

    /// Reads the last successful refresh without a network request. A missing,
    /// corrupt or unrelated cache leaves the app on its built-in presets.
    public func cached() -> Snapshot? {
        guard cacheFile.isFileURL, let data = try? Data(contentsOf: cacheFile),
              let cache = try? JSONDecoder().decode(Cache.self, from: data), cache.source == url else { return nil }
        return try? Snapshot(data: cache.data)
    }

    /// Fetches and atomically replaces the cache. A failed refresh leaves the
    /// previous file intact. Increment the revision for every content change.
    public func refresh() async throws -> Snapshot {
        guard url.scheme?.lowercased() == "https", url.host()?.isEmpty == false,
              url.user() == nil, url.password() == nil, url.query() == nil, url.fragment() == nil,
              cacheFile.isFileURL else { throw Failure.invalidSource }
        try Task.checkCancellation()
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        let data: Data
        do {
            data = try await Self.download(request, session: transport.session)
        } catch {
            if LLMHTTP.isCancellation(error) || Task.isCancelled { throw CancellationError() }
            throw error
        }
        try Task.checkCancellation()
        let next = try Snapshot(data: data)
        // Another refresh may have completed while this one was downloading.
        if let previous = cached() {
            if previous == next { return previous }
            guard next.revision > previous.revision else { throw Failure.staleRevision }
        }
        let encoded = try JSONEncoder().encode(Cache(source: url, data: data))
        try Task.checkCancellation()
        try encoded.write(to: cacheFile, options: .atomic)
        return next
    }

    /// Limit decoded bytes as they arrive, even with chunked or compressed responses.
    @concurrent
    private nonisolated static func download(_ request: URLRequest, session: URLSession) async throws -> Data {
        let (bytes, response) = try await session.bytes(for: request, delegate: NoRedirects())
        defer { bytes.task.cancel() }
        guard let http = response as? HTTPURLResponse, http.url == request.url else { throw Failure.invalidSource }
        guard http.statusCode == 200 else { throw Failure.httpStatus(http.statusCode) }
        guard http.expectedContentLength <= byteLimit else { throw Failure.tooLarge }
        var data = Data()
        for try await byte in bytes {
            guard data.count < byteLimit else { throw Failure.tooLarge }
            data.append(byte)
        }
        return data
    }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_: URLSession, task _: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse, newRequest _: URLRequest) async -> URLRequest? {
        nil
    }
}
