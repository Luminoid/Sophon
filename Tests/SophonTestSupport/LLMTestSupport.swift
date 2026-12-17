//
//  LLMTestSupport.swift
//  SophonTestSupport
//
//  Shared factories for the test targets: isolated in-memory defaults, canned
//  HTTP responses, and JSON helpers. Nothing here touches the Keychain, the
//  standard defaults, or the disk.
//

import Foundation
import SophonCore

public enum LLMTestSupport {
    /// A fresh, isolated defaults store so parallel tests never interfere.
    /// In memory only: a named suite would leave a plist behind on every run.
    public static func makeDefaults() -> UserDefaults {
        LLMInMemoryDefaults.make()
    }

    public static func makeHTTPResponse(status: Int, headers: [String: String]? = nil, url: String = "https://example.com") -> HTTPURLResponse {
        guard let url = URL(string: url),
              let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers) else {
            preconditionFailure("Could not build HTTPURLResponse")
        }
        return response
    }

    /// Decodes a request body (or any JSON data) into a dictionary.
    public static func jsonObject(_ data: Data?) -> [String: Any]? {
        guard let data else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// Encodes a value and reads it back as a dictionary, for assertions on a wire shape.
    public static func encodeToDictionary(_ value: some Encodable) throws -> [String: Any] {
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
        guard let dictionary = object as? [String: Any] else {
            throw EncodingError.invalidValue(value, .init(codingPath: [], debugDescription: "Not a JSON object"))
        }
        return dictionary
    }
}

/// `UserDefaults` backed by a dictionary. The typed accessors
/// (`string(forKey:)`, `bool(forKey:)`, `set(_: Bool, forKey:)`, ...) all go
/// through the three overrides, so nothing reaches the preferences daemon.
public final class LLMInMemoryDefaults: UserDefaults, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: Any] = [:]

    /// The suite behind the instance is never read or written: every access
    /// is overridden below.
    public static func make() -> LLMInMemoryDefaults {
        guard let defaults = LLMInMemoryDefaults(suiteName: "SophonTests.InMemory") else {
            preconditionFailure("Could not create the in-memory defaults")
        }
        return defaults
    }

    override public func object(forKey defaultName: String) -> Any? {
        lock.withLock { storage[defaultName] }
    }

    override public func set(_ value: Any?, forKey defaultName: String) {
        lock.withLock { storage[defaultName] = value }
    }

    override public func removeObject(forKey defaultName: String) {
        lock.withLock { storage[defaultName] = nil }
    }
}

/// Collects the `SophonLog` lines a test produces, `.debug` included, so it
/// can assert on level and content.
///
/// `record { }` runs its body under `SophonLog.withScopedConfiguration` with a
/// configurable threshold (default `.debug`) and this recorder's handler, bound to the current task:
/// it keeps the lines written inside the scope (child tasks and `Task { }`
/// included, `Task.detached` not), so tests running in parallel never see
/// each other's lines. It never touches the process-wide
/// `SophonLog.minimumLevel` or `SophonLog.handler`.
public final class LLMLogRecorder: Sendable {
    public struct Entry: Sendable, Equatable {
        public let level: SophonLogLevel
        public let category: String
        /// The public text.
        public let message: String
        /// The part redacted in field logs.
        public let privateDetail: String?
    }

    private let lock = NSLock()
    private nonisolated(unsafe) var recorded: [Entry] = []

    private let minimumLevel: SophonLogLevel

    public init(minimumLevel: SophonLogLevel = .debug) {
        self.minimumLevel = minimumLevel
    }

    /// Runs `body`, recording the lines it writes.
    public func record<R>(_ body: () throws -> R) rethrows -> R {
        try SophonLog.withScopedConfiguration(minimumLevel: minimumLevel, handler: handler, body)
    }

    /// Runs `body`, recording the lines it writes, on the caller's actor.
    public nonisolated(nonsending) func record<R>(_ body: nonisolated(nonsending) () async throws -> R) async rethrows -> R {
        try await SophonLog.withScopedConfiguration(minimumLevel: minimumLevel, handler: handler, body)
    }

    /// Every line recorded so far, in order.
    public var entries: [Entry] {
        lock.withLock { recorded }
    }

    /// The public messages written at `level`.
    public func messages(at level: SophonLogLevel) -> [String] {
        entries.filter { $0.level == level }.map(\.message)
    }

    /// The entries written at `level`.
    public func entries(at level: SophonLogLevel) -> [Entry] {
        entries.filter { $0.level == level }
    }

    /// Whether any public message contains `text`.
    public func contains(_ text: String) -> Bool {
        entries.contains { $0.message.contains(text) }
    }

    /// Whether any line contains `text` in its public message or its private
    /// detail: for what must never be logged at all, such as an API key.
    public func containsAnywhere(_ text: String) -> Bool {
        entries.contains { $0.message.contains(text) || $0.privateDetail?.contains(text) == true }
    }

    /// The scoped handler `record` installs: appends to this recorder.
    private var handler: @Sendable (SophonLogEntry) -> Void {
        { [self] entry in
            let recordedEntry = Entry(level: entry.level, category: entry.category, message: entry.message, privateDetail: entry.privateDetail)
            lock.withLock { recorded.append(recordedEntry) }
        }
    }
}
