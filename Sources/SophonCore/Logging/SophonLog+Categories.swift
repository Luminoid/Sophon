//
//  SophonLog+Categories.swift
//  SophonCore
//
//  The categories Sophon's lines are written under. Package access, so every
//  provider target logs through them while apps only read the entries.
//

import Foundation

package extension SophonLog.Category {
    /// Shared machinery called directly rather than through a provider client:
    /// the retry loop, transport, decoding, and image encoding.
    static let core = SophonLog.Category("Core")
    /// The Gemini client.
    static let gemini = SophonLog.Category("Gemini")
    /// The client for OpenAI and every OpenAI-compatible endpoint.
    static let openAI = SophonLog.Category("OpenAI")
    /// The Claude client.
    static let anthropic = SophonLog.Category("Anthropic")
    /// Model selection: a stored model resolved to a different one.
    static let models = SophonLog.Category("Models")
}
