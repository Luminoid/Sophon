//
//  LLMCatalogAudit.swift
//  SophonCore
//
//  Invariants every model catalog must hold, as a list of violations so a
//  single test per catalog can lock them: unique keys and IDs, storage-key
//  round-tripping, successor chains that end at a current preset, recommended
//  default/fallback presets that are current and distinct, the free-tier
//  rule, display names without a lifecycle or tier suffix, prices, context
//  windows, and generations that are real numbers, and lifecycle dates that
//  agree with the day the catalog was verified. `staleness` and `upcomingChanges` are the two checks that
//  depend on the calendar; they belong in a release gate or a scheduled run,
//  never in the ordinary test suite.
//

import Foundation

/// Consistency checks for a model catalog.
public enum LLMCatalogAudit {
    /// Empty when the catalog is consistent; otherwise one line per violation.
    /// Dates are read against `asOf`, the catalog's own `verifiedOn` when
    /// omitted, so the result never depends on the day the check runs.
    public static func violations<Model: LLMModelPreset>(in _: Model.Type, asOf date: Date? = nil) -> [String] {
        var violations: [String] = []
        let presets = Model.allStandardCases
        let asOf = date ?? Model.verifiedOn

        var seenKeys: Set<String> = []
        var seenIDs: Set<String> = []
        for preset in presets {
            if preset.isCustom {
                violations.append("\(preset.modelID): custom values do not belong in allStandardCases")
            }
            if !seenKeys.insert(preset.storageKey).inserted {
                violations.append("\(preset.modelID): duplicate storage key \(preset.storageKey)")
            }
            if !seenIDs.insert(preset.modelID).inserted {
                violations.append("\(preset.modelID): duplicate model ID")
            }
            if Model.from(storageKey: preset.storageKey) != preset {
                violations.append("\(preset.modelID): storage key \(preset.storageKey) does not round-trip")
            }
            violations.append(contentsOf: successorViolations(of: preset, in: Model.self))
            violations.append(contentsOf: dateViolations(of: preset, asOf: asOf))
            violations.append(contentsOf: metadataViolations(of: preset))
        }

        for (name, preset) in [("recommendedDefault", Model.recommendedDefault), ("recommendedFallback", Model.recommendedFallback)] {
            if !presets.contains(preset) {
                violations.append("\(name) \(preset.modelID) is not in allStandardCases")
            }
            if !preset.info.lifecycle.isCurrent {
                violations.append("\(name) \(preset.modelID) is not current")
            }
        }
        if Model.recommendedDefault == Model.recommendedFallback {
            violations.append("recommendedDefault and recommendedFallback must differ")
        }
        violations.append(contentsOf: freeTierViolations(in: Model.self))

        return violations
    }

    /// Successor edges that take a free-tier preset to a paid one in a catalog
    /// with a permanent free tier, as "from -> to" model IDs. A key without
    /// billing fails on the paid model with a status that never resets the
    /// selection, so each such edge is a decision to make on purpose; a
    /// catalog's test locks the list it accepts.
    public static func freeToPaidSuccessors<Model: LLMModelPreset>(in _: Model.Type) -> [String] {
        guard Model.freeAccess.isPermanent else { return [] }
        return Model.allStandardCases.compactMap { preset in
            guard preset.hasFreeTier, let successor = preset.successor, !successor.hasFreeTier else { return nil }
            return "\(preset.modelID) -> \(successor.modelID)"
        }
    }

    /// What in the catalog needs an edit by `date`: a shutdown day that has
    /// passed while the preset still reads deprecated, a dated price whose
    /// last day has passed, and a verification day older than
    /// `maxVerificationAgeDays`. One line per finding, empty when the catalog
    /// is fresh. Unlike `violations`, the result changes with the calendar,
    /// so it belongs in a release gate or a scheduled run.
    public static func staleness<Model: LLMModelPreset>(
        in _: Model.Type,
        asOf date: Date,
        maxVerificationAgeDays: Int = 30
    ) -> [String] {
        var findings: [String] = []
        for preset in Model.allStandardCases {
            if case let .deprecated(shutdown?) = preset.info.lifecycle, !preset.info.lifecycle.isServed(asOf: date) {
                findings.append("\(preset.modelID): shut down on \(dayText(shutdown)), still marked deprecated; mark it retired")
            }
            if preset.info.lifecycle.isServed(asOf: date), let priceEnd = preset.info.pricing?.validThrough,
               date >= priceEnd.addingTimeInterval(LLMModelInfo.secondsPerDay) {
                findings.append("\(preset.modelID): its price held through \(dayText(priceEnd)); record the new one")
            }
        }
        let age = date.timeIntervalSince(Model.verifiedOn)
        if age > TimeInterval(maxVerificationAgeDays) * LLMModelInfo.secondsPerDay {
            findings.append("catalog verified on \(dayText(Model.verifiedOn)), \(Int(age / LLMModelInfo.secondsPerDay)) days ago; verify it again")
        }
        return findings
    }

