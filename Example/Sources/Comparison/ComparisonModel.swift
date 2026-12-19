//
//  ComparisonModel.swift
//  SophonExample
//

import Foundation
import SophonCore

struct ComparisonModel: Identifiable {
    struct Identity: Hashable {
        let provider: String
        let modelID: String
    }

    let provider: String
    let info: LLMModelInfo
    let verifiedOn: Date?
    let priceSource: String?

    var id: Identity { Identity(provider: provider, modelID: info.modelID) }
    var isAddition: Bool { verifiedOn == nil }
    var hasFreeTier: Bool { !isAddition && info.tier == .free }
    var acceptsImages: Bool { !isAddition && info.supportsImageInput }

    var unlistedPrice: String {
        if isAddition { return "Unknown" }
        if hasFreeTier { return "Free" }
        return info.modelID == "openrouter/auto" ? "Variable" : "Not listed"
    }

    init(provider: String, catalogKey: String, info: LLMModelInfo, verifiedOn: Date) {
        self.provider = provider
        self.info = info
        // Custom model defaults are request settings, not verified catalog facts.
        self.verifiedOn = info.storageKey == LLMModelInfo.custom("").storageKey ? nil : verifiedOn
        if info.pricing == nil {
            priceSource = nil
        } else {
            switch catalogKey {
            case "glm.china", "glm.international", "kimi.china", "kimi.international": priceSource = "International"
            case "qwen.china", "qwen.international": priceSource = "International base tier"
            case "deepSeek": priceSource = "Peak hours"
            case "openAI": priceSource = "Short prompts"
            case "anthropic" where info.modelID == "claude-haiku-5-5": priceSource = "Up to 100K input tokens"
            default: priceSource = nil
            }
        }
    }

    /// Only like-for-like list rates can have a numeric difference.
    func savingsPerMillion(comparedTo other: Self, rate key: KeyPath<LLMModelPricing, Double>) -> Double? {
        guard let rate = info.pricing, let otherRate = other.info.pricing,
              rate.currency == otherRate.currency else { return nil }
        let difference = otherRate[keyPath: key] - rate[keyPath: key]
        return difference > 0 ? difference : nil
    }

    /// Both regions use the same preset metadata. Include additions exclusive to
    /// either region and keep separate providers' offerings of the same model.
    @MainActor
    static func catalog(from snapshot: LLMModelFeed.Snapshot? = nil) -> [Self] {
        let models = ExampleProviders.all.flatMap { $0.comparisonModels(snapshot) }
        var rows: [Self] = []
        var indices: [Identity: Int] = [:]
        for model in models {
            if let index = indices[model.id] {
                // Only one region may have supplied a display name for an addition.
                if model.isAddition, rows[index].info.displayName == model.info.modelID { rows[index] = model }
            } else {
                indices[model.id] = rows.count
                rows.append(model)
            }
        }
        return rows
    }
}

struct ComparisonQuery {
    enum Metric: String, CaseIterable {
        case input = "Input"
        case output = "Output"
        case context = "Context"

        func value(for info: LLMModelInfo) -> Double? {
            switch self {
            case .input: info.pricing?.inputPerMillion
            case .output: info.pricing?.outputPerMillion
            case .context: info.contextWindow.map(Double.init)
            }
        }
    }

    struct Section {
        let currency: LLMCurrency?
        let models: [ComparisonModel]
    }

    var search = ""
    var provider: String?
    var freeOnly = false
    var imagesOnly = false
    var metric = Metric.context
    var ascending = false

    var isFiltered: Bool { provider != nil || freeOnly || imagesOnly }

    mutating func sort(by metric: Metric) {
        ascending = self.metric == metric ? !ascending : metric != .context
        self.metric = metric
    }

    func sections(in models: [ComparisonModel]) -> [Section] {
        let terms = search.split(whereSeparator: \.isWhitespace)
        let matches = models.filter { model in
            guard provider == nil || provider == model.provider,
                  !freeOnly || model.hasFreeTier, !imagesOnly || model.acceptsImages else { return false }
            let text = "\(model.provider) \(model.info.displayName) \(model.info.modelID)"
            return terms.allSatisfy { text.localizedStandardContains(String($0)) }
        }
        guard !matches.isEmpty else { return [] }
        if metric == .context {
            return [Section(currency: nil, models: matches.sorted(by: precedes))]
        }

        // A low numeric value in another currency doesn't mean a lower price.
        let groups = Dictionary(grouping: matches) { $0.info.pricing?.currency }
        let currencies = groups.keys.compactMap(\.self).sorted { $0.rawValue < $1.rawValue }
        return (currencies.map(Optional.some) + [nil]).compactMap { currency in
            guard let group = groups[currency] else { return nil }
            return Section(currency: currency, models: group.sorted(by: precedes))
        }
    }

    private func precedes(_ lhs: ComparisonModel, _ rhs: ComparisonModel) -> Bool {
        switch (metric.value(for: lhs.info), metric.value(for: rhs.info)) {
        case let (left?, right?) where left != right: return ascending ? left < right : left > right
        case (_?, nil): return true
        case (nil, _?): return false
        default:
            let order = lhs.info.displayName.localizedStandardCompare(rhs.info.displayName)
            if order != .orderedSame { return order == .orderedAscending }
            if lhs.provider != rhs.provider { return lhs.provider < rhs.provider }
            return lhs.info.modelID < rhs.info.modelID
        }
    }
}
