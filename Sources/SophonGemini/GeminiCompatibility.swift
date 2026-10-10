//
//  GeminiCompatibility.swift
//  SophonGemini
//
//  The Gemini-era names of the shared Core types, so consumers written
//  against Sophon 0.1 / 0.2 keep compiling. `GeminiSchema` encoded directly
//  still produces Gemini's `responseSchema` dialect (uppercase types,
//  `propertyOrdering`); `GeminiPart` / `GeminiContent` still encode with the
//  0.1 keys. `GeminiContent` takes Gemini's role names ("user", "model") as it
//  always did; its `role` property is now the neutral `LLMRole`.
//  `GeminiModelStore.init(configuration:)` lives in
//  `Model/GeminiModelStore.swift`.
//

import SophonCore

/// The pre-0.3 name of `LLMSchema`.
public typealias GeminiSchema = LLMSchema
/// The pre-0.3 name of `LLMPart`.
public typealias GeminiPart = LLMPart
/// The pre-0.3 name of `LLMMessage`.
public typealias GeminiContent = LLMMessage
/// The pre-0.3 name of `LLMRetryPolicy`.
public typealias GeminiRetryPolicy = LLMRetryPolicy
/// The pre-0.3 name of `LLMRequestVariant`.
public typealias GeminiRequestVariant = LLMRequestVariant
/// The model store specialized for the Gemini catalog.
public typealias GeminiModelStore = LLMModelStore<GeminiModel>

public extension LLMRole {
    /// Maps a Gemini role name onto the neutral set: "user", "model" (the
    /// assistant turn), "system", and the neutral "assistant". Unknown names
    /// return nil.
    init?(geminiRole: String) {
        switch geminiRole.lowercased() {
        case "user": self = .user
        case "model", "assistant": self = .assistant
        case "system": self = .system
        default: return nil
        }
    }
}

public extension LLMMessage {
    /// A message tagged with a Gemini role name, as `GeminiContent` accepted
    /// since 0.1. Unknown names leave the role nil.
    init(parts: [LLMPart], role: String) {
        self.init(parts: parts, role: LLMRole(geminiRole: role))
    }

    /// The same for an optional name, which `GeminiContent` also accepted.
    /// Disfavored so that a literal `nil` keeps resolving to the `LLMRole?`
    /// initializer.
    @_disfavoredOverload
    init(parts: [LLMPart], role: String?) {
        self.init(parts: parts, role: role.flatMap(LLMRole.init(geminiRole:)))
    }
}
