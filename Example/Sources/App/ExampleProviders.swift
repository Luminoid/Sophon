//
//  ExampleProviders.swift
//  SophonExample
//
//  The providers the example offers, the OpenAI-compatible clients behind
//  them, which one the demo pages use (persisted across launches), the cached
//  Keychain answer per provider, and the notification every screen refreshes on.
//

import Foundation
import SophonAnthropic
import SophonCore
import SophonGemini
import SophonOpenAI

@MainActor
enum ExampleProviders {
    // MARK: - Constants

    private static let selectionKey = "example.selectedProvider"

    /// Posted on the main actor after the selection, a key, a toggle, or a
    /// model changed, in this window or another one, and when the app comes
    /// back to the foreground. Screens that show provider state refresh on it.
    static let didChangeNotification = Notification.Name("ExampleProvidersDidChange")

    /// A successful key change invalidates requests and results across windows.
    /// Only the provider title (including region) travels with this notification.
    static let keyDidChangeNotification = Notification.Name("ExampleProviderKeyDidChange")

    // MARK: - Manual catalog updates

    static let feed = URL(string: "https://raw.githubusercontent.com/Luminoid/Sophon/main/Catalog/models.json").map {
        LLMModelFeed(url: $0, cacheFile: URL.cachesDirectory.appending(path: "sophon-models.json"))
    }

    private(set) static var catalog: LLMModelFeed.Snapshot?

    static func apply(_ snapshot: LLMModelFeed.Snapshot) {
        guard snapshot.revision > (catalog?.revision ?? 0) else { return }
        catalog = snapshot
        NotificationCenter.default.post(name: didChangeNotification, object: nil)
    }

    // MARK: - Registry

    /// Held separately so its descriptor can route the listing through
    /// `listFreeModels()`: the `:free` roster rotates monthly, so the catalog
    /// presets are a dated snapshot and the listing endpoint is the durable path.
    private static let openRouter = OpenRouterAPIClient(
        configuration: OpenRouterClientConfiguration(
            keychainAccount: account("openRouter"),
            appName: "Sophon Example",
            appURL: URL(string: "https://github.com/Luminoid/Sophon")
        ),
        session: ExampleSession.shared
    )

    /// A row is titled by its client's `providerDisplayName`; the regions of
    /// one provider share that name, so their rows add the region.
    static let all: [ExampleProviderDescriptor] = [
        [
            ExampleProviderDescriptor(catalogKey: "gemini", client: GeminiAPIClient.shared),
            ExampleProviderDescriptor(catalogKey: "openAI", client: client(OpenAIModel.self, account: "openAI")),
            ExampleProviderDescriptor(catalogKey: "groq", client: client(GroqModel.self, account: "groq")),
            ExampleProviderDescriptor(catalogKey: "mistral", client: client(MistralModel.self, account: "mistral")),
            ExampleProviderDescriptor(
                catalogKey: "openRouter",
                client: openRouter,
                listModels: { try await openRouter.listFreeModels() },
                listModelsNote: "Only the models OpenRouter serves free right now (IDs ending in :free). "
                    + "The free roster rotates monthly, so this listing, not the catalog presets, is the durable way to see what is free today."
            ),
            ExampleProviderDescriptor(catalogKey: "deepSeek", client: client(DeepSeekModel.self, account: "deepSeek")),
        ],
        regionalProviders(QwenModel.self, account: "qwen"),
        regionalProviders(GLMModel.self, account: "glm"),
        regionalProviders(KimiModel.self, account: "kimi"),
        [
            ExampleProviderDescriptor(catalogKey: "doubao", client: client(DoubaoModel.self, account: "doubao")),
            ExampleProviderDescriptor(catalogKey: "anthropic", client: AnthropicAPIClient.shared),
        ],
    ].flatMap(\.self)

    // MARK: - Selection

    /// The provider the demo pages talk to, persisted across launches by title
    /// (titles are stable; positions in `all` are not). Anything but a string
    /// under the key (an older build stored an array index) is ignored, so the
    /// first descriptor wins.
    static var selected: ExampleProviderDescriptor {
        get {
            guard let title = UserDefaults.standard.object(forKey: selectionKey) as? String else { return all[0] }
            return all.first { $0.title == title } ?? all[0]
        }
        set {
            UserDefaults.standard.set(newValue.title, forKey: selectionKey)
            ExampleLog.info("Demos: using \(newValue.title) (\(newValue.logModelID))")
            NotificationCenter.default.post(name: didChangeNotification, object: nil)
        }
    }

