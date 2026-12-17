//
//  ExampleModelPicker.swift
//  SophonExample
//
//  The provider-and-model pull-down the generation pages share. Providers that
//  are ready (toggle on, key stored) list their models and a custom ID in a
//  submenu; the rest jump to their settings page. The button reads the current
//  choice from ExampleProviders, so the pages never track it themselves; every
//  change posts ExampleProviders.didChangeNotification, on which the owning
//  page reloads the button. The model menu itself is shared with the provider
//  settings page.
//

import SophonCore
import UIKit

@MainActor
final class ExampleModelPicker {
    // MARK: - Properties

    let button: UIButton
    private weak var owner: UIViewController?

    // MARK: - Init

    init(owner: UIViewController) {
        self.owner = owner
        button = ExampleControls.makeMenuButton(accessibilityLabel: "Provider and model", hint: "Opens the providers and their models.")
        // Rebuilt every time the menu opens, so a key saved in Settings shows up
        // without a manual refresh. The states come from the cache, so an open
        // reads the Keychain only for a provider nothing has read since the last change.
        let deferred = UIDeferredMenuElement.uncached { [weak self] completion in
            completion(self?.makeMenuChildren() ?? [])
        }
        button.menu = UIMenu(children: [deferred])
        // No reload here: the owning page reloads in viewWillAppear, before the button is ever drawn.
    }

    // MARK: - Actions

    /// After a model was picked in `provider`'s submenu. The model menu has
    /// already posted the change; a switch to another provider posts again
    /// through the selection.
    private func use(_ provider: ExampleProviderDescriptor) {
        guard ExampleProviders.selected.title != provider.title else { return }
        ExampleProviders.selected = provider
    }

    // MARK: - Navigation

    private func openSettings(for provider: ExampleProviderDescriptor) {
        ExampleLog.info("Picker: opening Settings for \(provider.title)")
        owner?.navigationController?.pushViewController(ProviderSettingsViewController(provider: provider), animated: true)
    }

    // MARK: - UI Updates

    /// Re-reads the selection. The page calls it when it appears, on every
    /// `ExampleProviders.didChangeNotification` (Settings or another window
    /// can change the selection), and when a request lands, since a retired
    /// model falls back to another one.
    func reload() {
        let provider = ExampleProviders.selected
        let state = ExampleProviders.state(of: provider)
        // The selection can point at a provider that is not set up (the first
        // one on a fresh install); naming a model there would look ready.
        let subtitle = state.isAvailable ? state.modelName : "Not set up"
        button.configuration?.title = provider.title
        button.configuration?.subtitle = subtitle
        button.accessibilityValue = "\(provider.title), \(subtitle)"
    }

    private func makeMenuChildren() -> [UIMenuElement] {
        let selectedTitle = ExampleProviders.selected.title
        var ready: [UIMenuElement] = []
        var notReady: [UIMenuElement] = []
        for provider in ExampleProviders.all {
            // The items render from one snapshot per provider.
            let state = ExampleProviders.state(of: provider)
            if state.isAvailable {
                ready.append(makeProviderMenu(provider, state: state, isSelected: provider.title == selectedTitle))
            } else {
                notReady.append(UIAction(title: provider.taggedTitle, subtitle: state.setupNeed, image: UIImage(systemName: "key")) { [weak self] _ in
                    self?.openSettings(for: provider)
                })
            }
        }
        var sections: [UIMenuElement] = []
        if !ready.isEmpty {
            sections.append(UIMenu(title: "Ready", options: .displayInline, children: ready))
        }
        if !notReady.isEmpty {
            sections.append(UIMenu(title: "Set up in Settings", options: .displayInline, children: notReady))
        }
        return sections
    }

    /// One provider's submenu: its models, then the way to its settings page
    /// (where a rejected key gets replaced).
    private func makeProviderMenu(_ provider: ExampleProviderDescriptor, state: ExampleProviderState, isSelected: Bool) -> UIMenu {
        let models = Self.makeModelMenuElements(for: provider, presenter: owner) { [weak self] in
            self?.use(provider)
        }
        let settings = UIAction(title: "Settings…", image: UIImage(systemName: "gearshape")) { [weak self] _ in
            self?.openSettings(for: provider)
        }
        return UIMenu(
            title: provider.taggedTitle,
            subtitle: state.modelName,
            image: isSelected ? UIImage(systemName: "checkmark") : nil,
            children: models + [UIMenu(options: .displayInline, children: [settings])]
        )
    }

    // MARK: - Helpers

    /// A provider's presets with their catalog facts, then a custom ID. A
    /// selection is stored, then announced through
    /// `ExampleProviders.didChangeNotification`, then `onChange` runs.
    static func makeModelMenuElements(for provider: ExampleProviderDescriptor, presenter: UIViewController?, onChange: @escaping () -> Void) -> [UIMenuElement] {
        var actions = provider.modelOptions().map { option in
            UIAction(title: option.title, subtitle: option.subtitle, state: option.isSelected ? .on : .off) { _ in
                option.select()
                ExampleLog.info("\(provider.title): model \(provider.logModelID) selected")
                ExampleProviders.providerDidChange(provider)
                onChange()
            }
        }
        let unlisted = !actions.contains { $0.state == .on }
        actions.append(UIAction(title: "Custom…", state: unlisted ? .on : .off) { [weak presenter] _ in
            let alert = makeCustomModelAlert(for: provider) { id in
                guard provider.selectCustomModel(id) else { return }
                ExampleLog.info("\(provider.title): model \(provider.logModelID) selected manually")
                ExampleProviders.providerDidChange(provider)
                onChange()
            }
            presenter?.present(alert, animated: true)
        })
        return actions
    }

    /// The custom-model prompt. A model ID is case-sensitive and often
    /// carries dashes and dots, so the field leaves what is typed alone.
    private static func makeCustomModelAlert(for provider: ExampleProviderDescriptor, onUse: @escaping (String) -> Void) -> UIAlertController {
        let alert = UIAlertController(title: "Custom Model", message: "Enter a \(provider.title) model ID. API keys belong in Settings.", preferredStyle: .alert)
        let use = UIAlertAction(title: "Use", style: .default) { [weak alert] _ in
            let id = (alert?.textFields?.first?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            onUse(id)
        }
        use.isEnabled = false
        alert.addTextField { [use] field in
            let current = provider.client.currentModelID
            field.placeholder = provider.canSelectCustomModel(current) ? current : "Model ID"
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
            field.spellCheckingType = .no
            field.smartDashesType = .no
            field.smartQuotesType = .no
            field.keyboardType = .asciiCapable
            field.addAction(UIAction { [weak field, weak use] _ in
                let id = (field?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                use?.isEnabled = provider.canSelectCustomModel(id)
            }, for: .editingChanged)
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(use)
        return alert
    }
}
