//
//  LLMErrorCopyTests.swift
//  SophonCoreTests
//
//  The copy SophonCore ships resolves from its own bundle: the cases every
//  provider shares and the Keychain errors.
//

import Foundation
import SophonCore
import Testing

struct LLMErrorCopyTests {
    @Test(arguments: [
        LLMErrorCopy.invalidResponse, .imageEncodingFailed,
        .emptyInput, .responseTruncated, .requestTooLarge, .apiKeyInaccessible,
    ])
    func `Shared error copy resolves from SophonCore's bundle`(copy: LLMErrorCopy) {
        #expect(!copy.text.isEmpty)
        #expect(!copy.text.hasPrefix("llm.error."), "\(copy) resolved to its raw key")
    }

    @Test
    func `The rate-limit sentence names a wait of a second or more, rounded up`() {
        let generic = LLMErrorCopy.rateLimited()
        #expect(!generic.isEmpty && !generic.hasPrefix("llm.error."))
        let namesAWait = generic.contains(where: \.isNumber)
        #expect(!namesAWait, "the generic sentence names no wait")

        let named = LLMErrorCopy.rateLimited(retryAfter: 37)
        #expect(named.contains("37"))
        #expect(named != generic)
        #expect(!named.contains("llm.error.") && !named.contains("%@"))
        #expect(LLMErrorCopy.rateLimited(retryAfter: 36.2).contains("37"), "a fraction rounds up, never under the server's wait")
        #expect(LLMErrorCopy.rateLimited(retryAfter: 1).contains("1"))
    }

    @Test
    func `A wait over a minute is spelled in minutes and seconds`() {
        let text = LLMErrorCopy.rateLimited(retryAfter: 90)
        #expect(text.contains("30"))
        #expect(!text.contains("90"), "90 seconds reads as a minute and 30 seconds")
    }

    @Test(arguments: [nil, 0, 0.4, 0.999, -5, .infinity, .nan] as [TimeInterval?])
    func `No wait, or one under a second, keeps the generic sentence`(retryAfter: TimeInterval?) {
        #expect(LLMErrorCopy.rateLimited(retryAfter: retryAfter) == LLMErrorCopy.rateLimited())
    }

    @Test
    func `A wait past the ceiling is capped, never a trap`() {
        let text = LLMErrorCopy.rateLimited(retryAfter: 1e300)
        #expect(text == LLMErrorCopy.rateLimited(retryAfter: LLMRetryPolicy.delayCeiling))
        #expect(text != LLMErrorCopy.rateLimited())
    }

    @Test
    func `A network error carries the system's detail`() {
        let text = LLMErrorCopy.networkError(detail: "The request timed out.")
        #expect(text.contains("The request timed out."))
        #expect(!text.contains("llm.error.") && !text.contains("%@"))
    }

    @Test
    func `Keychain errors carry localized copy with the status`() throws {
        let empty = try #require(SophonKeychain.KeychainError.emptyValue.errorDescription)
        #expect(!empty.isEmpty && !empty.contains("llm.error."))

        let save = try #require(SophonKeychain.KeychainError.saveFailed(-25308).errorDescription)
        #expect(save.contains("-25308"))
        #expect(!save.contains("llm.error.") && !save.contains("%d"))

        let load = try #require(SophonKeychain.KeychainError.loadFailed(-34018).errorDescription)
        #expect(load.contains("-34018"))
        #expect(!load.contains("llm.error.") && !load.contains("%d"))
        #expect(save != load)
    }
}
