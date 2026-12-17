//
//  ExampleGenerationPageViewController.swift
//  SophonExample
//
//  Base class for the pages that call a provider: the shared provider-and-model
//  picker, kept current through ExampleProviders.didChangeNotification (Settings
//  and other windows change the selection too), the check that the provider in
//  use is set up, and the wording of a failed request.
//

import SophonCore
import UIKit

// Subclassed by the generation pages (SwiftFormat's per-file preferFinalClasses can't see them).
// swiftformat:disable:next preferFinalClasses
class ExampleGenerationPageViewController: ExamplePageViewController {
    // MARK: - Properties

    private lazy var modelPicker = ExampleModelPicker(owner: self)

    /// The provider and model the page last showed. A change is heard more
    /// than once (the picker's own action, the notification, the next
    /// appearance), and most notifications change neither (a key saved, a
    /// toggle), so `providerDidChange` runs only when this differs.
    private var shownChoice: String?

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        // A selector-based observer unregisters itself when the page goes away.
        NotificationCenter.default.addObserver(self, selector: #selector(providersDidChange), name: ExampleProviders.didChangeNotification, object: nil)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // Settings can change the selection while this page is off screen.
        refreshChoice()
    }

    // MARK: - Setup

    /// The picker under its header; every generation page opens with it.
    func addModelPickerSection() {
        addSectionHeader("Provider and Model")
        stackView.addArrangedSubview(modelPicker.button)
    }

    // MARK: - Actions

    /// The provider in use when the page can call it; otherwise nil, after
    /// `showSetupHint` has said what is missing.
    func readyProvider() -> ExampleProviderDescriptor? {
        let provider = ExampleProviders.selected
        guard ExampleProviders.state(of: provider).isAvailable else {
            showSetupHint(provider.setupHint)
            return nil
        }
        return provider
    }

    // MARK: - UI Updates

    /// Called after the provider or the model in use changed: through the
    /// picker, in Settings, or in another window. Not called for the model a
    /// request fell back to (`reloadModelPicker`).
    func providerDidChange() {}

    /// Where the page says that the provider in use is not set up: the result view, unless a page overrides it.
    func showSetupHint(_ hint: String) {
        showResult(hint)
    }

    /// A request can change the model (a retired one falls back to the
    /// configured fallback), so pages call this when a reply or an error lands.
    /// The fallback is the client's doing, not a switch, so it is recorded
    /// without `providerDidChange`.
    func reloadModelPicker() {
        modelPicker.reload()
        shownChoice = Self.currentChoice()
    }

    @objc private func providersDidChange() {
        refreshChoice()
    }

    /// Reloads the picker, and tells the page when the provider or model
    /// differs from what it last showed (never on the first look).
    private func refreshChoice() {
        modelPicker.reload()
        let choice = Self.currentChoice()
        guard choice != shownChoice else { return }
        let isFirstLook = shownChoice == nil
        shownChoice = choice
        if !isFirstLook {
            providerDidChange()
        }
    }

    // MARK: - Helpers

    private static func currentChoice() -> String {
        let provider = ExampleProviders.selected
        return "\(provider.title)\n\(provider.client.currentModelID)"
    }

    /// The error's own message, plus where to go when the key is what failed.
    /// `kind` is the same on every provider's error type, so one switch
    /// covers all of them.
    func describe(_ error: any Error, from provider: ExampleProviderDescriptor) -> String {
        let message = error.localizedDescription
        switch (error as? any LLMClientError)?.kind {
        case .apiKeyMissing, .invalidAPIKey:
            let guidance = provider.keyRequirement ?? "The picker above leads to the settings of \(provider.title), where the key is stored."
            return "\(message) \(guidance)"
        default:
            return message
        }
    }
}
