//
//  LLMModelStore.swift
//  SophonCore
//
//  Persistence and per-app resolution for a model selection. Reads/writes the
//  configured UserDefaults keys, scopes resolution to the app's catalog, and
//  walks the successor chain for models the app has pruned.
//

import Foundation

/// Persists a model selection and resolves it against the presets an app
/// offers, so the client never runs a model the app's own picker cannot show.
public struct LLMModelStore<Model: LLMModelPreset>: Sendable {
    /// `UserDefaults` is documented thread-safe but not marked `Sendable`, so
    /// this one property opts out of the check; the rest stay checked.
    public nonisolated(unsafe) let defaults: UserDefaults
    public let modelDefaultsKey: String
    public let customModelDefaultsKey: String
    /// Model for new installs with no stored selection.
    public let defaultModel: Model
    /// Stable safety net when a selected model is retired.
    public let fallbackModel: Model
    /// The presets this app offers. A stored model outside this list resolves
    /// through `successor`, then `fallbackModel`. `defaultModel` and
    /// `fallbackModel` are expected to be members; should either fall outside
    /// (a narrowed roster), an offered preset stands in for it (see
    /// `resolvedFallback`), so the app never runs a model its own picker
    /// can't show.
    public let availableModels: [Model]

    public init(
        defaults: UserDefaults,
        modelDefaultsKey: String,
        customModelDefaultsKey: String,
        defaultModel: Model,
        fallbackModel: Model,
        availableModels: [Model]
    ) {
        self.defaults = defaults
        self.modelDefaultsKey = modelDefaultsKey
        self.customModelDefaultsKey = customModelDefaultsKey
        self.defaultModel = defaultModel
        self.fallbackModel = fallbackModel
        self.availableModels = availableModels
    }

    /// The currently selected model. New installs with no stored selection get
    /// `defaultModel`. A stored model outside the app's catalog is walked
    /// through the successor chain, then falls back to `fallbackModel`.
    /// A valid `custom` passes through, as the preset it names when the app
    /// offers one. The result is always a model the app offers (see
    /// `availableModels`).
    ///
    /// Whenever the result is not the model the selection names, a `.notice`
    /// line under `SophonLog`'s `Models` category names both presets, once per
    /// pair for the life of the process.
    public var current: Model {
        guard let key = defaults.string(forKey: modelDefaultsKey) else {
            let resolved = offered(defaultModel)
            noteSubstitution(of: defaultModel.modelID, by: resolved, reason: "the default model is not offered")
            return resolved
        }
        let customID = defaults.string(forKey: customModelDefaultsKey)
        guard let stored = Model.from(storageKey: key, customModelID: customID),
              stored.customModelID.map(LLMModelID.isSafeForSelection) ?? true,
              !stored.isCustom || LLMModelID.isSafeForSelection(stored.modelID) else {
            let resolved = offered(fallbackModel)
            noteSubstitution(of: nil, by: resolved, reason: "the stored key names no known model")
            return resolved
        }
        let resolved = resolveToCatalog(stored)
        noteSubstitution(of: stored.modelID, by: resolved, reason: "the stored model is not offered")
        return resolved
    }

    /// The model a retired selection falls back to: `fallbackModel` when the
    /// app offers it (a custom ID always counts) and it is not the current
    /// selection, otherwise an offered preset other than the current
    /// selection, which is the one that just failed. Both the persisted reset
    /// and the client's same-call retry use it. It equals the current
    /// selection only when the roster offers nothing else.
    public var resolvedFallback: Model {
        resolvedFallback(avoiding: [])
    }

    /// `resolvedFallback`, also passing over `retiredIDs`: models the provider
    /// already reported retired, so a selection is never reset onto one of
    /// them. When every offered model is passed over, the current selection.
    public func resolvedFallback(avoiding retiredIDs: Set<String>) -> Model {
        let failing = current
        let avoided = retiredIDs.union([failing.modelID])
        if !avoided.contains(fallbackModel.modelID), fallbackModel.isCustom || availableModels.contains(fallbackModel) {
            return fallbackModel
        }
        if !retiredIDs.isEmpty, !availableModels.contains(where: { !avoided.contains($0.modelID) }) {
            return failing
        }
        return standIn(for: fallbackModel, avoiding: avoided)
    }

    /// What a provider's "model retired" answer meant for the stored selection.
    public enum RetirementOutcome: Sendable, Equatable {
        /// The selection named the failing model and now names `model` (the
        /// failing model itself only when nothing else is offered).
        case reset(to: Model)
        /// An earlier call already moved the selection off the failing model;
        /// the request was built before that, so it is retried, not pinned.
        case alreadyReset
        /// The request named a model the selection never did (a per-call
        /// override): the selection is kept.
        case pinned
    }

    /// Applies a provider's "model retired" answer for `failingID`, the model
    /// the request named. `retired` is the client's record of models reported
    /// retired; the failing model joins it, and the reset passes over all of
    /// them, so a selection whose default and fallback are both gone stops
    /// moving instead of swapping between the two on every call.
    public func recordRetirement(of failingID: String, retired: inout Set<String>) -> RetirementOutcome {
        let stored = current.modelID
        guard failingID == stored else {
            return retired.contains(failingID) ? .alreadyReset : .pinned
        }
        retired.insert(failingID)
        let fallback = resolvedFallback(avoiding: retired)
        if fallback.modelID != stored {
            select(fallback)
        }
        return .reset(to: fallback)
    }

