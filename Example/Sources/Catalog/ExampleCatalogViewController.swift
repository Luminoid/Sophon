//
//  ExampleCatalogViewController.swift
//  SophonExample
//
//  Catalog list that navigates to a page per demonstrated capability.
//  Command-Comma opens Settings from here.
//

import UIKit

// MARK: - Catalog Data

private struct ExampleItem {
    let title: String
    let subtitle: String
    let iconName: String
    let makeViewController: @MainActor () -> UIViewController
}

private struct ExampleSection {
    let title: String
    let items: [ExampleItem]
}

/// Its own constant so Command-Comma opens the same page the row does.
private let settingsItem = ExampleItem(
    title: "Settings",
    subtitle: "Providers, API keys, feature toggles, models",
    iconName: "gearshape",
    makeViewController: { SettingsViewController() }
)

private let exampleSections: [ExampleSection] = [
    // Keys first: the generation demos need a stored API key.
    ExampleSection(title: "Setup", items: [
        settingsItem,
        ExampleItem(
            title: "Compare Models",
            subtitle: "Prices, context windows and capabilities",
            iconName: "rectangle.split.2x1",
            makeViewController: { ModelComparisonViewController() }
        ),
    ]),
    ExampleSection(title: "Generation", items: [
        ExampleItem(
            title: "Structured Output",
            subtitle: "Schema-constrained JSON with generateStructured",
            iconName: "curlybraces",
            makeViewController: { StructuredOutputViewController() }
        ),
        ExampleItem(
            title: "Chat",
            subtitle: "Multi-turn conversation with a system message and generateText",
            iconName: "bubble.left.and.bubble.right",
            makeViewController: { ChatViewController() }
        ),
        ExampleItem(
            title: "Image Input",
            subtitle: "A picture and a question with encodeImages and generateText",
            iconName: "photo",
            makeViewController: { ImageInputViewController() }
        ),
    ]),
    ExampleSection(title: "Core", items: [
        ExampleItem(
            title: "JSON Extractor",
            subtitle: "Fence stripping, brace extraction, truncation repair (offline)",
            iconName: "wand.and.sparkles",
            makeViewController: { JSONExtractorViewController() }
        ),
    ]),
]

// MARK: - About Section

private struct InfoItem {
    let title: String
    let detail: String
    let iconName: String
    let isLink: Bool

    init(_ title: String, detail: String, iconName: String, isLink: Bool = false) {
        self.title = title
        self.detail = detail
        self.iconName = iconName
        self.isLink = isLink
    }

    /// A string from the app's Info.plist, so the row follows the build settings.
    static func bundleValue(_ key: String) -> String? {
        Bundle.main.infoDictionary?[key] as? String
    }
}

private let aboutItems: [InfoItem] = [
    InfoItem("Version", detail: InfoItem.bundleValue("CFBundleShortVersionString") ?? "—", iconName: "tag"),
    InfoItem("GitHub", detail: "Luminoid/Sophon", iconName: "link", isLink: true),
    InfoItem("Platform", detail: InfoItem.bundleValue("MinimumOSVersion").map { "iOS \($0) or later" } ?? "iOS", iconName: "iphone"),
    InfoItem("Dependencies", detail: "None", iconName: "shippingbox"),
    InfoItem("License", detail: "MIT", iconName: "doc.text"),
]

// MARK: - ExampleCatalogViewController

final class ExampleCatalogViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    // MARK: - Constants

    private static let githubURL = URL(string: "https://github.com/Luminoid/Sophon")
    private static let aboutSectionIndex = exampleSections.count

    // MARK: - Properties

    private lazy var tableView: UITableView = {
        let tableView = UITableView(frame: .zero, style: .insetGrouped)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "cell")
        // Rows keep a readable line length on a wide iPad window.
        tableView.cellLayoutMarginsFollowReadableWidth = true
        return tableView
    }()

    /// Lets Command-Comma reach the list; a pushed page takes over first responder.
    override var canBecomeFirstResponder: Bool { true }

    override var keyCommands: [UIKeyCommand]? {
        let settings = UIKeyCommand(input: ",", modifierFlags: .command, action: #selector(openSettingsFromKeyboard))
        settings.discoverabilityTitle = "Open Settings"
        return [settings]
    }

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Sophon"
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

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        becomeFirstResponder()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // A pushed page would otherwise find Command-Comma still answered here.
        resignFirstResponder()
    }

    // MARK: - Actions

    /// Only while the list is on top; a page pushed over it has its own shortcuts.
    @objc private func openSettingsFromKeyboard() {
        guard navigationController?.topViewController === self else { return }
        open(settingsItem)
    }

    private func open(_ item: ExampleItem) {
        let detail = item.makeViewController()
        detail.title = item.title
        navigationController?.pushViewController(detail, animated: true)
    }

    // MARK: - Data Source

    func numberOfSections(in tableView: UITableView) -> Int {
        exampleSections.count + 1 // +1 for About
    }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        if section == Self.aboutSectionIndex { return "About" }
        return exampleSections[section].title
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        if section == Self.aboutSectionIndex { return aboutItems.count }
        return exampleSections[section].items.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "cell", for: indexPath)

        if indexPath.section == Self.aboutSectionIndex {
            let info = aboutItems[indexPath.row]
            var config = cell.defaultContentConfiguration()
            config.text = info.title
            config.secondaryText = info.detail
            // The tint reaches only about 4:1 on the light cell background; the link color clears 4.5:1.
            config.secondaryTextProperties.color = info.isLink ? ExampleControls.linkTextColor : .secondaryLabel
            config.image = UIImage(systemName: info.iconName)
            cell.contentConfiguration = config
            cell.accessoryType = info.isLink ? .disclosureIndicator : .none
            cell.selectionStyle = info.isLink ? .default : .none
            // Cells are reused, so both branches set the link traits explicitly.
            if info.isLink {
                cell.accessibilityTraits.insert(.link)
                cell.accessibilityHint = "Opens in the browser."
            } else {
                cell.accessibilityTraits.remove(.link)
                cell.accessibilityHint = nil
            }
            return cell
        }

        let item = exampleSections[indexPath.section].items[indexPath.row]
        var config = cell.defaultContentConfiguration()
        config.text = item.title
        config.secondaryText = item.subtitle
        config.image = UIImage(systemName: item.iconName)
        cell.contentConfiguration = config
        cell.accessoryType = .disclosureIndicator
        cell.selectionStyle = .default
        cell.accessibilityTraits.remove(.link)
        cell.accessibilityHint = nil
        return cell
    }

    // MARK: - Delegate

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)

        if indexPath.section == Self.aboutSectionIndex {
            guard aboutItems[indexPath.row].isLink, let url = Self.githubURL else { return }
            UIApplication.shared.open(url)
            return
        }

        open(exampleSections[indexPath.section].items[indexPath.row])
    }
}
