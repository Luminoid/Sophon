//
//  ExampleAPIKeySectionView.swift
//  SophonExample
//
//  The API-key section of a provider's settings page: the stored key, masked
//  or shown in full, the entry field, Save and Delete, and a status line. The
//  view owns what is on screen; the page owns the Keychain calls and hears
//  what the user asked for through the callbacks.
//

import UIKit

final class ExampleAPIKeySectionView: UIView {
    // MARK: - Properties

    /// The user asked to store what the field holds: trimmed, never empty.
    var onSave: ((String) -> Void)?
    /// The user asked to remove the stored key; the page confirms before it does.
    var onDelete: (() -> Void)?
    /// The user asked for the stored key on the clipboard.
    var onCopy: (() -> Void)?
    /// Hands over the stored key when the user asks to see it. The view holds
    /// it only for as long as it is shown.
    var loadKey: (() -> String?)?

    private let providerTitle: String
    private var key = ExampleProviderState.Key.missing
    /// The stored key while it is shown in full; nil while it is masked. The
    /// entry field shows its characters for just as long.
    private var revealedKey: String?

    /// The stored key, masked to its last four characters or shown in full.
    /// VoiceOver reads the label and a value that never spells out the key.
    private lazy var previewLabel: UILabel = {
        let label = UILabel()
        label.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: .monospacedSystemFont(ofSize: 15, weight: .regular))
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        label.lineBreakMode = .byCharWrapping
        label.accessibilityLabel = "Stored key"
        return label
    }()

    private lazy var revealButton = ExampleControls.makeInlineButton("Show", systemImage: "eye") { [weak self] in self?.toggleReveal() }

    private lazy var copyButton: UIButton = {
        let button = ExampleControls.makeInlineButton("Copy", systemImage: "doc.on.doc") { [weak self] in self?.onCopy?() }
        button.accessibilityLabel = "Copy the stored key"
        return button
    }()

    /// Hidden while nothing is stored. A row at the standard text sizes, a
    /// column at the accessibility sizes (see `updatePreviewAxis`).
    private lazy var previewRow: UIStackView = {
        let row = UIStackView(arrangedSubviews: [previewLabel, revealButton, copyButton])
        row.spacing = ExamplePageViewController.inlineSpacing
        row.isHidden = true
        return row
    }()

    private lazy var keyField: UITextField = {
        let field = ExampleControls.makeTextField(placeholder: "\(providerTitle) API key")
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
        field.addAction(UIAction { [weak self] _ in
            // Return saves what was typed; on an empty field it only drops the keyboard.
            guard let self, keyField.hasText else { return }
            save()
        }, for: .editingDidEndOnExit)
        return field
    }()

    private lazy var deleteButton: UIButton = {
        let button = ExampleControls.makeSecondaryButton("Delete") { [weak self] in self?.onDelete?() }
        button.role = .destructive
        button.isEnabled = false
        return button
    }()

    /// What the last key action did. It sits right under the buttons because
    /// the page's Status section is off screen on phones.
    private lazy var statusLabel: UILabel = {
        let label = ExampleControls.makeFootnoteLabel()
        label.isHidden = true
        return label
    }()

    // MARK: - Init

    init(providerTitle: String) {
        self.providerTitle = providerTitle
        super.init(frame: .zero)
        setupLayout()
        updatePreviewAxis()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: Self, _: UITraitCollection) in
            view.updatePreviewAxis()
        }
        // A key left on screen would land in the app switcher's snapshot. A
        // selector-based observer unregisters itself when the view goes away.
        NotificationCenter.default.addObserver(self, selector: #selector(sceneWillDeactivate), name: UIScene.willDeactivateNotification, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    // MARK: - Setup

    private func setupLayout() {
        let buttonRow = ExampleControls.makeButtonRow([
            ExampleControls.makeActionButton("Save") { [weak self] in self?.save() },
            deleteButton,
        ])
        let stack = UIStackView(arrangedSubviews: [previewRow, keyField, buttonRow, statusLabel])
        stack.axis = .vertical
        stack.spacing = ExamplePageViewController.itemSpacing
        addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    // MARK: - Actions

    /// Hands the field's text to `onSave`. The Save button, Return in the
    /// field, and the page's Command-Return all land here.
    func save() {
        let entry = (keyField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !entry.isEmpty else {
            showStatus("Enter a key first.", isError: true)
            return
        }
        onSave?(entry)
    }

    private func toggleReveal() {
        if revealedKey == nil {
            guard let stored = loadKey?() else {
                showStatus("The Keychain did not hand over the key.", isError: true)
                return
            }
            revealedKey = stored
        } else {
            revealedKey = nil
        }
        ExampleLog.info("\(providerTitle): stored API key \(revealedKey == nil ? "hidden" : "revealed")")
        render()
    }

    @objc private func sceneWillDeactivate() {
        hideKey()
    }

    // MARK: - UI Updates

    /// Shows what the Keychain holds now; the page calls it on every refresh.
    func update(_ key: ExampleProviderState.Key) {
        self.key = key
        // Another window can replace a revealed key with one having the same masked suffix.
        if let revealedKey, !key.isStored || loadKey?() != revealedKey {
            self.revealedKey = nil
        }
        render()
    }

    /// Masks the stored key and the entry field again.
    func hideKey() {
        guard revealedKey != nil else { return }
        revealedKey = nil
        ExampleLog.info("\(providerTitle): stored API key hidden")
        render()
    }

    /// After the stored key changed: empties the field, drops the keyboard
    /// (the stored-key row and the status line sit under it), and forgets a
    /// key that was shown. The page follows up with `update`.
    func storedKeyDidChange() {
        keyField.text = nil
        keyField.resignFirstResponder()
        revealedKey = nil
    }

    /// The line under the buttons; nil clears it. VoiceOver hears a new line.
    func showStatus(_ text: String?, isError: Bool = false) {
        statusLabel.text = text
        statusLabel.textColor = isError ? ExampleControls.errorTextColor : .secondaryLabel
        statusLabel.isHidden = text == nil
        if let text {
            UIAccessibility.post(notification: .announcement, argument: text)
        }
    }

    /// The two buttons never shrink, and at the accessibility text sizes
    /// they would leave the key a column one character wide. There the label
    /// goes above the buttons.
    private func updatePreviewAxis() {
        let isStacked = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        previewRow.axis = isStacked ? .vertical : .horizontal
        previewRow.alignment = isStacked ? .leading : .center
    }

    private func render() {
        let isRevealed = revealedKey != nil
        switch key {
        case let .stored(masked):
            previewLabel.text = revealedKey ?? masked
            previewLabel.accessibilityValue = isRevealed ? "shown" : Self.spokenForm(ofMasked: masked)
        case .missing:
            previewLabel.text = nil
            previewLabel.accessibilityValue = nil
        case let .unreadable(status):
            // The Keychain refused the read (a locked device, for one); a key may well be stored.
            previewLabel.text = "Unreadable (Keychain status \(status))"
            previewLabel.accessibilityValue = "unreadable"
        }
        previewRow.isHidden = key == .missing
        // Show and Copy need a key the Keychain hands over.
        revealButton.isHidden = !key.isStored
        copyButton.isHidden = !key.isStored
        // Delete stays available for an unreadable key: removing the item is the way out of one that never reads again.
        deleteButton.isEnabled = key != .missing
        setFieldSecure(!isRevealed)
        revealButton.configuration?.title = isRevealed ? "Hide" : "Show"
        revealButton.configuration?.image = UIImage(systemName: isRevealed ? "eye.slash" : "eye")
        revealButton.accessibilityLabel = isRevealed ? "Hide the stored key" : "Show the stored key"
    }

    /// Every refresh lands here; assigning the same value would still reload a focused field's keyboard.
    private func setFieldSecure(_ secure: Bool) {
        guard keyField.isSecureTextEntry != secure else { return }
        keyField.isSecureTextEntry = secure
    }

    // MARK: - Helpers

    /// "hidden, ends in cD3f" for "••••cD3f"; a short key masks to bullets alone and reads as "hidden".
    private static func spokenForm(ofMasked masked: String) -> String {
        let suffix = masked.drop { $0 == "\u{2022}" }
        return suffix.isEmpty ? "hidden" : "hidden, ends in \(suffix)"
    }
}
