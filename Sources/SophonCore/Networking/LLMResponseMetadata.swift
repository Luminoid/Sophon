//
//  LLMResponseMetadata.swift
//  SophonCore
//
//  What the log lines say about one response besides its status: the
//  provider's request ID and the token counts it reported. Every field is
//  public log text; none of it can carry user content.
//

import Foundation

/// The request ID and token usage of one response, for log lines.
package struct LLMResponseMetadata: Sendable, Equatable {
    /// The provider's ID for the request or response.
    package var requestID: String?
    /// Prompt tokens the provider counted.
    package var inputTokens: Int?
    /// Output tokens the provider counted, thinking included where the provider bills it as output.
    package var outputTokens: Int?

    package init(requestID: String? = nil, inputTokens: Int? = nil, outputTokens: Int? = nil) {
        self.requestID = requestID
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
    }

    /// "; request abc; tokens 1200 in, 340 out" for the end of a log line, or "" when nothing is known.
    package var logSuffix: String {
        [requestID.map { "request \(LLMDiagnostic.token($0))" }, usageText].compactMap(\.self).map { "; \($0)" }.joined()
    }

    /// The token counts alone: "tokens 1200 in, 340 out", nil when the provider reported none.
    private var usageText: String? {
        guard inputTokens != nil || outputTokens != nil else { return nil }
        return "tokens \(inputTokens.map(String.init) ?? "?") in, \(outputTokens.map(String.init) ?? "?") out"
    }
}
