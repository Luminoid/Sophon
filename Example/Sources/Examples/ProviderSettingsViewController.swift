//
//  ProviderSettingsViewController.swift
//  SophonExample
//
//  One provider's settings: API key storage (SophonKeychain via the
//  configuration) with a masked-or-revealed preview of the stored key,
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

    // MARK: - Properties

    private let provider: ExampleProviderDescriptor
    private var listTask: Task<Void, Never>?
    /// Whether the stored key and the entry field show their characters. Reset
    /// whenever the page appears, so a key is never left on screen by accident.
    private var isKeyRevealed = false

    private lazy var accessLabel = makeFootnoteLabel(Self.accessDescription(provider))

    /// The stored key, masked to its last four characters or shown in full.
    private lazy var keyPreviewLabel: UILabel = {
        let label = UILabel()
        label.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: .monospacedSystemFont(ofSize: 15, weight: .regular))
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        label.lineBreakMode = .byCharWrapping
        label.accessibilityLabel = "Stored key"
        return label
    }()

    private lazy var revealButton = makeInlineButton("Show", systemImage: "eye") { [weak self] in self?.toggleKeyReveal() }

    private lazy var copyButton: UIButton = {
        let button = makeInlineButton("Copy", systemImage: "doc.on.doc") { [weak self] in self?.copyKey() }
        button.accessibilityLabel = "Copy the stored key"
        return button
    }()

    /// Hidden until a key is stored.
    private lazy var keyPreviewRow: UIStackView = {
        let row = UIStackView(arrangedSubviews: [keyPreviewLabel, revealButton, copyButton])
        row.spacing = 8
        row.alignment = .center
        row.isHidden = true
        return row
    }()

    private lazy var keyField: UITextField = {
        let field = UITextField()
        field.placeholder = "\(provider.title) API key"
        field.borderStyle = .roundedRect
        field.isSecureTextEntry = true
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        // A revealed field is a plain one: keep smart punctuation from rewriting a key's dashes or quotes.
        field.spellCheckingType = .no
        field.smartDashesType = .no
        field.smartQuotesType = .no
        field.smartInsertDeleteType = .no
        field.keyboardType = .asciiCapable
        field.returnKeyType = .done
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.addAction(UIAction { [weak self] _ in
            // Return saves what was typed; on an empty field it only drops the keyboard.
            guard let self, keyField.hasText else { return }
            saveKey()
        }, for: .editingDidEndOnExit)
        return field
    }()

    private lazy var deleteButton: UIButton = {
        let button = makeSecondaryButton("Delete") { [weak self] in self?.deleteKey() }
        button.role = .destructive
        return button
    }()

    /// Inline confirmation under the Save/Delete row; the Status section is off-screen on phones.
    private lazy var keyStatusLabel: UILabel = {
        let label = makeFootnoteLabel()
        label.isHidden = true
        return label
    }()

    private lazy var enabledSwitch: UISwitch = {
        let toggle = UISwitch()
        toggle.isOn = provider.configuration.isEnabled
        toggle.accessibilityLabel = "\(provider.title) enabled"
        toggle.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            provider.configuration.setEnabled(enabledSwitch.isOn)
            ExampleLog.info("\(provider.title): feature toggle switched \(enabledSwitch.isOn ? "on" : "off")")
            refreshStatus()
        }, for: .valueChanged)
        return toggle
    }()

    private lazy var toggleLabel: UILabel = {
        let label = UILabel()
        label.text = "\(provider.title) enabled"
        label.font = .preferredFont(forTextStyle: .body)
        label.adjustsFontForContentSizeCategory = true
        return label
    }()

    private lazy var modelButton = makeMenuButton(accessibilityLabel: "Model", hint: "Opens a list of models.")
    private lazy var fetchButton = makeSecondaryButton("Fetch models from the API") { [weak self] in self?.fetchModels() }
    private lazy var listingLabel = makeFootnoteLabel(provider.listModelsNote)

    /// Picks one of the fetched IDs as a custom model; shown once a listing succeeds.
    private lazy var listedModelButton: UIButton = {
        let button = makeMenuButton(accessibilityLabel: "Fetched model", hint: "Opens the models the API listed.")
        button.configuration?.title = "Use a fetched model"
        button.isHidden = true
        return button
    }()

    private lazy var listedModelsTextView = makeResultTextView()
    private lazy var useButton = makeActionButton("Use in the demos") { [weak self] in self?.useInDemos() }

    private lazy var statusLabel: UILabel = {
        let label = UILabel()
        label.font = .preferredFont(forTextStyle: .body)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        return label
    }()

    // MARK: - Init

    init(provider: ExampleProviderDescriptor) {
        self.provider = provider
        super.init(nibName: nil, bundle: nil)
        title = provider.title
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    deinit {
        listTask?.cancel()
    }

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()

        stackView.addArrangedSubview(accessLabel)

        addSectionHeader("API Key")
        stackView.addArrangedSubview(keyPreviewRow)
        stackView.addArrangedSubview(keyField)
        let buttonRow = UIStackView(arrangedSubviews: [
            makeActionButton("Save") { [weak self] in self?.saveKey() },
            deleteButton,
        ])
        buttonRow.spacing = 12
        buttonRow.distribution = .fillEqually
        stackView.addArrangedSubview(buttonRow)
        stackView.addArrangedSubview(keyStatusLabel)
        addFootnote(
            "Stored in the Keychain under the account this app's configuration names, one per provider and region. "
                + "The stored key shows its last four characters; Show reveals all of it (and what you type), and Copy puts it on this device's clipboard for a minute."
        )

        addSectionHeader("Feature Toggle")
        let toggleRow = UIStackView(arrangedSubviews: [toggleLabel, enabledSwitch])
        toggleRow.spacing = 12
        stackView.addArrangedSubview(toggleRow)
        addFootnote("isAvailable is true only when the toggle is on AND a key is stored.")

        addSectionHeader("Model")
        stackView.addArrangedSubview(modelButton)
        addFootnote("Presets come from the catalog's current models; Sophon picks the default. A stored model the app no longer offers resolves through the successor chain, then the fallback model.")
        stackView.addArrangedSubview(fetchButton)
        stackView.addArrangedSubview(listingLabel)
        stackView.addArrangedSubview(listedModelButton)
        stackView.addArrangedSubview(listedModelsTextView)

        addSectionHeader("Demos")
        stackView.addArrangedSubview(useButton)
        addFootnote("The Structured Output and Chat pages talk to the provider in use. Their picker switches provider and model as well.")

        addSectionHeader("Status")
        stackView.addArrangedSubview(statusLabel)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // A second window may have changed the key, the model, or the demo selection.
        isKeyRevealed = false
        enabledSwitch.isOn = provider.configuration.isEnabled
        rebuildModelMenu()
        refreshStatus()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if isKeyRevealed {
            isKeyRevealed = false
            refreshKeyPreview()
        }
    }

    // MARK: - Actions

    private func toggleKeyReveal() {
        isKeyRevealed.toggle()
        ExampleLog.info("\(provider.title): stored API key \(isKeyRevealed ? "revealed" : "hidden")")
        refreshKeyPreview()
    }

    /// Local to this device and gone after `clipboardLifetime`, so a pasted key
    /// does not linger in Universal Clipboard or the clipboard history.
    private func copyKey() {
        guard let key = provider.configuration.loadAPIKey() else { return }
        UIPasteboard.general.setItems(
            [[UTType.utf8PlainText.identifier: key]],
            options: [.localOnly: true, .expirationDate: Date(timeIntervalSinceNow: Self.clipboardLifetime)]
        )
        ExampleLog.info("\(provider.title): API key copied to the clipboard (this device only, cleared after \(Int(Self.clipboardLifetime)) seconds)")
        showKeyStatus("Key copied. It stays on this device and leaves the clipboard after a minute.")
    }

    private func saveKey() {
        let key = (keyField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            showKeyStatus("Enter a key first.")
            return
        }
        do {
            try provider.configuration.saveAPIKey(key)
        } catch {
            ExampleLog.error("\(provider.title): saving the API key failed: \(error.localizedDescription)")
            showKeyStatus(error.localizedDescription)
            return
        }
        keyField.text = nil
        // The preview row and status sit under the keyboard; drop it so they show.
        keyField.resignFirstResponder()
        ExampleLog.info("\(provider.title): API key saved")
        showKeyStatus("Key saved.")
        refreshStatus()
    }

    private func deleteKey() {
        provider.configuration.deleteAPIKey()
        keyField.text = nil
        keyField.resignFirstResponder()
        ExampleLog.info("\(provider.title): API key removed")
        showKeyStatus("Key removed.")
        refreshStatus()
    }

    private func promptForCustomModel() {
        let alert = ExampleModelPicker.makeCustomModelAlert(for: provider) { [weak self] id in
            guard let self else { return }
            provider.selectCustomModel(id)
            ExampleLog.info("\(provider.title): custom model \(id) selected")
            rebuildModelMenu()
            refreshStatus()
        }
        present(alert, animated: true)
    }

    private func fetchModels() {
        listTask?.cancel()
        setBusy(true, on: fetchButton)
        listedModelsTextView.text = "Loading…"
        listedModelButton.isHidden = true
        ExampleLog.info("\(provider.title): fetching the model list")
        let selected = provider
        listTask = Task { [weak self] in
            do {
                let models = try await selected.listModels()
                guard let self, !Task.isCancelled else { return }
                ExampleLog.info("\(selected.title): the API listed \(models.count) models")
                listedModelsTextView.text = models.isEmpty ? "No models returned." : models.map(Self.describe).joined(separator: "\n")
                listedModelButton.menu = UIMenu(children: models.map { model in
                    UIAction(title: model.id, subtitle: model.displayName == model.id ? nil : model.displayName) { [weak self] _ in
                        self?.selectListedModel(model.id)
                    }
                })
                listedModelButton.isHidden = models.isEmpty
                setBusy(false, on: fetchButton)
            } catch {
                guard let self, !Task.isCancelled else { return }
                ExampleLog.error("\(selected.title): the model listing failed: \(error.localizedDescription)")
                listedModelsTextView.text = "Error: \(error.localizedDescription)"
                setBusy(false, on: fetchButton)
            }
        }
    }

    /// A listed ID becomes a custom model: the catalog presets are a dated snapshot, the listing is live.
    private func selectListedModel(_ id: String) {
        provider.selectCustomModel(id)
        ExampleLog.info("\(provider.title): custom model \(id) selected from the listing")
        rebuildModelMenu()
        refreshStatus()
    }

    private func useInDemos() {
        ExampleProviders.selected = provider
        refreshStatus()
    }

    // MARK: - UI Updates

    private func rebuildModelMenu() {
        var actions = provider.modelOptions().map { option in
            UIAction(title: option.title, subtitle: option.subtitle, state: option.isSelected ? .on : .off) { [weak self] _ in
                guard let self else { return }
                option.select()
                ExampleLog.info("\(provider.title): model \(option.title) selected")
                rebuildModelMenu()
                refreshStatus()
            }
        }
        actions.append(UIAction(title: "Custom…", state: provider.isCustomModelSelected() ? .on : .off) { [weak self] _ in
            self?.promptForCustomModel()
        })
        modelButton.menu = UIMenu(children: actions)
        modelButton.configuration?.title = provider.currentModelName()
        modelButton.accessibilityValue = provider.currentModelName()
    }

    private func refreshKeyPreview() {
        guard case let .stored(key) = provider.configuration.apiKeyStatus() else {
            isKeyRevealed = false
            keyPreviewRow.isHidden = true
            setKeyFieldSecure(true)
            return
        }
        keyPreviewRow.isHidden = false
        keyPreviewLabel.text = isKeyRevealed ? key : provider.configuration.maskedAPIKeyDisplay
        setKeyFieldSecure(!isKeyRevealed)
        revealButton.configuration?.title = isKeyRevealed ? "Hide" : "Show"
        revealButton.configuration?.image = UIImage(systemName: isKeyRevealed ? "eye.slash" : "eye")
        revealButton.accessibilityLabel = isKeyRevealed ? "Hide the stored key" : "Show the stored key"
    }

    private func refreshStatus() {
        refreshKeyPreview()
        let masked = provider.configuration.maskedAPIKeyDisplay ?? "none"
        let availability = provider.isAvailable ? "yes" : "no"
        statusLabel.text = """
        Key: \(masked)
        Model ID: \(provider.client.currentModelID)
        Available: \(availability)
        """
        let inUse = ExampleProviders.selected.title == provider.title
        useButton.isEnabled = !inUse
        useButton.configuration?.title = inUse ? "In use for the demos" : "Use in the demos"
    }

    /// Every status refresh lands here; assigning the same value would still reload a focused field's keyboard.
    private func setKeyFieldSecure(_ secure: Bool) {
        guard keyField.isSecureTextEntry != secure else { return }
        keyField.isSecureTextEntry = secure
    }

    private func showKeyStatus(_ text: String?) {
        keyStatusLabel.text = text
        keyStatusLabel.isHidden = text == nil
    }

    // MARK: - Helpers

    private static func accessDescription(_ provider: ExampleProviderDescriptor) -> String {
        let access = provider.freeAccess.note ?? "Paid from the first token."
        return provider.keyHint.isEmpty ? access : "\(access)\nGet a key at \(provider.keyHint)"
    }

    private static func describe(_ model: LLMRemoteModel) -> String {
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
