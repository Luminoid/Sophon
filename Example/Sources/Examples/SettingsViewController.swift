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

    /// A provider with the state its row shows.
    private struct Row {
        let provider: ExampleProviderDescriptor
        let state: ExampleProviderState
        let isInUse: Bool
    }

    /// Groups in ExampleAccessGroup order, providers in ExampleProviders.all
    /// order; empty groups are dropped. Rebuilt when the list appears and on
    /// every provider change while it is on screen, so the cells render from
    /// a snapshot and never read the Keychain themselves.
    private var sections: [(group: ExampleAccessGroup, rows: [Row])] = []

    private lazy var tableView: UITableView = {
        let tableView = UITableView(frame: .zero, style: .insetGrouped)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "cell")
        // Rows keep a readable line length on a wide iPad window.
        tableView.cellLayoutMarginsFollowReadableWidth = true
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
        // Another window can save a key or switch the demos while this list is up.
        // A selector-based observer unregisters itself when the list goes away.
        NotificationCenter.default.addObserver(self, selector: #selector(providersDidChange), name: ExampleProviders.didChangeNotification, object: nil)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // Keys, toggles, models, and the demo selection all change on the detail page.
        reloadSections()
    }

    // MARK: - Actions

    /// Off screen the list waits for viewWillAppear.
    @objc private func providersDidChange() {
        guard view.window != nil else { return }
        reloadSections()
    }

    // MARK: - UI Updates

    private func reloadSections() {
        let selectedTitle = ExampleProviders.selected.title
        // The Keychain answers come from the cache; only a provider whose key changed is read again.
        let rows = ExampleProviders.all.map { Row(provider: $0, state: ExampleProviders.state(of: $0), isInUse: $0.title == selectedTitle) }
        sections = ExampleAccessGroup.allCases.compactMap { group in
            let groupRows = rows.filter { $0.provider.accessGroup == group }
            return groupRows.isEmpty ? nil : (group, groupRows)
        }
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
        sections[section].rows.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "cell", for: indexPath)
        let row = sections[indexPath.section].rows[indexPath.row]

        // VoiceOver reads the text and the secondary text of the configuration; the cell adds no value of its own.
        var config = cell.defaultContentConfiguration()
        config.text = row.provider.taggedTitle
        config.textProperties.numberOfLines = 0
        config.secondaryText = (row.isInUse ? "In use for the demos · " : "") + row.state.summary
        config.image = UIImage(systemName: row.isInUse ? "checkmark.circle.fill" : row.state.isAvailable ? "key.fill" : "key")
        cell.contentConfiguration = config
        cell.accessoryType = .disclosureIndicator
        return cell
    }

    // MARK: - Delegate

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let provider = sections[indexPath.section].rows[indexPath.row].provider
        navigationController?.pushViewController(ProviderSettingsViewController(provider: provider), animated: true)
    }
}
