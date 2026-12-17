//
//  ExampleLog.swift
//  SophonExample
//
//  The app's own log lines (key user actions and request outcomes). Sophon
//  writes its own lines under `dev.luminoid.sophon`. An app with a log
//  store of its own would also set `SophonLog.handler` to forward entries.
//

import Foundation
import os
import SophonCore

enum ExampleLog {
    // MARK: - Constants

    private static let subsystem = "dev.luminoid.sophon.example"
    private static let app = Logger(subsystem: subsystem, category: "app")

    // MARK: - App Lines

    /// A key action: a provider or model change, a key stored or removed, a request sent or answered.
    static func info(_ message: String) {
        app.info("\(message, privacy: .public)")
    }

    static func error(_ message: String) {
        app.error("\(message, privacy: .public)")
    }

    /// Log only the error's summary (domain and code or enum case). A
    /// localized description can quote the provider's response.
    static func error(_ message: String, error: any Error) {
        app.error("\(message, privacy: .public) [\(SophonLog.describe(error).summary, privacy: .public)]")
    }

    /// "1.23s" since `start`, for the request lines.
    static func elapsed(since start: ContinuousClock.Instant) -> String {
        let duration = ContinuousClock.now - start
        let seconds = Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
        return String(format: "%.2fs", seconds)
    }

    // MARK: - Sophon

    /// Only local Debug builds opt in to private diagnostic excerpts.
    static func configureSophonLogging() {
        #if DEBUG
            SophonLog.minimumLevel = .debug
        #else
            SophonLog.minimumLevel = .info
        #endif
    }
}