    // MARK: - State

    /// The Keychain's answer per provider title. The menus and the provider
    /// list render all fourteen providers, and every key accessor reads the
    /// Keychain again, so the answer is read once and kept until a key is
    /// saved or removed, or the app comes back to the foreground (an answer
    /// refused while the device was locked must be asked again). It holds the
    /// masked form, never the key.
    private static var cachedKeys: [String: ExampleProviderState.Key] = [:]

    /// `provider`'s key, toggle, and model. The key comes from the cache,
    /// filled on first use; the toggle and the model are defaults reads, taken
    /// fresh, so a model the client fell back to mid-request shows at once.
    static func state(of provider: ExampleProviderDescriptor) -> ExampleProviderState {
        let key: ExampleProviderState.Key
        if let cached = cachedKeys[provider.title] {
            key = cached
        } else {
            key = provider.readKey()
            cachedKeys[provider.title] = key
        }
        return ExampleProviderState(key: key, isEnabled: provider.configuration.isEnabled, modelName: provider.currentModelName())
    }

    /// Tells every screen that `provider`'s toggle or model changed, or, with
    /// `keyChanged`, its key (the cached answer is dropped first).
    static func providerDidChange(_ provider: ExampleProviderDescriptor, keyChanged: Bool = false) {
        if keyChanged {
            cachedKeys[provider.title] = nil
            NotificationCenter.default.post(name: keyDidChangeNotification, object: provider.title)
        }
        NotificationCenter.default.post(name: didChangeNotification, object: nil)
    }

    /// Drops every cached answer and tells the screens to read again. The
    /// scene delegate calls it when a window becomes active.
    static func keychainMayHaveChanged() {
        cachedKeys.removeAll()
        NotificationCenter.default.post(name: didChangeNotification, object: nil)
    }

    // MARK: - OpenAI-compatible clients

    /// Keychain accounts are per provider and region: each is a separate key.
    private static func account(_ name: String) -> String {
        "dev.luminoid.sophon.example.\(name)APIKey"
    }

    /// A client on the catalog's default endpoint, with the defaults keys that endpoint derives.
    private static func client<Model: OpenAICompatibleModel>(_: Model.Type, account name: String) -> OpenAICompatibleClient<Model> {
        OpenAICompatibleClient(
            configuration: OpenAICompatibleConfiguration(keychainAccount: account(name)),
            session: ExampleSession.shared
        )
    }

    /// One row per region of a provider that runs two sites. The regions
    /// share an endpoint key prefix, so configurations left on the derived
    /// defaults keys would share one toggle and one model selection, and
    /// switching a row off would switch its sibling off too. The
    /// international row keeps the derived keys, which is where an install
    /// from before the rows were told apart has its state; every other
    /// region gets keys of its own.
    private static func regionalProviders<Model: OpenAIRegionalModel>(_: Model.Type, account name: String) -> [ExampleProviderDescriptor] {
        OpenAIEndpointRegion.allCases.map { region in
            let ownKeys: String? = region == .international ? nil : "example.\(name).\(region.rawValue)"
            let configuration = OpenAICompatibleConfiguration<Model>(
                keychainAccount: account("\(name).\(region.rawValue)"),
                endpoint: Model.endpoint(region: region),
                enabledDefaultsKey: ownKeys.map { "\($0).enabled" },
                modelDefaultsKey: ownKeys.map { "\($0).model" },
                customModelDefaultsKey: ownKeys.map { "\($0).customModel" }
            )
            let client = OpenAICompatibleClient(configuration: configuration, session: ExampleSession.shared)
            let keyRequirement: String?
            if Model.self == QwenModel.self {
                let location = region == .china ? "Beijing" : "Singapore"
                keyRequirement = "Use a standard Model Studio API key from \(location). Coding Plan and Token Plan keys require their own endpoints."
            } else {
                keyRequirement = nil
            }
            return ExampleProviderDescriptor(
                catalogKey: "\(name).\(region.rawValue)", title: "\(client.providerDisplayName) (\(regionName(region)))",
                client: client, keyRequirement: keyRequirement
            )
        }
    }

    private static func regionName(_ region: OpenAIEndpointRegion) -> String {
        switch region {
        case .international: "international"
        case .china: "China"
        }
    }
}
