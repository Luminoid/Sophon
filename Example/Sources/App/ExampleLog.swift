//
//  ExampleLog.swift
//  SophonExample
//
//  The app's own log lines (key user actions and request outcomes) plus the
//  handler that routes Sophon's lines into the same subsystem. Real apps do
//  the same with their logging facility: every configuration takes a
//  `logHandler`, and the package never links a logger of its own.
//

import Foundation
import os
import SophonCore

enum ExampleLog {
    // MARK: - Constants

    private static let subsystem = "dev.luminoid.sophon.example"
    private static let app = Logger(subsystem: subsystem, category: "app")
    private static let sophon = Logger(subsystem: subsystem, category: "sophon")

    // MARK: - App Lines

    /// A key action: a provider or model change, a key stored or removed, a request sent or answered.
    static func info(_ message: String) {
        app.info("\(message, privacy: .public)")
    }

    static func error(_ message: String) {
        app.error("\(message, privacy: .public)")
    }

    /// "1.23s" since `start`, for the request lines.
    static func elapsed(since start: ContinuousClock.Instant) -> String {
        let duration = ContinuousClock.now - start
        let seconds = Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
        return String(format: "%.2fs", seconds)
    }

    // MARK: - Sophon Bridge

    /// Sophon's lines under the app's subsystem, one category apart. `.debug`
    /// can echo model output, so it stays private, as in the package default.
    static let sophonHandler: SophonLogHandler = { level, message in
        switch level {
        case .debug: sophon.debug("\(message, privacy: .private)")
        case .info: sophon.info("\(message, privacy: .public)")
        case .warning: sophon.warning("\(message, privacy: .public)")
        case .error: sophon.error("\(message, privacy: .public)")
        }
    }
}
