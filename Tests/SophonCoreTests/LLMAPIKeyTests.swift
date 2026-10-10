//
//  LLMAPIKeyTests.swift
//  SophonCoreTests
//
//  What a Keychain read amounts to, the error a client throws for each
//  outcome, the masked display form, and the description that keeps a key
//  out of log lines.
//

import Foundation
import Security
import Testing
@testable import SophonCore

struct LLMAPIKeyTests {
    private enum FakeError: Error, Equatable {
        case missing
        case inaccessible(OSStatus)
    }

    // MARK: - Status

    @Test
    func `A Keychain read resolves to stored, missing, or inaccessible`() {
        #expect(LLMAPIKeyStatus.resolve { "abc" } == .stored("abc"))
        #expect(LLMAPIKeyStatus.resolve { nil } == .missing)
        #expect(LLMAPIKeyStatus.resolve { "" } == .missing)
        #expect(LLMAPIKeyStatus.resolve { throw SophonKeychain.KeychainError.loadFailed(errSecInteractionNotAllowed) } == .inaccessible(errSecInteractionNotAllowed))
        #expect(LLMAPIKeyStatus.resolve { throw SophonKeychain.KeychainError.emptyValue } == .missing)
    }

    @Test
    func `Each status throws the caller's own error`() throws {
        let key = try LLMAPIKeyStatus.stored("abc").requireKey(missing: { FakeError.missing }, inaccessible: FakeError.inaccessible)
        #expect(key == "abc")

        #expect(throws: FakeError.missing) {
            _ = try LLMAPIKeyStatus.missing.requireKey(missing: { FakeError.missing }, inaccessible: FakeError.inaccessible)
        }
        #expect(throws: FakeError.inaccessible(-25308)) {
            _ = try LLMAPIKeyStatus.inaccessible(-25308).requireKey(missing: { FakeError.missing }, inaccessible: FakeError.inaccessible)
        }
    }

    // MARK: - Display

    @Test(arguments: [
        ("", "\u{2022}\u{2022}\u{2022}\u{2022}"),
        ("abcd", "\u{2022}\u{2022}\u{2022}\u{2022}"),
        ("abcdefgh", "\u{2022}\u{2022}\u{2022}\u{2022}"),
        ("abcdefghi", "\u{2022}\u{2022}\u{2022}\u{2022}fghi"),
        ("sk-0123456789abcdefghijklmnopqrstuvwxyzAB", "\u{2022}\u{2022}\u{2022}\u{2022}yzAB"),
    ])
    func `A masked key shows its last four characters only when it is long enough`(key: String, expected: String) {
        let masked = LLMAPIKeyStatus.maskedDisplay(of: key)
        #expect(masked == expected)
        #expect(masked.count <= 8)
    }

    @Test
    func `A status never prints the key it carries`() {
        let status = LLMAPIKeyStatus.stored("sk-super-secret-value")
        #expect(!String(describing: status).contains("secret"))
        #expect(!String(reflecting: status).contains("secret"))
        #expect(!"\(status)".contains("secret"))
        #expect("\(status)" == "stored(<redacted>)")
        #expect("\(LLMAPIKeyStatus.missing)" == "missing")
        #expect("\(LLMAPIKeyStatus.inaccessible(-25308))" == "inaccessible(-25308)")
    }
}
