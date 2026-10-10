//
//  ExampleLog.swift
//  SophonExample
//
//  The app's own log lines (key user actions and request outcomes). Sophon
//  writes its own lines under `dev.luminoid.sophon`; the app only turns its
//  threshold down to `.debug`, so both subsystems show the whole story. An
//  app with a log store of its own would also set `SophonLog.handler` to
//  forward Sophon's entries there.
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

    /// A failure with its error: the message and the error's summary (domain and code, or enum
    /// case) are public; the localized text can quote a provider message, so it stays private.
    static func error(_ message: String, error: any Error) {
        app.error("\(message, privacy: .public) [\(SophonLog.describe(error).summary, privacy: .public)] \(error.localizedDescription, privacy: .private)")
    }

    /// "1.23s" since `start`, for the request lines.
    static func elapsed(since start: ContinuousClock.Instant) -> String {
        let duration = ContinuousClock.now - start
        let seconds = Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
        return String(format: "%.2fs", seconds)
    }

    // MARK: - Sophon

    /// Writes every Sophon line, debug included: a demo app is where the
    /// retry loop and the decoding steps should be visible. Watch them with
    /// `log stream --level debug --predicate 'subsystem BEGINSWITH "dev.luminoid.sophon"'`.
    static func configureSophonLogging() {
        SophonLog.minimumLevel = .debug
    }
}
