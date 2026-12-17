//
//  ProviderSettingsViewController.swift
//  SophonExample
//
//  One provider's settings: API key storage (SophonKeychain via the
//  configuration, with the section itself in ExampleAPIKeySectionView),
//  feature toggle, model selection through the provider's model store, a live
//  model listing, and the button that points the demo pages at this provider.
//

import SophonCore
import UIKit
import UniformTypeIdentifiers

final class ProviderSettingsViewController: ExamplePageViewController {
    // MARK: - Constants

    /// How long a copied key stays on the clipboard.
    private static let clipboardLifetime: TimeInterval = 60
    /// The most fetched models the menu offers. A gateway lists hundreds, and
    /// a menu that long is no way to pick one; the listing shows them all.
    private static let maxFetchedModelMenuItems = 50

    // MARK: - Properties

    private let provider: ExampleProviderDescriptor
    private var listTask: Task<Void, Never>?
    private var listingID = UUID()
    private var catalogTask: Task<Void, Never>?

    private lazy var keySection: ExampleAPIKeySectionView = {
        let section = ExampleAPIKeySectionView(providerTitle: provider.title)
        section.loadKey = { [weak self] in self?.provider.configuration.loadAPIKey() }
        section.onSave = { [weak self] key in self?.saveKey(key) }
        section.onDelete = { [weak self] in self?.confirmKeyDeletion() }
        section.onCopy = { [weak self] in self?.copyKey() }
        return section
    }()

