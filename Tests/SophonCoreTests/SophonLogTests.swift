//
//  SophonLogTests.swift
//  SophonCoreTests
//
//  Tests for the logging core in SophonLog.swift.
//

import Foundation
import os
import Testing
@testable import SophonCore

@Suite("SophonLog core", .serialized)
struct SophonLogTests {
    enum SampleError: Error {
        case timeout
        case failed(String)
        case wrapped(any Error)
        case labeled(underlying: any Error)
        case pair(String, underlying: any Error)
    }

    private final class Capture: Sendable {
        private let entries = OSAllocatedUnfairLock<[SophonLogEntry]>(initialState: [])

        func append(_ entry: SophonLogEntry) {
            entries.withLock { $0.append(entry) }
        }

        var all: [SophonLogEntry] {
            entries.withLock { $0 }.filter { $0.category == SophonLogTests.category.name }
        }

        /// Appends to this capture, for passing to `withScopedConfiguration` directly.
        var handler: @Sendable (SophonLogEntry) -> Void {
            { self.append($0) }
        }
    }

    static let category = SophonLog.Category("LogCoreTests")

    /// Runs `body` with a capturing handler at `level`, scoped to this task. The process-wide
    /// configuration is never changed here: other suites log in parallel and rely on it.
    private func capturing(at level: SophonLogLevel = .info, _ body: () -> Void) -> [SophonLogEntry] {
        let capture = Capture()
        SophonLog.withScopedConfiguration(minimumLevel: level, handler: { capture.append($0) }, body)
        return capture.all
    }

    @Test
    func `levels are ordered and map to unified-logging types like os.Logger's methods`() {
        #expect(SophonLogLevel.allCases.sorted() == SophonLogLevel.allCases)
        #expect(SophonLogLevel.debug.osLogType == .debug)
        #expect(SophonLogLevel.info.osLogType == .info)
        #expect(SophonLogLevel.notice.osLogType == .default)
        #expect(SophonLogLevel.warning.osLogType == .error)
        #expect(SophonLogLevel.error.osLogType == .error)
        #expect(SophonLogLevel.fault.osLogType == .fault)
    }

    @Test
    func `the default threshold is info, and filtered lines are never built`() {
        #expect(SophonLog.minimumLevel == .info)
        var evaluated = false
        let entries = capturing {
            SophonLog.debug(Self.category, {
                evaluated = true
                return "hidden"
            }())
            SophonLog.info(Self.category, "shown")
        }
        #expect(!evaluated)
        #expect(entries.map(\.message) == ["shown"])
        #expect(entries.first?.file == "SophonLogTests.swift")
    }

    @Test
    func `the threshold clamps at error, so errors and faults always come through`() {
        let entries = capturing(at: .fault) {
            #expect(!SophonLog.isLogging(.warning))
            #expect(SophonLog.isLogging(.error))
            SophonLog.warning(Self.category, "dropped")
            SophonLog.error(Self.category, "kept")
            SophonLog.fault(Self.category, "kept too")
        }
        #expect(entries.map(\.level) == [.error, .fault])
    }

    @Test
    func `a scoped configuration leaves the process-wide settings alone`() {
        let entries = SophonLog.withScopedConfiguration(minimumLevel: .debug, handler: nil) {
            #expect(SophonLog.isLogging(.debug))
            #expect(SophonLog.minimumLevel == .info)
            return capturing(at: .warning) {
                SophonLog.notice(Self.category, "inner scope wins")
            }
        }
        #expect(entries.isEmpty)
        #expect(!SophonLog.isLogging(.debug))
    }

    @Test
    func `debug lines are written once the threshold is lowered`() {
        let entries = capturing(at: .debug) {
            SophonLog.debug(Self.category, "trace")
        }
        #expect(entries.map(\.level) == [.debug])
    }

    @Test
    func `an async scope records debug lines from its body and child tasks, leaving the process-wide settings alone`() async {
        let capture = Capture()
        await SophonLog.withScopedConfiguration(minimumLevel: .debug, handler: capture.handler) {
            #expect(SophonLog.minimumLevel == .info)
            #expect(SophonLog.handler == nil)
            await Task.yield()
            SophonLog.debug(Self.category, "after a suspension")
            async let child: Void = SophonLog.debug(Self.category, "child task")
            await child
            let unstructured = Task { SophonLog.debug(Self.category, "unstructured task") }
            await unstructured.value
        }
        #expect(capture.all.map(\.message) == ["after a suspension", "child task", "unstructured task"])
        #expect(!SophonLog.isLogging(.debug))
    }

