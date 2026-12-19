//
//  LLMModelInfo.swift
//  SophonCore
//
//  Catalog metadata every model preset carries: identity, lifecycle, free-tier
//  membership, pricing, and the capability flags the clients consult when
//  building requests. The facts that used to live in doc comments, now
//  machine-checkable.
//

import Foundation

/// Where a model stands in its provider's lifecycle.
public enum LLMModelLifecycle: Sendable, Hashable {
    /// Served, no shutdown announced.
    case current
    /// Shutdown announced (date when the provider published one). Still served
    /// until then; excluded from `current`.
    case deprecated(shutdown: Date?)
    /// No longer served; kept only so stored selections resolve via `successor`.
    case retired(Date?)

    public var isCurrent: Bool {
        if case .current = self { return true }
        return false
    }

    /// The day the provider stops (or stopped) serving the model, when it
    /// published one; nil for a current model and for an undated shutdown.
    public var shutdownDate: Date? {
        switch self {
        case .current: nil
        case let .deprecated(shutdown): shutdown
        case let .retired(date): date
        }
    }

    /// Whether the provider still answers requests for the model on `date`.
    /// A deprecated model counts as served through the end of its shutdown
    /// day (catalog days are midnight UTC, and providers rarely cut off at
    /// midnight); a retired one never does.
    public func isServed(asOf date: Date) -> Bool {
        switch self {
        case .current: true
        case let .deprecated(shutdown): shutdown.map { date < $0.addingTimeInterval(LLMModelInfo.secondsPerDay) } ?? true
        case .retired: false
        }
    }
}

/// Whether a model is part of the provider's permanent free tier.
public enum LLMModelTier: Sendable, Hashable {
    /// Callable on a key with no billing enabled, indefinitely (rate-limited).
    case free
    /// Billed per token; a new-user quota or trial credit may still cover it.
    case paid
}

/// The currency a list price is quoted in, as its ISO 4217 code. A struct
/// with named values, not an enum: currencies are an open set, and a catalog
/// for another provider can name its own without a Sophon release.
public struct LLMCurrency: RawRepresentable, Sendable, Hashable {
    /// The ISO 4217 code, for example "USD".
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let usd = Self(rawValue: "USD")
    public static let cny = Self(rawValue: "CNY")
}

/// List price per 1M tokens, in the currency and from the price list the
/// catalog's file header names. A provider with regional endpoints may bill
/// another region in another currency; the catalog records one list.
public struct LLMModelPricing: Sendable, Hashable {
    /// Price of 1M input tokens.
    public let inputPerMillion: Double
    /// Price of 1M output tokens.
    public let outputPerMillion: Double
    /// The currency both prices are quoted in.
    public let currency: LLMCurrency
    /// The last day the price holds, for an introductory or promotional
    /// rate; nil for a standing list price.
    public let validThrough: Date?

    public init(input: Double, output: Double, currency: LLMCurrency = .usd, validThrough: Date? = nil) {
        inputPerMillion = input
        outputPerMillion = output
        self.currency = currency
        self.validThrough = validThrough
    }
}

/// What a catalog knows about one model. Identity and lifecycle are always
/// present; generation, release date, pricing, and context window are there
/// where the provider publishes them.
public struct LLMModelInfo: Sendable, Hashable {
    /// The identifier the API expects in requests.
    public let modelID: String
    /// The name a picker shows.
    public let displayName: String
    /// Stable persistence key; never changes once a consumer app has shipped it.
    public let storageKey: String
    /// Where the model stands in its provider's lifecycle.
    public let lifecycle: LLMModelLifecycle
    /// Whether the model is on the provider's permanent free tier.
    public let tier: LLMModelTier
    /// Model generation as the provider numbers it (Gemini 3.8, GPT 5.6,
    /// Claude 4.6), for "everything from generation N on" filters. Comparable
    /// within one model family only: a catalog that spans families numbers
    /// each on its own scale.
    public let generation: Double?
    /// The day the provider released the model, when it published one.
    public let releaseDate: Date?
    /// List price, when the provider publishes one; nil for a free or routed model.
    public let pricing: LLMModelPricing?
    /// Whether the model accepts images in a request.
    public let supportsImageInput: Bool
    /// Whether the API accepts a `temperature` for this model; several
    /// reasoning models reject sampling parameters outright.
    public let supportsTemperature: Bool
    /// Context window in tokens, when the provider publishes one.
    public let contextWindow: Int?

    public init(
        modelID: String,
        displayName: String,
        storageKey: String,
        lifecycle: LLMModelLifecycle = .current,
        tier: LLMModelTier = .paid,
        generation: Double? = nil,
        releaseDate: Date? = nil,
        pricing: LLMModelPricing? = nil,
        supportsImageInput: Bool = true,
        supportsTemperature: Bool = true,
        contextWindow: Int? = nil
    ) {
        self.modelID = modelID
        self.displayName = displayName
        self.storageKey = storageKey
        self.lifecycle = lifecycle
        self.tier = tier
        self.generation = generation
        self.releaseDate = releaseDate
        self.pricing = pricing
        self.supportsImageInput = supportsImageInput
        self.supportsTemperature = supportsTemperature
        self.contextWindow = contextWindow
    }

    /// Metadata for a caller-supplied model ID: nothing is known beyond the ID,
    /// so clients treat it as current, paid, image-capable, and skip sampling
    /// parameters the model might reject.
    public static func custom(_ modelID: String) -> Self {
        custom(modelID, displayName: modelID)
    }

    /// A feed supplies only a title. Keep the same defaults as a pasted ID.
    package static func custom(_ modelID: String, displayName: String) -> Self {
        Self(
            modelID: modelID,
            displayName: displayName,
            storageKey: "custom",
            lifecycle: .current,
            tier: .paid,
            supportsImageInput: true,
            supportsTemperature: false
        )
    }

    /// A calendar day at midnight UTC, for catalog release and shutdown dates.
    /// Traps on an impossible date: catalog literals are developer data, and
    /// every catalog is read in tests, so a typo fails there rather than
    /// silently becoming a date in the distant past.
    public static func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        let components = DateComponents(year: year, month: month, day: day)
        guard components.isValidDate(in: utcCalendar), let date = utcCalendar.date(from: components) else {
            preconditionFailure("Impossible catalog date \(year)-\(month)-\(day)")
        }
        return date
    }

    static let secondsPerDay: TimeInterval = 86400

    /// Midnight UTC of the day `date` falls on: catalog dates are UTC days.
    static func startOfUTCDay(_ date: Date) -> Date {
        utcCalendar.startOfDay(for: date)
    }

    /// Catalogs rebuild `info` on every property access, so the calendar is built once.
    private static let utcCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()
}
