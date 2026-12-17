//
//  LLMDiagnosticTests.swift
//  SophonCoreTests
//

import Foundation
import SophonCore
import SophonTestSupport
import Testing

struct LLMDiagnosticTests {
    @Test
    func `Only debug handlers see bounded private excerpts`() throws {
        let recorded = LLMLogRecorder()
        let normal = LLMLogRecorder(minimumLevel: .info)
        let message = "Sensitive diagnostic " + String(repeating: "🌿", count: 1000) + "past the end"
        for recorder in [normal, recorded] {
            recorder.record {
                LLMDiagnostic.debugError(.core, "Provider error", status: 503, message: message)
            }
        }
        #expect(normal.entries.isEmpty)
        #expect(!recorded.contains("Sensitive diagnostic"))
        let excerpt = try #require(recorded.entries(at: .debug).first?.privateDetail)
        #expect(excerpt.hasPrefix("Sensitive diagnostic"))
        #expect(excerpt.utf8.count <= 512)
        #expect(excerpt.hasSuffix("…"))
        #expect(!excerpt.contains("\u{FFFD}"))
        #expect(!excerpt.contains("past the end"))
    }

    @Test
    func `Authentication responses and unknown JSON envelopes are omitted`() {
        let recorder = LLMLogRecorder()
        recorder.record {
            for status in [401, 403, 407] {
                LLMDiagnostic.debugError(.core, "Auth", status: status, message: "rejected credential", body: Data("also secret".utf8))
            }
            for value in [#"{"output":"secret"}"#, #"[{"messages":[]}]"#, "data:image/jpeg;base64,abc", "Authorization: Bearer example", "sk-example", "x-api-key: abc"] {
                LLMDiagnostic.debugError(.core, "Provider error", status: 500, message: nil, body: Data(value.utf8))
            }
            for value in ["<think>analysis</think>", #"{"thought":true}"#, #"{"reasoning_content":"private"}"#, #"{"inline_data":"abc"}"#, "AIzaExample"] {
                LLMDiagnostic.debugText(.core, "Failure", value)
            }
        }
        #expect(recorder.entries.isEmpty)
    }

    @Test
    func `An unrecognized plain text gateway failure is private and the HTTP error remains public`() {
        let recorder = LLMLogRecorder()
        recorder.record {
            _ = try? LLMHTTP.decodeBody(String.self, from: Data("gateway timed out".utf8), describing: "the response", status: 502, category: .core) { URLError(.badServerResponse) }
        }
        #expect(recorder.contains("HTTP 502"))
        #expect(!recorder.contains("gateway timed out"))
        #expect(recorder.entries(at: .debug).map(\.privateDetail) == ["gateway timed out"])
    }

    @Test
    func `Echoed credentials and request content never reach debug handlers`() throws {
        let recorder = LLMLogRecorder()
        var request = try URLRequest(url: #require(URL(string: "https://example.test/v1")))
        request.setValue("Bearer synthetic-credential", forHTTPHeaderField: "Authorization")
        request.setValue("gateway-credential", forHTTPHeaderField: "X-Other")
        let body = #"{"messages":[{"role":"user","content":"user input here"},{"role":"assistant","content":"hello","reasoning_content":"opaque-value"}],"instructions":"system instruction"}"#
        request.httpBody = Data(body.utf8)
        recorder.record {
            LLMDiagnostic.withRequest(request) {
                #expect(LLMDiagnostic.token("synthetic-credential") == "redacted")
                #expect(LLMDiagnostic.token("gateway-credential") == "redacted")
                for secret in ["synthetic-credential", "gateway-credential", "user input here", "opaque-value", "system instruction"] {
                    LLMDiagnostic.debugError(.core, "Provider error", status: 400, message: "unexpected \(secret)")
                }
                LLMDiagnostic.debugError(.core, "Provider error", status: 429, message: "Daily quota exceeded")
            }
        }
        #expect(recorder.entries.map(\.privateDetail) == ["Daily quota exceeded"])
    }

    @Test
    func `An opaque or oversized request suppresses risky failure text`() throws {
        let recorder = LLMLogRecorder()
        var request = try URLRequest(url: #require(URL(string: "https://example.test/v1")))
        for data in [Data("opaque".utf8), Data(repeating: 0, count: 300_000)] {
            request.httpBody = data
            recorder.record {
                LLMDiagnostic.withRequest(request) {
                    LLMDiagnostic.debugText(.core, "Failed output", "potential echo")
                }
            }
        }
        #expect(recorder.entries.isEmpty)
    }
}
