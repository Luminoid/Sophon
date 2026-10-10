//
//  LLMMessageTests.swift
//  SophonCoreTests
//
//  Locks the neutral message types: role names, part accessors, and the
//  direct JSON encoding consumers relied on since 0.1.
//

import Foundation
import SophonCore
import SophonTestSupport
import Testing

struct LLMMessageTests {
    @Test
    func `Roles are written by their neutral names`() {
        #expect(LLMRole(rawValue: "user") == .user)
        #expect(LLMRole(rawValue: "assistant") == .assistant)
        #expect(LLMRole(rawValue: "system") == .system)
        #expect(LLMRole(rawValue: "model") == nil, "provider spellings belong to the provider targets")
        #expect(LLMMessage(parts: []).role == nil)
    }

    @Test
    func `Messages and parts are hashable, for diffable pickers and sets`() {
        let first = LLMMessage(parts: [.text("hi")], role: .user)
        let second = LLMMessage(parts: [.text("hi")], role: .assistant)
        #expect(Set([first, second, first]).count == 2)
    }

    @Test
    func `Part accessors distinguish text from media`() {
        let text = LLMPart.text("hi")
        let media = LLMPart.inlineData(mimeType: "image/png", data: "QUJD")
        #expect(!text.isMedia)
        #expect(text.text == "hi")
        #expect(text.mimeType == nil)
        #expect(media.isMedia)
        #expect(media.mimeType == "image/png")
        #expect(media.text == nil)
    }

    @Test
    func `Parts and messages encode in the historical JSON shape`() throws {
        let part = try encodeToDictionary(LLMPart.inlineData(mimeType: "application/pdf", data: "QUJD"))
        let inline = try #require(part["inlineData"] as? [String: Any])
        #expect(inline["mimeType"] as? String == "application/pdf")
        #expect(inline["data"] as? String == "QUJD")

        let text = try encodeToDictionary(LLMPart.text("hello"))
        #expect(text["text"] as? String == "hello")

        let message = try encodeToDictionary(LLMMessage(parts: [.text("hello")], role: .assistant))
        #expect(message["role"] as? String == "assistant")
        #expect((message["parts"] as? [[String: Any]])?.count == 1)

        let anonymous = try encodeToDictionary(LLMMessage(parts: [.text("hello")]))
        #expect(anonymous["role"] == nil)
    }

    @Test
    func `A plain-text payload decodes only from base64 of UTF-8 text`() {
        #expect(LLMPart.decodedPlainText(Data("Hello, document".utf8).base64EncodedString()) == "Hello, document")
        #expect(LLMPart.decodedPlainText("not base64 at all!") == nil)
        #expect(LLMPart.decodedPlainText("//79/w==") == nil, "valid base64 of bytes that are not UTF-8")
    }

    @Test
    func `A conversation mentions JSON when any text part says so, in any case`() {
        let plain = [LLMMessage(parts: [.text("Name a fern.")], role: .user)]
        #expect(!plain.mentionsJSON)
        let mentioning = plain + [LLMMessage(parts: [.inlineData(mimeType: "image/png", data: "QUJD"), .text("Answer as Json.")], role: .system)]
        #expect(mentioning.mentionsJSON)
        #expect(LLMMessage.jsonOnlyInstruction == "Respond only with a JSON object.")
    }

    private func encodeToDictionary(_ value: some Encodable) throws -> [String: Any] {
        try LLMTestSupport.encodeToDictionary(value)
    }
}
