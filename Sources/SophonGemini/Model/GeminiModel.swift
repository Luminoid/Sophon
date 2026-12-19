//
//  GeminiModel.swift
//  SophonGemini
//
//  The Gemini API catalog type: its cases, the custom-ID escape hatch and
//  how a custom ID enters the request path, and the key hint. The model list
//  (presets, metadata, lifecycle, recommended pair) lives in
//  GeminiModel+Catalog.swift.
//

import Foundation
import SophonCore

/// Gemini API model selection. Persisted as a stable storage key in
/// `UserDefaults` so a renamed display string never strands a user's choice.
public enum GeminiModel: LLMModelPreset {
    case gemini25FlashLite
    case gemini25Flash
    case gemini25Pro
    case gemini3Flash
    case gemini31FlashLite
    case gemini31Pro
    case gemini35FlashLite
    case gemini35Flash
    case gemini36Flash
    case gemini37Flash
    case gemini38Flash
    case gemini4Carbon
    case gemini4Hydrogen
    case gemini4Neon
    case geminiHelium
    case custom(String)

    /// Where the user gets an API key, for settings hints.
    public static let keyHintURL = URL(string: "https://aistudio.google.com/apikey")

    public var customModelID: String? {
        if case let .custom(id) = self { return id }
        return nil
    }

    /// A custom ID as the request path takes it: trimmed, and without the
    /// `models/` prefix the model list and Google's docs write, since the base
    /// URL already ends in `models/` (Google's own SDKs accept both forms).
    static func requestID(forCustom id: String) -> String {
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("models/") ? String(trimmed.dropFirst("models/".count)) : trimmed
    }
}
