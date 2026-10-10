//
//  LLMSendableTests.swift
//  SophonCoreTests
//
//  Compile-time locks: the types an app stores, passes across tasks, or feeds
//  to a diffable data source keep the conformances that allows.
//

import Foundation
import SophonCore
import Testing

/// The smallest catalog there is, to instantiate the generic types.
private enum OnlyModel: LLMModelPreset {
    case only
    case custom(String)

    static let allStandardCases: [Self] = [.only]
    static let recommendedDefault: Self = .only
    static let recommendedFallback: Self = .only
    static let freeAccess: LLMProviderFreeAccess = .none
    static let verifiedOn = LLMModelInfo.day(2026, 9, 23)

    var customModelID: String? {
        if case let .custom(id) = self { return id }
        return nil
    }

    var info: LLMModelInfo {
        customModelID.map(LLMModelInfo.custom) ?? LLMModelInfo(modelID: "only", displayName: "Only", storageKey: "only")
    }
}

struct LLMSendableTests {
    private func requireSendable(_: (some Sendable).Type) {}
    private func requireHashable(_: (some Hashable).Type) {}

    @Test
    func `Clients and configurations cross isolation as existentials`() {
        requireSendable((any LLMClient).self)
        requireSendable((any LLMProviderConfiguration).self)
        requireSendable(LLMRetryPolicy.self)
        requireSendable(LLMRequestVariant.self)
        requireSendable(LLMAPIKeyStatus.self)
        requireSendable(LLMErrorKind.self)
        requireSendable(LLMErrorDetail.self)
        requireSendable(LLMModelStore<OnlyModel>.self)
    }

    @Test
    func `Catalog and message values are hashable`() {
        requireHashable(LLMMessage.self)
        requireHashable(LLMPart.self)
        requireHashable(LLMRole.self)
        requireHashable(LLMRemoteModel.self)
        requireHashable(LLMModelInfo.self)
        requireHashable(LLMModelPricing.self)
        requireHashable(LLMModelLifecycle.self)
        requireHashable(LLMProviderFreeAccess.self)
        requireHashable(LLMCurrency.self)
        requireHashable(LLMErrorKind.self)
    }
}
