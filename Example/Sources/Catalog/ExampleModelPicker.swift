//
//  ExampleModelPicker.swift
//  SophonExample
//
//  The provider-and-model pull-down the generation pages share. Providers that
//  are ready (toggle on, key stored) list their models and a custom ID in a
//  submenu; the rest jump to their settings page. The button reads the current
//  choice from ExampleProviders, so the pages never track it themselves.
//

import SophonCore
import UIKit

@MainActor
final class ExampleModelPicker {
    // MARK: - Properties

    let button: UIButton
    /// Runs after a provider or model change has landed and the button title is refreshed.
    var onChange: (() -> Void)?
    private weak var owner: UIViewController?

    // MARK: - Init

    init(owner: ExamplePageViewController) {
        self.owner = owner
        button = owner.makeMenuButton(accessibilityLabel: "Provider and model", hint: "Opens the providers and their models.")
        // Rebuilt every time the menu opens, so a key saved in Settings shows up without a manual refresh.
        let deferred = UIDeferredMenuElement.uncached { [weak self] completion in
            completion(self?.makeMenuChildren() ?? [])
        }
        button.menu = UIMenu(children: [deferred])
        reload()
    }

    // MARK: - Actions

    private func use(_ provider: ExampleProviderDescriptor) {
        ExampleProviders.selected = provider
        reload()
        onChange?()
    }

    private func promptForCustomModel(_ provider: ExampleProviderDescriptor) {
        let alert = Self.makeCustomModelAlert(for: provider) { [weak self] id in
            provider.selectCustomModel(id)
            self?.use(provider)
        }
        owner?.present(alert, animated: true)
    }

    // MARK: - Navigation

    private func openSettings(for provider: ExampleProviderDescriptor) {
        ExampleLog.info("Picker: opening Settings for \(provider.title)")
        owner?.navigationController?.pushViewController(ProviderSettingsViewController(provider: provider), animated: true)
    }

    // MARK: - UI Updates

    /// Re-reads the selection; call it from viewWillAppear, since Settings can change it.
    func reload() {
        let provider = ExampleProviders.selected
        button.configuration?.title = provider.title
        button.configuration?.subtitle = provider.currentModelName()
        button.accessibilityValue = "\(provider.title), \(provider.currentModelName())"
    }

    private func makeMenuChildren() -> [UIMenuElement] {
        let selectedTitle = ExampleProviders.selected.title
        var ready: [UIMenuElement] = []
        var notReady: [UIMenuElement] = []
        for provider in ExampleProviders.all {
            if provider.isAvailable {
                ready.append(makeProviderMenu(provider, isSelected: provider.title == selectedTitle))
            } else {
                notReady.append(UIAction(
                    title: provider.title,
                    subtitle: provider.configuration.hasAPIKey ? "Switched off in Settings" : "No key yet",
                    image: UIImage(systemName: "key")
                ) { [weak self] _ in self?.openSettings(for: provider) })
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

    /// One provider's submenu: its presets with catalog facts, then a custom ID.
    private func makeProviderMenu(_ provider: ExampleProviderDescriptor, isSelected: Bool) -> UIMenu {
        var actions = provider.modelOptions().map { option in
            UIAction(title: option.title, subtitle: option.subtitle, state: option.isSelected ? .on : .off) { [weak self] _ in
                option.select()
                self?.use(provider)
            }
        }
        actions.append(UIAction(title: "Custom…", state: provider.isCustomModelSelected() ? .on : .off) { [weak self] _ in
            self?.promptForCustomModel(provider)
        })
        return UIMenu(
            title: provider.title,
            subtitle: provider.currentModelName(),
            image: isSelected ? UIImage(systemName: "checkmark") : nil,
            children: actions
        )
    }

    // MARK: - Helpers

    /// The custom-model prompt, shared with the provider settings page.
    static func makeCustomModelAlert(for provider: ExampleProviderDescriptor, onUse: @escaping (String) -> Void) -> UIAlertController {
        let alert = UIAlertController(title: "Custom Model", message: "Enter a \(provider.title) model ID.", preferredStyle: .alert)
        alert.addTextField { [provider] in $0.placeholder = provider.client.currentModelID }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Use", style: .default) { [weak alert] _ in
            let id = (alert?.textFields?.first?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty else { return }
            onUse(id)
        })
        return alert
    }
}
