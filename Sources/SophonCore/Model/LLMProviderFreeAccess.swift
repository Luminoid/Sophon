//
//  LLMProviderFreeAccess.swift
//  SophonCore
//
//  How a provider can be used without paying. Users bring their own key, so
//  what a fresh account can do decides a catalog's recommended default.
//

import Foundation

/// How a provider can be used without paying, at the provider level.
public enum LLMProviderFreeAccess: Sendable, Hashable {
    /// A standing free tier: some models are callable indefinitely without billing.
    case permanentTier(note: String)
    /// A one-time allowance for new accounts (per-model token quota with an expiry).
    case newUserQuota(note: String)
    /// A one-time signup credit spent at list price.
    case trialCredit(note: String)
    /// Paid from the first token.
    case none

    /// The terms in a sentence or two, for a settings footnote; nil for `none`.
    public var note: String? {
        switch self {
        case let .permanentTier(note), let .newUserQuota(note), let .trialCredit(note): note
        case .none: nil
        }
    }

    /// Whether the provider has a standing free tier, which the catalog's
    /// recommended default must then be on.
    public var isPermanent: Bool {
        if case .permanentTier = self { return true }
        return false
    }
}
