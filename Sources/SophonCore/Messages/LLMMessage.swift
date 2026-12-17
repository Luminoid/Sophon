//
//  LLMMessage.swift
//  SophonCore
//
//  Provider-neutral message and part types. Provider targets map them onto
//  their wire formats (Gemini `contents`, OpenAI `messages`/`input`, Anthropic
//  `messages` + `system`). Both types are `Encodable` in the plain JSON shape
//  Sophon 0.1 and 0.2 produced (`{"text": ...}` / `{"inlineData": {...}}`,
//  `{"role": ..., "parts": [...]}`, the same keys; the role is written by its
//  neutral name, so the assistant turn reads "assistant"). The provider DTOs
//  decide the actual wire form.
//

import Foundation

/// Conversation role, by its neutral name. Providers spell these differently
/// on the wire; each provider target does its own mapping.
public enum LLMRole: String, Sendable, Hashable, Encodable {
    case user
    case assistant
    case system
}

/// One piece of a message: text, or base64-encoded inline media.
public enum LLMPart: Sendable, Hashable, Encodable {
    case text(String)
    /// Base64-encoded media (image, PDF) sent inline. Media parts go before the
    /// instruction text so the model reads the prompt in the context of the
    /// already-ingested documents.
    case inlineData(mimeType: String, data: String)

    /// Whether the part is inline media rather than text.
    public var isMedia: Bool {
        if case .inlineData = self { return true }
        return false
    }

    /// The MIME type of an inline-data part; nil for text.
    public var mimeType: String? {
        if case let .inlineData(mimeType, _) = self { return mimeType }
        return nil
    }

    /// The text of a text part; nil for media.
    public var text: String? {
        if case let .text(text) = self { return text }
        return nil
    }

    /// `{"text": ...}` or `{"inlineData": {"mimeType": ..., "data": ...}}`.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case let .text(text):
            try container.encode(["text": text])
        case let .inlineData(mimeType, data):
            try container.encode(InlineDataPayload(inlineData: InlineDataPayload.Content(mimeType: mimeType, data: data)))
        }
    }
}

package extension LLMPart {
    /// The text a base64 `text/plain` payload carries, for wires that take a
    /// plain-text document as text; nil when it is not base64 of UTF-8 text,
    /// since sending it empty would hand the model a document that says nothing.
    static func decodedPlainText(_ base64: String) -> String? {
        Data(base64Encoded: base64).flatMap { String(data: $0, encoding: .utf8) }
    }
}

private struct InlineDataPayload: Encodable {
    let inlineData: Content

    struct Content: Encodable {
        let mimeType: String
        let data: String
    }
}

/// A role-tagged message. A nil role means "the single user turn" for
/// providers that infer it (Gemini single-turn requests).
public struct LLMMessage: Sendable, Hashable, Encodable {
    /// Who the message is from; nil for the single user turn of a one-shot request.
    public let role: LLMRole?
    /// The message's text and media, in the order the model reads them.
    public let parts: [LLMPart]

    /// Provider continuation data is never included in the portable message's
    /// encoding or its text. Only the originating client can recover it.
    private var continuation: Continuation?

    private struct Continuation: Sendable, Hashable, CustomDebugStringConvertible, CustomReflectable {
        let owner: UUID
        let value: String
        var debugDescription: String { "<private>" }
        var customMirror: Mirror { Mirror(self, children: [:]) }
    }

    package init(assistantText: String, continuation: String?, owner: UUID) {
        self.init(parts: [.text(assistantText)], role: .assistant)
        self.continuation = continuation.map { Continuation(owner: owner, value: $0) }
    }

    package func continuation(for owner: UUID?) -> String? {
        guard let owner, continuation?.owner == owner, role == .assistant else { return nil }
        return continuation?.value
    }

    public init(parts: [LLMPart], role: LLMRole? = nil) {
        self.role = role
        self.parts = parts
    }

    /// `{"role": "user", "parts": [...]}`; the role is omitted when nil.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(role, forKey: .role)
        try container.encode(parts, forKey: .parts)
    }

    private enum CodingKeys: String, CodingKey {
        case role, parts
    }
}

package extension LLMMessage {
    /// What a JSON request without a schema adds to the last user turn when
    /// no message mentions JSON: `json_object` endpoints reject a prompt that
    /// never says the word, and Claude has no JSON mode to ask for.
    static let jsonOnlyInstruction = "Respond only with a JSON object."
}

package extension Sequence<LLMMessage> {
    /// Whether a text part of any message says "JSON", in any case.
    var mentionsJSON: Bool {
        contains { message in
            message.parts.contains { $0.text?.localizedCaseInsensitiveContains("json") == true }
        }
    }
}