    @Test
    func `a task outside an async scope keeps the process-wide settings while the scope is active`() async {
        let capture = Capture()
        let outsideWasLoggingDebug = await SophonLog.withScopedConfiguration(minimumLevel: .debug, handler: capture.handler) {
            // A detached task inherits no task-locals: it runs beside the scope, not in it.
            let outside = Task.detached {
                SophonLog.notice(Self.category, "outside")
                return SophonLog.isLogging(.debug)
            }
            let wasLoggingDebug = await outside.value
            SophonLog.debug(Self.category, "inside")
            return wasLoggingDebug
        }
        #expect(!outsideWasLoggingDebug)
        #expect(capture.all.map(\.message) == ["inside"])
    }

    @Test
    func `an async scope stops delivering once it returns`() async {
        let capture = Capture()
        await SophonLog.withScopedConfiguration(minimumLevel: .debug, handler: capture.handler) {
            await Task.yield()
            SophonLog.debug(Self.category, "inside")
        }
        SophonLog.debug(Self.category, "after, below the process-wide threshold")
        SophonLog.notice(Self.category, "after")
        #expect(capture.all.map(\.message) == ["inside"])
    }

    @Test
    func `private detail stays out of the public message`() {
        let entries = capturing {
            SophonLog.notice(Self.category, "Fetched page", private: "https://example.com/?token=secret")
        }
        #expect(entries.first?.message == "Fetched page")
        #expect(entries.first?.privateDetail == "https://example.com/?token=secret")
    }

    @Test
    func `an attached error adds its summary to the message and its description to the private detail`() {
        let underlying = NSError(domain: NSPOSIXErrorDomain, code: 60)
        let error = NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut, userInfo: [NSUnderlyingErrorKey: underlying])
        let entries = capturing {
            SophonLog.error(Self.category, "Request failed", error: error)
        }
        #expect(entries.first?.message == "Request failed [NSURLErrorDomain -1001 <- NSPOSIXErrorDomain 60]")
        #expect(entries.first?.privateDetail?.contains("NSURLErrorDomain") == true)
    }

    @Test
    func `Swift enum errors summarize as type and case, keeping payloads private`() {
        let failed = SophonLog.describe(SampleError.failed("user text"))
        #expect(failed.summary.hasSuffix("SampleError.failed"))
        #expect(!failed.summary.contains("user text"))
        #expect(failed.detail?.contains("user text") == true)

        let timeout = SophonLog.describe(SampleError.timeout)
        #expect(timeout.summary.hasSuffix("SampleError.timeout"))
        #expect(timeout.detail == nil)

        let wrapped = SophonLog.describe(SampleError.wrapped(URLError(.timedOut)))
        #expect(wrapped.summary.hasSuffix("SampleError.wrapped <- NSURLErrorDomain -1001"))

        let labeled = SophonLog.describe(SampleError.labeled(underlying: URLError(.timedOut)))
        #expect(labeled.summary.hasSuffix("SampleError.labeled <- NSURLErrorDomain -1001"))

        let pair = SophonLog.describe(SampleError.pair("stage", underlying: URLError(.timedOut)))
        #expect(pair.summary.hasSuffix("SampleError.pair <- NSURLErrorDomain -1001"))
        #expect(!pair.summary.contains("stage"))
    }

    @Test
    func `once writes a key a single time until it is reset`() {
        let entries = capturing {
            for _ in 0 ..< 3 {
                SophonLog.once("test.flood", .error, Self.category, "Pool exhausted")
            }
            SophonLog.resetOnce("test.flood")
            SophonLog.once("test.flood", .error, Self.category, "Pool exhausted")
        }
        SophonLog.resetOnce("test.flood")
        #expect(entries.count == 2)
    }

    @Test
    func `formattedMessage prefixes the call site`() {
        let entry = SophonLogEntry(level: .info, category: "Test", message: "hello", file: "File.swift", line: 12)
        #expect(entry.formattedMessage == "[File.swift:12] hello")
        #expect(SophonLogEntry(level: .info, category: "Test", message: "hello").formattedMessage == "hello")
    }
}
