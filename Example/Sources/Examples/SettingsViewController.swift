//
//  SettingsViewController.swift
//  SophonExample
//
//  The provider list: every endpoint the example offers, grouped by how it
//  can be used without paying, each row showing its key state and model. A
//  row opens that provider's settings page.
//

import UIKit

final class SettingsViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    // MARK: - Properties

    /// Groups in ExampleAccessGroup order, providers in ExampleProviders.all order; empty groups are dropped.
    private let sections: [(group: ExampleAccessGroup, providers: [ExampleProviderDescriptor])] = ExampleAccessGroup.allCases.compactMap { group in
        let providers = ExampleProviders.all.filter { $0.accessGroup == group }
        return providers.isEmpty ? nil : (group, providers)
    }

    private lazy var tableView: UITableView = {
        let tableView = UITableView(frame: .zero, style: .insetGrouped)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "cell")
        return tableView
    }()

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground

        view.addSubview(tableView)
        tableView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // Keys, toggles, models, and the demo selection all change on the detail page.
        tableView.reloadData()
    }

    // MARK: - Data Source

    func numberOfSections(in tableView: UITableView) -> Int {
        sections.count
    }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        sections[section].group.title
    }

    func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        sections[section].group.footer
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        sections[section].providers.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "cell", for: indexPath)
        let provider = sections[indexPath.section].providers[indexPath.row]
        let inUse = ExampleProviders.selected.title == provider.title

        var config = cell.defaultContentConfiguration()
        config.text = provider.title
        config.secondaryText = (inUse ? "In use for the demos · " : "") + provider.statusSummary
        config.image = UIImage(systemName: inUse ? "checkmark.circle.fill" : provider.isAvailable ? "key.fill" : "key")
        cell.contentConfiguration = config
        cell.accessoryType = .disclosureIndicator
        cell.accessibilityValue = config.secondaryText
        return cell
    }

    // MARK: - Delegate

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let provider = sections[indexPath.section].providers[indexPath.row]
        navigationController?.pushViewController(ProviderSettingsViewController(provider: provider), animated: true)
    }
}
