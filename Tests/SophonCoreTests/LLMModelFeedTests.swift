//
//  LLMModelFeedTests.swift
//  SophonCoreTests
//

import Foundation
import SophonTestSupport
import Testing
@testable import SophonCore

@Suite(.serialized)
struct LLMModelFeedTests {
    private static let host = "model-feed.test.invalid"
    private static let valid = """
    {"schemaVersion":1,"revision":2,"providers":{"demo":["org/model-v2:free"],"demo.china":["other"]},
     "displayNames":{"demo":{"org/model-v2:free":"Example Model"}}}
    """

    #if os(macOS)
        @Test
        func `The repository feed is a valid snapshot`() throws {
            let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            let data = try Data(contentsOf: root.appending(path: "Catalog/models.json"))
            _ = try LLMModelFeed.Snapshot(data: data)
        }
    #endif

    @Test
    func `Invalid feeds fail as a unit`() {
        let valid = Self.valid
        for invalid in [
            "{}", "<html>", valid.replacing("Version\":1", with: "Version\":2"),
            valid.replacing("revision\":2", with: "revision\":0"),
            valid.replacing("\"other\"", with: "\"other\",\"other\""),
            valid.replacing("other", with: " "), valid.replacing("other", with: "../x"),
            valid.replacing("other", with: "a?key"), valid.replacing("other", with: "https://example.org"),
            valid.replacing("other", with: "x#fragment"), valid.replacing("other", with: String(repeating: "a", count: 257)),
        ] {
            #expect(throws: LLMModelFeed.Failure.self) { try LLMModelFeed.Snapshot(data: Data(invalid.utf8)) }
        }
    }

    @Test
    func `Names must belong to the same list and be safe single line titles`() throws {
        let valid = Self.valid
        let snapshot = try LLMModelFeed.Snapshot(data: Data(valid.utf8))
        #expect(snapshot.displayNames["demo"]?["org/model-v2:free"] == "Example Model")
        for invalid in [
            valid.replacing(#""displayNames":{"demo""#, with: #""displayNames":{"unknown""#),
            valid.replacing(#""org/model-v2:free":"Example Model""#, with: #""other":"Wrong region""#),
            valid.replacing("Example Model", with: ""),
            valid.replacing("Example Model", with: " padded "),
            valid.replacing("Example Model", with: #"Two\nlines"#),
            valid.replacing("Example Model", with: "Hidden\u{202E}text"),
            valid.replacing("Example Model", with: String(repeating: "a", count: 257)),
        ] {
            #expect(throws: LLMModelFeed.Failure.invalidCatalog) { try LLMModelFeed.Snapshot(data: Data(invalid.utf8)) }
        }
    }

    @Test
    func `Refresh sends no credentials and preserves the last good cache on failure`() async throws {
        let url = try #require(URL(string: "https://\(Self.host)/models.json"))
        let cache = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: cache) }
        let session = LLMMockURLProtocol.makeSession()
        defer { session.invalidateAndCancel() }
        let feed = LLMModelFeed(url: url, cacheFile: cache, session: session)
        LLMMockURLProtocol.setStubs([
            .init(statusCode: 200, json: Self.valid),
            .init(statusCode: 200, json: Self.valid),
            .init(statusCode: 200, json: Self.valid.replacing("revision\":2", with: "revision\":1")),
            .init(statusCode: 200, json: Self.valid.replacing("other", with: "changed")),
            .init(statusCode: 200, json: Self.valid.replacing("Example Model", with: "Changed Name")),
            .init(statusCode: 200, json: "{}"),
            .init(statusCode: 404, json: Self.valid),
            .init(statusCode: 200, body: Data(repeating: 32, count: 262_145)),
            .failure(.notConnectedToInternet),
            .init(statusCode: 200, json: Self.valid.replacing("revision\":2", with: "revision\":3")),
            .failure(.cancelled),
        ], for: Self.host)
        #expect(await feed.cached() == nil)
        #expect(LLMMockURLProtocol.requestCount(for: Self.host) == 0)
        let snapshot = try await feed.refresh()
        #expect(snapshot.revision == 2)
        #expect(try await feed.refresh() == snapshot)
        for failure in [LLMModelFeed.Failure.staleRevision, .staleRevision, .staleRevision, .invalidCatalog, .httpStatus(404), .tooLarge] {
            await #expect(throws: failure) { try await feed.refresh() }
        }
        await #expect(throws: URLError.self) { try await feed.refresh() }
        let first = try #require(LLMMockURLProtocol.requests(for: Self.host).first)
        #expect(first.httpMethod == "GET")
        #expect(first.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(first.value(forHTTPHeaderField: "x-api-key") == nil)
        let reopened = LLMModelFeed(url: url, cacheFile: cache)
        #expect(await reopened.cached() == snapshot)
        let another = LLMModelFeed(url: url.appending(path: "other"), cacheFile: cache)
        #expect(await another.cached() == nil)
        let updated = try await feed.refresh()
        #expect(updated.revision == 3)
        await #expect(throws: CancellationError.self) { try await feed.refresh() }
        #expect(await reopened.cached() == updated)
        try Data("corrupt".utf8).write(to: cache)
        #expect(await reopened.cached() == nil)
    }

    @Test
    func `Unsafe sources never reach the network`() async throws {
        let session = LLMMockURLProtocol.makeSession()
        defer { session.invalidateAndCancel() }
        LLMMockURLProtocol.reset(host: Self.host)
        for source in ["http://\(Self.host)", "https://user:pass@\(Self.host)", "https://\(Self.host)?key=123", "file:///models.json"] {
            let url = try #require(URL(string: source))
            let feed = LLMModelFeed(url: url, cacheFile: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), session: session)
            await #expect(throws: LLMModelFeed.Failure.invalidSource) { try await feed.refresh() }
        }
        #expect(LLMMockURLProtocol.requestCount(for: Self.host) == 0)
    }
}