    /// What the catalog already knows is coming within `horizonDays` of
    /// `date`: shutdowns of presets that are correctly marked deprecated, and
    /// dated prices about to end. Nothing here needs an edit yet; it is the
    /// list to read before a release.
    public static func upcomingChanges<Model: LLMModelPreset>(
        in _: Model.Type,
        asOf date: Date,
        horizonDays: Int = 90
    ) -> [String] {
        let horizon = TimeInterval(horizonDays) * LLMModelInfo.secondsPerDay
        var changes: [String] = []
        for preset in Model.allStandardCases {
            if case let .deprecated(shutdown?) = preset.info.lifecycle,
               preset.info.lifecycle.isServed(asOf: date), shutdown.timeIntervalSince(date) <= horizon {
                changes.append("\(preset.modelID): shuts down on \(dayText(shutdown))")
            }
            if preset.info.lifecycle.isServed(asOf: date), let priceEnd = preset.info.pricing?.validThrough,
               date < priceEnd.addingTimeInterval(LLMModelInfo.secondsPerDay), priceEnd.timeIntervalSince(date) <= horizon {
                changes.append("\(preset.modelID): its price holds through \(dayText(priceEnd))")
            }
        }
        return changes
    }

    // MARK: - Helpers

    /// Suffixes a display name must not carry: the tier and the lifecycle are metadata.
    private static let bannedDisplayNameSuffixes = ["(free)", "(retired)"]

    private static func successorViolations<Model: LLMModelPreset>(of preset: Model, in _: Model.Type) -> [String] {
        var seen: Set<String> = [preset.modelID]
        var cursor = preset
        while let next = cursor.successor {
            if !seen.insert(next.modelID).inserted {
                return ["\(preset.modelID): successor chain cycles through \(next.modelID)"]
            }
            if !Model.allStandardCases.contains(next) {
                return ["\(preset.modelID): successor \(next.modelID) is not a catalog preset"]
            }
            cursor = next
        }
        if preset.isDeprecated, cursor.isDeprecated {
            return ["\(preset.modelID): deprecated preset needs a successor chain ending at a current preset (ends at \(cursor.modelID))"]
        }
        if cursor != preset, cursor.isDeprecated {
            return ["\(preset.modelID): successor chain ends at \(cursor.modelID), which is not current"]
        }
        return []
    }

    /// A catalog verified on `asOf` cannot know a release after that day,
    /// still call a model deprecated once its shutdown day is over, or call
    /// one retired ahead of the day.
    private static func dateViolations(of preset: some LLMModelPreset, asOf: Date) -> [String] {
        var violations: [String] = []
        let endOfDay = LLMModelInfo.startOfUTCDay(asOf).addingTimeInterval(LLMModelInfo.secondsPerDay)
        if let release = preset.info.releaseDate, release >= endOfDay {
            violations.append("\(preset.modelID): release date \(dayText(release)) is after the catalog's verification day")
        }
        switch preset.info.lifecycle {
        case .current:
            break
        case let .deprecated(shutdown):
            if let shutdown, !preset.info.lifecycle.isServed(asOf: asOf) {
                violations.append("\(preset.modelID): shutdown \(dayText(shutdown)) had passed by the catalog's verification day; mark it retired")
            }
        case let .retired(date):
            if let date, date >= endOfDay {
                violations.append("\(preset.modelID): retired on \(dayText(date)), after the catalog's verification day; mark it deprecated until then")
            }
        }
        return violations
    }

    /// A display name that says what the metadata already says (the UI
    /// renders tier and lifecycle from `info`), and numbers no provider
    /// publishes: a negative or non-finite price, an empty context window, a
    /// non-finite generation.
    private static func metadataViolations(of preset: some LLMModelPreset) -> [String] {
        var violations: [String] = []
        let info = preset.info
        if let suffix = bannedDisplayNameSuffixes.first(where: { info.displayName.localizedCaseInsensitiveContains($0) }) {
            violations.append("\(preset.modelID): display name \"\(info.displayName)\" carries \(suffix); tier and lifecycle come from info")
        }
        if let pricing = info.pricing {
            for (side, price) in [("input", pricing.inputPerMillion), ("output", pricing.outputPerMillion)] where !price.isFinite || price < 0 {
                violations.append("\(preset.modelID): \(side) price \(price) is not a finite, non-negative number")
            }
        }
        if let contextWindow = info.contextWindow, contextWindow <= 0 {
            violations.append("\(preset.modelID): context window \(contextWindow) is not positive")
        }
        if let generation = info.generation, !generation.isFinite {
            violations.append("\(preset.modelID): generation \(generation) is not a finite number")
        }
        return violations
    }

    /// Where the provider has a permanent free tier, the recommended default
    /// is on it (the out-of-box experience works with no billing enabled);
    /// where it has none, no preset claims to be free.
    private static func freeTierViolations<Model: LLMModelPreset>(in _: Model.Type) -> [String] {
        if Model.freeAccess.isPermanent {
            var violations: [String] = []
            if !Model.recommendedDefault.hasFreeTier {
                violations.append("recommendedDefault \(Model.recommendedDefault.modelID) must be on the provider's permanent free tier")
            }
            if Model.currentFreeTier.isEmpty {
                violations.append("the provider has a permanent free tier, but no current preset is on it")
            }
            return violations
        }
        return Model.allStandardCases.filter(\.hasFreeTier).map {
            "\($0.modelID): marked free, but the provider has no permanent free tier"
        }
    }

    private static func dayText(_ date: Date) -> String {
        date.formatted(.iso8601.year().month().day().dateSeparator(.dash))
    }
}
