//
//  AnthropicModel.swift
//  SophonAnthropic
//
//  The Anthropic (Claude) catalog type: its cases, the custom-ID escape
//  hatch, and the key hint. The model list (presets, metadata, lifecycle,
//  recommended pair) lives in AnthropicModel+Catalog.swift.
//

import Foundation
import SophonCore

/// Anthropic (Claude) presets.
public enum AnthropicModel: LLMModelPreset {
    case claudeOpus55
    case claudeSonnet55
    case claudeHaiku55
    case claudeOpus5
    case claudeSonnet5
    case claudeHaiku45
    case claudeFable52
    case claudeFable51
    case claudeFable5
    case claudeOpus48
    case claudeOpus47
    case claudeOpus46
    case claudeSonnet46
    case claudeOpus45
    case claudeSonnet45
    case custom(String)

    /// Where the user gets an API key, for settings hints.
    public static let keyHintURL = URL(string: "https://platform.claude.com/settings/keys")

    public var customModelID: String? {
        if case let .custom(id) = self { return id }
        return nil
    }
}
