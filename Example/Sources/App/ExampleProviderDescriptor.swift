//
//  ExampleProviderDescriptor.swift
//  SophonExample
//
//  A provider as the demo pages see it: the cross-provider client plus the few
//  typed operations the settings page needs, captured as closures so the pages
//  never depend on a catalog type. ExampleProviderState is the snapshot the
//  screens render from; its Keychain part is cached in ExampleProviders.
//

import Foundation
import SophonAnthropic
import SophonCore
import SophonGemini
import SophonOpenAI
import UIKit

// MARK: - Model Option

/// One row of a provider's model picker.
struct ExampleModelOption {
    /// Catalog dates are midnight UTC; format in UTC so western time zones do not show the day before.
    private static let dayStyle = Date.FormatStyle(date: .abbreviated, time: .omitted, timeZone: .gmt)

    let title: String
    /// Catalog facts worth a glance before picking: context window, list
    /// price, release date, and the tier and lifecycle markers.
    let subtitle: String?
    let isSelected: Bool
    let select: @MainActor () -> Void

    /// Display names carry no tier or lifecycle suffix, so both markers come
    /// from the catalog's metadata.
    static func subtitle(for info: LLMModelInfo) -> String? {
        var parts: [String] = []
        if let contextWindow = info.contextWindow {
            parts.append("\(compactTokenCount(contextWindow)) context")
        }
        if let pricing = info.pricing {
            let input = price(pricing.inputPerMillion, in: pricing.currency)
            let output = price(pricing.outputPerMillion, in: pricing.currency)
            // An introductory rate names its last day.
            let validity = pricing.validThrough.map { " until \(day($0))" } ?? ""
            parts.append("\(input) / \(output) per 1M tokens\(validity)")
        }
        if let releaseDate = info.releaseDate {
            parts.append("released \(day(releaseDate))")
        }
        if info.tier == .free {
            parts.append("free tier")
        }
        switch info.lifecycle {
        case .current:
            break
        case .deprecated:
            parts.append(info.lifecycle.shutdownDate.map { "deprecated, served until \(day($0))" } ?? "deprecated")
        case .retired:
            parts.append("retired")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func day(_ date: Date) -> String {
        date.formatted(dayStyle)
    }

    /// 1_047_576 reads as "1M", 262_144 as "262K".
    private static func compactTokenCount(_ count: Int) -> String {
        if count >= 1_000_000 {
            return "\(Int((Double(count) / 1_000_000).rounded()))M"
        }
        if count >= 1000 {
            return "\(Int((Double(count) / 1000).rounded()))K"
        }
        return String(count)
    }

    /// Currencies are an open set: the two the catalogs quote get their
    /// symbol, any other its ISO 4217 code.
    static func price(_ perMillion: Double, in currency: LLMCurrency) -> String {
        switch currency {
        case .usd: "$" + perMillion.formatted(.number.precision(.fractionLength(2 ... 3)))
        case .cny: "¥" + perMillion.formatted(.number.precision(.fractionLength(0 ... 3)))
        default: "\(currency.rawValue) " + perMillion.formatted(.number.precision(.fractionLength(0 ... 3)))
        }
    }
}

// MARK: - Access Group

/// How a provider can be used without paying, for a provider list grouped by it.
enum ExampleAccessGroup: CaseIterable {
    case freeTier
    case newUserQuota
    case trialCredit
    case paid

    init(_ access: LLMProviderFreeAccess) {
        switch access {
        case .permanentTier: self = .freeTier
        case .newUserQuota: self = .newUserQuota
        case .trialCredit: self = .trialCredit
        case .none: self = .paid
        }
    }

    var title: String {
        switch self {
        case .freeTier: "Free tier"
        case .newUserQuota: "Free quota for new accounts"
        case .trialCredit: "Trial credit"
        case .paid: "Paid"
        }
    }

    var footer: String {
        switch self {
        case .freeTier: "Some models stay callable without billing. Each row's page says which."
        case .newUserQuota: "A one-time token allowance per model for new accounts."
        case .trialCredit: "A one-time signup credit, spent at list price."
        case .paid: "Paid from the first token."
        }
    }
}

// MARK: - Provider State

/// What a screen shows about a provider at one moment. Every key accessor on
/// a configuration reads the Keychain again, so a row or a menu item that
/// asked for each fact on its own would read it several times over. A screen
/// takes one snapshot per provider per refresh (`ExampleProviders.state(of:)`,
/// whose Keychain answer is cached) and renders from it.
struct ExampleProviderState {
    /// The Keychain's answer with the key left out: a snapshot outlives the
    /// refresh that built it, and only the masked form is ever drawn from it.
    enum Key: Equatable {
        /// A key is stored; the value is its masked form ("••••cD3f").
        case stored(masked: String)
        /// Nothing is stored.
        case missing
        /// The Keychain refused the read, typically while the device is
        /// locked; a key may well be stored.
        case unreadable(OSStatus)

        /// The key itself is only passed through: the masked form is all that is kept.
        init(_ status: LLMAPIKeyStatus) {
            self = switch status {
            case let .stored(apiKey): .stored(masked: LLMAPIKeyStatus.maskedDisplay(of: apiKey))
            case .missing: .missing
            case let .inaccessible(status): .unreadable(status)
            }
        }

        var isStored: Bool {
            if case .stored = self { return true }
            return false
        }
    }

    let key: Key
    let isEnabled: Bool
    let modelName: String

    /// Toggle on and a key stored: the demo pages can call the provider.
    var isAvailable: Bool { isEnabled && key.isStored }

    /// One line for a provider row: key state, the toggle when it is off, and the model in use.
    var summary: String {
        let key = switch key {
        case .stored: "Key stored"
        case .missing: "No key"
        case .unreadable: "Key unreadable"
        }
        let toggle = isEnabled ? "" : " · switched off"
        return "\(key)\(toggle) · \(modelName)"
    }

    /// What keeps the demo pages from calling the provider; nil when nothing does.
    var setupNeed: String? {
        switch key {
        case .missing: "No key yet"
        case .unreadable: "Key unreadable"
        case .stored: isEnabled ? nil : "Switched off in Settings"
        }
    }

    /// The key for a status readout, with the Keychain's status code when the read was refused.
    var keyDescription: String {
        switch key {
        case let .stored(masked): masked
        case .missing: "none"
        case let .unreadable(status): "unreadable (Keychain status \(status))"
        }
    }
}

// MARK: - Provider Client

/// What the descriptor reads off a concrete client. `LLMClient` is the
/// cross-provider surface and carries neither the configuration nor the model
/// store; the three client types carry both, under the same names.
@MainActor
protocol ExampleProviderClient: LLMClient {
    associatedtype Model: LLMModelPreset
    associatedtype Configuration: LLMProviderConfiguration

    var configuration: Configuration { get }
    var modelStore: LLMModelStore<Model> { get }
    /// How the provider can be used without paying.
    var freeAccess: LLMProviderFreeAccess { get }
    /// Where the user gets an API key.
    var keyHintURL: URL? { get }
    /// Resizes and JPEG-encodes images into inline parts. It lives on the
    /// concrete clients because the image cap comes from their configuration.
    func encodeImages(_ images: [UIImage], maxDimension: CGFloat, quality: CGFloat) async throws -> [LLMPart]
}

extension ExampleProviderClient {
    var freeAccess: LLMProviderFreeAccess { Model.freeAccess }
    var keyHintURL: URL? { Model.keyHintURL }
}

extension GeminiAPIClient: ExampleProviderClient {}

extension AnthropicAPIClient: ExampleProviderClient {}

/// An endpoint states its own terms and key console, because the regions of
/// one provider differ in both.
extension OpenAICompatibleClient: ExampleProviderClient {
    var freeAccess: LLMProviderFreeAccess { configuration.endpoint.freeAccess }
    var keyHintURL: URL? { configuration.endpoint.keyHintURL }
}

// MARK: - Provider Descriptor

@MainActor
struct ExampleProviderDescriptor {
    static let defaultListModelsNote = "The models listed depend on the provider and your account."

    /// Stable selection key, including the region when applicable.
    let title: String
    let isSupported: Bool
    let client: any LLMClient
    let configuration: any LLMProviderConfiguration
    let freeAccess: LLMProviderFreeAccess
    /// Where the user gets an API key; nil when the provider publishes no page for it.
    let keyHintURL: URL?
    /// Requirements specific to the selected endpoint, shown before saving a key and on rejection.
    let keyRequirement: String?
    /// The day the catalog's presets were last checked against the provider's pages.
    let catalogVerifiedOn: Date
    /// Current catalog data, independent of credentials, the picker and its saved selection.
    let comparisonModels: (LLMModelFeed.Snapshot?) -> [ComparisonModel]
    /// What `listModels` returns, for the Settings footnote.
    let listModelsNote: String
    let listModels: @MainActor () async throws -> [LLMRemoteModel]
    /// The client's `encodeImages` at its default size and quality.
    let encodeImages: @MainActor ([UIImage]) async throws -> [LLMPart]
    let modelOptions: () -> [ExampleModelOption]
    let canSelectCustomModel: (String) -> Bool
    let selectCustomModel: (String) -> Bool
    let currentModelName: () -> String
    private let readLogModelID: () -> String
    /// Whether the model in use takes images, as far as the catalog knows; a custom ID counts as able.
    let currentModelAcceptsImages: () -> Bool

    var accessGroup: ExampleAccessGroup { ExampleAccessGroup(freeAccess) }

    /// Only compiled preset IDs are safe for public logs. An arbitrary ID can
    /// include personal information or a credential pasted into the wrong field.
    var logModelID: String { readLogModelID() }

    /// Display only. A change in support must leave saved selections intact.
    var taggedTitle: String { isSupported ? "\(title) · Supported" : title }

    /// The provider's free-access terms, for the top of its settings page.
    var accessDescription: String { freeAccess.note ?? ExampleAccessGroup.paid.footer }

    /// What a generation page says when the provider in use is not ready.
    var setupHint: String { "Set up \(title) in Settings (API key and toggle), or pick another provider above." }

    /// Whether the user has ever moved the feature toggle. Until then the
    /// first saved key switches it on.
    var hasStoredToggle: Bool {
        configuration.defaults.object(forKey: configuration.enabledDefaultsKey) != nil
    }

    /// - Parameters:
    ///   - catalogKey: A fixed feed key for this provider and region.
    ///   - title: Defaults to the client's `providerDisplayName`; a region row names its region.
    ///   - listModels: Overrides the client's `listModels()`; OpenRouter lists only its free roster.
    init<Client: ExampleProviderClient>(
        catalogKey: String,
        title: String? = nil,
        client: Client,
        keyRequirement: String? = nil,
        listModels: (@MainActor () async throws -> [LLMRemoteModel])? = nil,
        listModelsNote: String = Self.defaultListModelsNote
    ) {
        let store = client.modelStore
        self.title = title ?? client.providerDisplayName
        let provider = LLMSupportedProvider(rawValue: catalogKey)
        isSupported = provider?.supports(Client.Model.self) == true
        self.client = client
        configuration = client.configuration
        freeAccess = client.freeAccess
        keyHintURL = client.keyHintURL
        self.keyRequirement = keyRequirement
        catalogVerifiedOn = Client.Model.verifiedOn
        let name = client.providerDisplayName
        comparisonModels = { snapshot in
            let models: [LLMModelInfo] = if let provider, provider.supports(Client.Model.self) {
                provider.models(from: snapshot)
            } else {
                Client.Model.current.map(\.info)
            }
            return models.map { ComparisonModel(provider: name, catalogKey: catalogKey, info: $0, verifiedOn: Client.Model.verifiedOn) }
        }
        self.listModelsNote = listModelsNote
        self.listModels = listModels ?? { try await client.listModels() }
        encodeImages = { try await client.encodeImages($0, maxDimension: LLMImageEncoder.maxImageDimension, quality: LLMImageEncoder.imageCompressionQuality) }
        // Validate both spellings when the provider normalizes an ID (for
        // example, Gemini strips a leading "models/" before sending it).
        let isSafe: (String) -> Bool = { id in
            guard LLMModelID.isSafeForSelection(id) else { return false }
            let requestID = Client.Model.custom(id).modelID
            return requestID == id || LLMModelID.isSafeForSelection(requestID)
        }
        canSelectCustomModel = isSafe
        func catalogNames() -> [String: String] {
            guard let provider, provider.supports(Client.Model.self), let snapshot = ExampleProviders.catalog else { return [:] }
            return Dictionary(uniqueKeysWithValues: provider.models(from: snapshot).map { ($0.modelID, $0.displayName) })
        }
        modelOptions = {
            let current = store.current
            let additions = ExampleProviders.catalog?.additions(for: Client.Model.self, provider: catalogKey) ?? []
            let names = additions.isEmpty ? [:] : catalogNames()
            return (store.availableModels + additions.filter { isSafe($0.modelID) }).map { model in
                let subtitle = model.isCustom ? "From GitHub · Check pricing and capabilities before use" : ExampleModelOption.subtitle(for: model.info)
                return ExampleModelOption(title: names[model.modelID] ?? model.displayName, subtitle: subtitle, isSelected: model == current) {
                    store.select(model)
                }
            }
        }
        selectCustomModel = { id in
            guard isSafe(id) else { return false }
            store.select(Client.Model.custom(id))
            return true
        }
        currentModelName = {
            let current = store.current
            return current.isCustom ? catalogNames()[current.modelID] ?? current.displayName : current.displayName
        }
        readLogModelID = {
            let model = store.current
            return model.isCustom ? "custom" : model.modelID
        }
        currentModelAcceptsImages = { store.current.info.supportsImageInput }
    }

    /// Asks the Keychain, every call. Screens go through
    /// `ExampleProviders.state(of:)`, which keeps the answer until something changes it.
    func readKey() -> ExampleProviderState.Key {
        ExampleProviderState.Key(configuration.apiKeyStatus())
    }

    /// One line of a fetched-model listing: the ID, the display name when it
    /// differs, and the token limits the listing states.
    nonisolated static func listingLine(for model: LLMRemoteModel) -> String {
        var line = model.id
        if let name = model.displayName, name != model.id { line += "  (\(name))" }
        switch (model.inputTokenLimit, model.outputTokenLimit) {
        case let (input?, output?): line += "  \(input) in / \(output) out"
        case let (input?, nil): line += "  \(input) in"
        case let (nil, output?): line += "  \(output) out"
        case (nil, nil): break
        }
        return line
    }
}