    private lazy var enabledSwitch: UISwitch = {
        let toggle = UISwitch()
        toggle.accessibilityLabel = "\(provider.title) enabled"
        toggle.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            provider.configuration.setEnabled(enabledSwitch.isOn)
            ExampleLog.info("\(provider.title): feature toggle switched \(enabledSwitch.isOn ? "on" : "off")")
            ExampleProviders.providerDidChange(provider)
            keySection.showStatus(nil)
            refreshStatus()
        }, for: .valueChanged)
        return toggle
    }()

    /// The switch carries the same words as its accessibility label, so
    /// VoiceOver skips this one instead of reading them twice.
    private lazy var toggleLabel: UILabel = {
        let label = ExampleControls.makeBodyLabel("\(provider.title) enabled")
        label.isAccessibilityElement = false
        return label
    }()

    private lazy var modelButton = ExampleControls.makeMenuButton(accessibilityLabel: "Model", hint: "Opens a list of models.")
    private lazy var refreshButton = ExampleControls.makeSecondaryButton("Check GitHub for new models") { [weak self] in self?.refreshCatalog() }
    private lazy var catalogStatus = ExampleControls.makeBodyLabel()
    private lazy var fetchButton = ExampleControls.makeSecondaryButton("Fetch models from the API") { [weak self] in self?.fetchModels() }

    /// Picks one of the fetched IDs as a custom model; shown once a listing succeeds.
    private lazy var fetchedModelButton: UIButton = {
        let button = ExampleControls.makeMenuButton(accessibilityLabel: "Fetched model", hint: "Opens the models the API listed.")
        button.configuration?.title = "Use a fetched model"
        button.isHidden = true
        return button
    }()

    private lazy var useButton = ExampleControls.makeActionButton("Use in the demos") { [weak self] in self?.useInDemos() }
    private lazy var statusLabel = ExampleControls.makeBodyLabel()

    override var primaryActionTitle: String? { "Save" }
    override var resultAccessibilityLabel: String { "Model listing" }

    // MARK: - Init

    init(provider: ExampleProviderDescriptor) {
        self.provider = provider
        super.init(nibName: nil, bundle: nil)
        title = provider.taggedTitle
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    deinit {
        catalogTask?.cancel()
        listTask?.cancel()
    }

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()

        addFootnote(provider.accessDescription)
        if let url = provider.keyHintURL {
            stackView.addArrangedSubview(ExampleControls.makeLinkButton("Get a key at \(url.host() ?? url.absoluteString)", url: url))
        }

        addSectionHeader("API Key")
        if let requirement = provider.keyRequirement { addFootnote(requirement) }
        stackView.addArrangedSubview(keySection)
        addFootnote(
            "Stored in the Keychain under the account this app's configuration names, one per provider and region. "
                + "The stored key shows its last four characters; Show reveals all of it (and what you type) until you leave the page or the app, "
                + "and Copy puts it on this device's clipboard for a minute."
        )

        addSectionHeader("Feature Toggle")
        let toggleRow = UIStackView(arrangedSubviews: [toggleLabel, enabledSwitch])
        toggleRow.spacing = Self.itemSpacing
        toggleRow.alignment = .center
        stackView.addArrangedSubview(toggleRow)
        addFootnote("isAvailable is true only when the toggle is on AND a key is stored. The first key you save switches the toggle on; after that it stays where you put it.")

        addSectionHeader("Model")
        stackView.addArrangedSubview(modelButton)
        addFootnote(
            "Presets are the catalog's current models, last checked against the provider's pages on \(ExampleModelOption.day(provider.catalogVerifiedOn)); Sophon picks the default. "
                + "A stored model the app no longer offers resolves through the successor chain, then the fallback model."
        )
        if provider.isSupported {
            stackView.addArrangedSubview(refreshButton)
            addFootnote(
                "Checks Sophon’s public catalog for all providers marked Supported. GitHub receives no API key. "
                    + "New model IDs appear in the Model menu for their provider and region. Your selection stays the same."
            )
            catalogStatus.isHidden = true
            stackView.addArrangedSubview(catalogStatus)
        }
        stackView.addArrangedSubview(fetchButton)
        addFootnote("Uses your API key to ask \(provider.title) directly. \(provider.listModelsNote)")
        stackView.addArrangedSubview(fetchedModelButton)
        stackView.addArrangedSubview(resultTextView)

        addSectionHeader("Demos")
        stackView.addArrangedSubview(useButton)
        addFootnote("The Structured Output, Chat, and Image Input pages talk to the provider in use, which needs a key and its toggle on. Their picker switches provider and model as well.")

        addSectionHeader("Status")
        stackView.addArrangedSubview(statusLabel)

        // Another window can change this provider's key, toggle, or model, or the demo selection.
        // A selector-based observer unregisters itself when the page goes away.
        NotificationCenter.default.addObserver(self, selector: #selector(providersDidChange), name: ExampleProviders.didChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyDidChange), name: ExampleProviders.keyDidChangeNotification, object: nil)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // A second window may have changed the key, the model, or the demo
        // selection, and a status line from the last visit says nothing about now.
        keySection.hideKey()
        keySection.showStatus(nil)
        rebuildModelMenu()
        refreshStatus()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        keySection.hideKey()
    }

    // MARK: - Actions

    override func performPrimaryAction() {
        keySection.save()
    }

    /// Local to this device and gone after `clipboardLifetime`, so a pasted key
    /// does not linger in Universal Clipboard or the clipboard history.
    private func copyKey() {
        guard let key = provider.configuration.loadAPIKey() else {
            keySection.showStatus("The Keychain did not hand over the key.", isError: true)
            return
        }
        UIPasteboard.general.setItems(
            [[UTType.utf8PlainText.identifier: key]],
            options: [.localOnly: true, .expirationDate: Date(timeIntervalSinceNow: Self.clipboardLifetime)]
        )
        ExampleLog.info("\(provider.title): API key copied to the clipboard (this device only, cleared after \(Int(Self.clipboardLifetime)) seconds)")
        keySection.showStatus("Key copied. It stays on this device and leaves the clipboard after a minute.")
    }

    private func saveKey(_ key: String) {
        // Different keys can share the same masked suffix. Compare just for
        // this save so submitting the same key keeps the conversation.
        let keyChanged = provider.configuration.loadAPIKey() != key
        do {
            try provider.configuration.saveAPIKey(key)
        } catch {
            ExampleLog.error("\(provider.title): saving the API key failed", error: error)
            keySection.showStatus(error.localizedDescription, isError: true)
            return
        }
        ExampleLog.info("\(provider.title): API key saved")
        // A first key is a request to use the provider. Once the user has
        // moved the toggle either way, saving a key leaves it alone.
        var status = "Key saved."
        if !provider.hasStoredToggle {
            provider.configuration.setEnabled(true)
            ExampleLog.info("\(provider.title): feature toggle switched on with the first key")
            status = "Key saved, and \(provider.title) is switched on."
        }
        ExampleProviders.providerDidChange(provider, keyChanged: keyChanged)
        keySection.storedKeyDidChange()
        keySection.showStatus(status)
        refreshStatus()
    }

    private func confirmKeyDeletion() {
        let alert = UIAlertController(
            title: "Delete the \(provider.title) key?",
            message: "It is removed from the Keychain on this device. The provider's console still lists it.",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Delete", style: .destructive) { [weak self] _ in self?.deleteKey() })
        present(alert, animated: true)
    }

    private func deleteKey() {
        // False means the Keychain refused, and the key is still there.
        guard provider.configuration.deleteAPIKey() else {
            ExampleLog.error("\(provider.title): the Keychain refused to remove the API key")
            // Read again: the refusal says something about the item too (a locked device reads as unreadable).
            ExampleProviders.keychainMayHaveChanged()
            keySection.showStatus("The Keychain refused to remove the key. Unlock the device and try again.", isError: true)
            refreshStatus()
            return
        }
        ExampleLog.info("\(provider.title): API key removed")
        ExampleProviders.providerDidChange(provider, keyChanged: true)
        keySection.storedKeyDidChange()
        keySection.showStatus("Key removed.")
        refreshStatus()
    }

    private func refreshCatalog() {
        guard provider.isSupported, let feed = ExampleProviders.feed else { return }
        catalogTask?.cancel()
        setBusy(true, on: refreshButton)
        catalogStatus.isHidden = true
        catalogTask = Task { [weak self] in
            let message: String
            do {
                let snapshot = try await feed.refresh()
                guard !Task.isCancelled else { return }
                ExampleProviders.apply(snapshot)
                message = "Catalog revision \(snapshot.revision) is up to date."
            } catch {
                guard !Task.isCancelled else { return }
                ExampleLog.error("Catalog refresh failed", error: error)
                message = "Couldn’t update the catalog. Your existing models are still available."
            }
            guard let self else { return }
            setBusy(false, on: refreshButton)
            catalogStatus.text = message
            catalogStatus.isHidden = false
            announce(message)
        }
    }

    /// Invalidate even an offscreen listing or an already presented menu.
    /// The public catalog is independent of the account that listed models.
    @objc private func keyDidChange(_ notification: Notification) {
        guard notification.object as? String == provider.title else { return }
        clearListing()
    }

    private func clearListing() {
        listTask?.cancel()
        listTask = nil
        listingID = UUID()
        setBusy(false, on: fetchButton)
        resultTextView.text = nil
        fetchedModelButton.menu = nil
        fetchedModelButton.isHidden = true
    }

    private func fetchModels() {
        clearListing()
        setBusy(true, on: fetchButton)
        showResult("Loading…")
        ExampleLog.info("\(provider.title): fetching the model list")
        // A cancelled task must not touch UI afterwards: a newer fetch owns
        // the listing and the button by then.
        listTask = Task { [weak self, provider] in
            do {
                try Task.checkCancellation()
                let models = try await provider.listModels()
                guard let self, !Task.isCancelled else { return }
                ExampleLog.info("\(provider.title): the API listed \(models.count) models")
                showListing(models)
                setBusy(false, on: fetchButton)
            } catch {
                guard let self, !Task.isCancelled else { return }
                setBusy(false, on: fetchButton)
                // A cancellation is the caller's doing, never a failure to show.
                guard !(error is CancellationError) else {
                    resultTextView.text = nil
                    return
                }
                ExampleLog.error("\(provider.title): the model listing failed", error: error)
                showResult("Error: \(error.localizedDescription)", isError: true)
            }
        }
    }

    /// A listed ID becomes a custom model: the catalog presets are a dated snapshot, the listing is live.
    private func selectFetchedModel(_ id: String) {
        guard provider.selectCustomModel(id) else { return }
        ExampleLog.info("\(provider.title): model \(provider.logModelID) selected from the listing")
        ExampleProviders.providerDidChange(provider)
        modelDidChange()
    }

    private func modelDidChange() {
        keySection.showStatus(nil)
        rebuildModelMenu()
        refreshStatus()
    }

    /// The selection posts the change, so the demo pages under this one hear it.
    private func useInDemos() {
        ExampleProviders.selected = provider
        refreshStatus()
    }

    /// Off screen the page waits for viewWillAppear, which refreshes everything.
    @objc private func providersDidChange() {
        guard view.window != nil else { return }
        rebuildModelMenu()
        refreshStatus()
    }

    // MARK: - UI Updates

    private func rebuildModelMenu() {
        let elements = ExampleModelPicker.makeModelMenuElements(for: provider, presenter: self) { [weak self] in
            self?.modelDidChange()
        }
        modelButton.menu = UIMenu(children: elements)
        modelButton.configuration?.title = provider.currentModelName()
        modelButton.accessibilityValue = provider.currentModelName()
    }

    private func showListing(_ listed: [LLMRemoteModel]) {
        let models = listed.filter { provider.canSelectCustomModel($0.id) }
        guard !models.isEmpty else {
            showResult(listed.isEmpty ? "No models returned." : "The provider returned no usable model IDs.")
            return
        }
        showResult(models.map(ExampleProviderDescriptor.listingLine).joined(separator: "\n"), announcement: "\(models.count) models listed.")
        let currentListingID = listingID
        var items: [UIMenuElement] = models.prefix(Self.maxFetchedModelMenuItems).map { model in
            UIAction(title: model.id, subtitle: model.displayName == model.id ? nil : model.displayName) { [weak self] _ in
                guard let self, listingID == currentListingID else { return }
                selectFetchedModel(model.id)
            }
        }
        let leftOut = models.count - items.count
        if leftOut > 0 {
            items.append(UIAction(title: "\(leftOut) more in the list below", subtitle: "Enter one of them under Model, Custom…", attributes: .disabled) { _ in })
        }
        fetchedModelButton.menu = UIMenu(children: items)
        fetchedModelButton.isHidden = false
    }

    /// One snapshot per refresh (its Keychain answer cached until a key
    /// changes): the key section, the toggle, the use button, and the
    /// readout all render from it.
    private func refreshStatus() {
        let state = ExampleProviders.state(of: provider)
        keySection.update(state.key)
        enabledSwitch.isOn = state.isEnabled
        statusLabel.text = """
        Key: \(state.keyDescription)
        Model ID: \(provider.client.currentModelID)
        Available: \(state.isAvailable ? "yes" : "no")
        """
        let inUse = ExampleProviders.selected.title == provider.title
        useButton.isEnabled = state.isAvailable && !inUse
        useButton.configuration?.title = if inUse {
            "In use for the demos"
        } else if state.isAvailable {
            "Use in the demos"
        } else {
            "Needs a key and the toggle"
        }
    }
}
