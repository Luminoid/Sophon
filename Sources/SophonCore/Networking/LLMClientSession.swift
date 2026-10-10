//
//  LLMClientSession.swift
//  SophonCore
//
//  The URL session a provider client sends through, and who owns it. A
//  session the client built goes away with the client; an injected one
//  belongs to whoever passed it in.
//

import Foundation

/// A client's URL session: an injected one, left to its owner, or an
/// ephemeral one built from the configured timeouts (`LLMHTTP.makeSession`)
/// and invalidated when the client lets go of it.
package final class LLMClientSession: Sendable {
    package let session: URLSession
    private let ownsSession: Bool

    package init(injected: URLSession?, requestTimeout: TimeInterval, resourceTimeout: TimeInterval) {
        if let injected {
            session = injected
            ownsSession = false
        } else {
            session = LLMHTTP.makeSession(requestTimeout: requestTimeout, resourceTimeout: resourceTimeout)
            ownsSession = true
        }
    }

    deinit {
        if ownsSession { session.finishTasksAndInvalidate() }
    }
}