    /// `recordRetirement(of:retired:)` with the warning every client writes
    /// about it. `verdict` is what the provider answered, as the line puts it
    /// after the model ID ("returned 404 (retired)", "is unknown (HTTP 400)").
    package func applyRetirement(
        of failingID: String,
        retired: inout Set<String>,
        providerName: String,
        verdict: String,
        category: SophonLog.Category
    ) -> RetirementOutcome {
        let stored = current.modelID
        let outcome = recordRetirement(of: failingID, retired: &retired)
        let failed = "\(providerName) model '\(Self.logModelID(failingID))' \(verdict)"
        switch outcome {
        case let .reset(to: fallback) where fallback.modelID == failingID:
            SophonLog.warning(category, "\(failed); no other model is offered, so the selection is kept")
        case let .reset(to: fallback):
            SophonLog.warning(category, "\(failed); reset selection to \(Self.logModelID(fallback.modelID))")
        case .alreadyReset:
            SophonLog.warning(category, "\(failed); an earlier call already moved the selection to \(Self.logModelID(stored))")
        case .pinned:
            SophonLog.warning(category, "\(failed); the stored selection '\(Self.logModelID(stored))' is kept")
        }
        return outcome
    }

    /// Persist a model selection (both the storage key and, for `custom`, the
    /// ID, trimmed of surrounding whitespace). A custom ID that names a preset
    /// the app offers is stored as that preset. Invalid custom IDs leave the
    /// selection unchanged.
    public func select(_ model: Model) {
        if let customID = model.customModelID {
            guard LLMModelID.isSafeForSelection(customID.trimmingCharacters(in: .whitespacesAndNewlines)),
                  LLMModelID.isSafeForSelection(model.modelID.trimmingCharacters(in: .whitespacesAndNewlines)) else { return }
        }
        let model = offeredPreset(for: model)
        defaults.set(model.storageKey, forKey: modelDefaultsKey)
        if let customID = model.customModelID {
            defaults.set(customID.trimmingCharacters(in: .whitespacesAndNewlines), forKey: customModelDefaultsKey)
        }
    }

    /// Persists `resolvedFallback` as the selected model. The clients go
    /// through `recordRetirement(of:retired:)`, which also remembers the
    /// failing model.
    public func resetToFallback() {
        select(resolvedFallback)
    }

    /// A custom ID can identify a private deployment or a fine-tuned model.
    package static func logModelID(_ id: String) -> String {
        Model.allStandardCases.contains { $0.modelID == id } ? id : "custom"
    }

    /// Logs that `original` resolved to `resolved`, once per pair, when they differ.
    private func noteSubstitution(of original: String?, by resolved: Model, reason: String) {
        guard original != resolved.modelID else { return }
        let original = original.map(Self.logModelID) ?? "an unknown storage key"
        let replacement = Self.logModelID(resolved.modelID)
        let key = LLMDiagnostic.token(modelDefaultsKey)
        SophonLog.once(
            "models.\(key).\(original)->\(replacement)",
            .notice,
            .models,
            "\(key): using \(replacement) in place of \(original); \(reason) (successor chain or stand-in)"
        )
    }

    private func resolveToCatalog(_ model: Model) -> Model {
        if model.isCustom { return offeredPreset(for: model) }
        var candidate = model
        // Hop cap: a catalog edit that accidentally forms a successor cycle must
        // resolve to the fallback, not hang every `current` read.
        var hops = 0
        while !availableModels.contains(candidate) {
            guard hops < Model.allStandardCases.count, let next = candidate.successor else {
                return offered(fallbackModel)
            }
            candidate = next
            hops += 1
        }
        return candidate
    }

    /// A custom ID that names a preset the app offers, as that preset, so the
    /// catalog's facts (name, tier, sampling support) apply and a picker checks
    /// the preset's row. Any other model comes back unchanged, a custom ID
    /// naming a preset outside the roster included: typing a model the app no
    /// longer offers is a deliberate choice the successor chain must not undo.
    private func offeredPreset(for model: Model) -> Model {
        guard model.isCustom else { return model }
        // The ID as sent, so a catalog's own normalization (Gemini drops a leading `models/`) counts.
        let id = model.modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        return availableModels.first { $0.modelID == id } ?? model
    }

    /// `model` when the app offers it (custom IDs always do). Otherwise the
    /// stand-in, in this order: the app's default, the first free-tier preset
    /// the provider still serves, the first preset it still serves, the first
    /// offered preset. Rosters list the flagship first in most catalogs, and a
    /// silent substitution must not land on the most expensive model.
    /// `standIn` leaves the IDs in `avoided` out of the candidates; `model`
    /// itself when the roster is empty.
    private func offered(_ model: Model) -> Model {
        if model.isCustom || availableModels.contains(model) { return model }
        return standIn(for: model, avoiding: [])
    }

    private func standIn(for model: Model, avoiding avoided: Set<String>) -> Model {
        let candidates = availableModels.filter { !avoided.contains($0.modelID) }
        if candidates.contains(defaultModel) { return defaultModel }
        let served = candidates.filter { !$0.isDeprecated }
        return served.first(where: \.hasFreeTier) ?? served.first ?? candidates.first ?? availableModels.first ?? model
    }
}
