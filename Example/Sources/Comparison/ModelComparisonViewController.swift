//
//  ModelComparisonViewController.swift
//  SophonExample
//

import UIKit

final class ModelComparisonViewController: UIViewController {
    private var models: [ComparisonModel] = []
    private var sections: [ComparisonQuery.Section] = []
    private var query = ComparisonQuery()
    private var revision: Int?
    private var picked: ComparisonModel?
    private var stacked: Bool { traitCollection.preferredContentSizeCategory >= .extraExtraLarge }

    private lazy var search: UISearchTextField = {
        let field = UISearchTextField()
        field.placeholder = "Model, provider or ID"
        field.accessibilityLabel = "Search models"
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        field.returnKeyType = .done
        field.clearButtonMode = .always
        field.addTarget(self, action: #selector(searchChanged), for: .editingChanged)
        field.addTarget(self, action: #selector(finishSearch), for: .editingDidEndOnExit)
        return field
    }()

    private lazy var summary = ExampleControls.makeFootnoteLabel()
    private lazy var filterItem = UIBarButtonItem()
    private lazy var sortMenu = ExampleControls.makeMenuButton(accessibilityLabel: "Sort models", hint: "Choose a column or change the direction.")
    private lazy var sortButtons = ComparisonQuery.Metric.allCases.map { metric in
        let button = UIButton(configuration: .plain(), primaryAction: UIAction { [weak self] _ in
            self?.query.sort(by: metric)
            self?.reload()
        })
        button.accessibilityLabel = "Sort by \(metric.rawValue.lowercased())"
        button.isPointerInteractionEnabled = true
        return button
    }

    private lazy var table: UITableView = {
        let table = UITableView(frame: .zero, style: .plain)
        table.cellLayoutMarginsFollowReadableWidth = true
        table.dataSource = self
        table.delegate = self
        table.keyboardDismissMode = .onDrag
        table.register(ModelComparisonCell.self, forCellReuseIdentifier: "model")
        return table
    }()

    private lazy var emptyButton: UIButton = {
        var config = UIButton.Configuration.plain()
        config.title = "No matching models"
        config.subtitle = "Clear search and filters"
        config.titleAlignment = .center
        config.baseForegroundColor = ExampleControls.linkTextColor
        return UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
            self?.search.text = nil
            self?.query.search = ""
            self?.clearFilters()
        })
    }()

    private lazy var selectionButton = UIButton(configuration: .plain(), primaryAction: UIAction { [weak self] _ in
        self?.select(nil)
    })

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        navigationItem.rightBarButtonItem = filterItem
        navigationItem.backButtonDisplayMode = .minimal
        filterItem.accessibilityLabel = "Filter models"
        summary.textAlignment = .center
        let sortRow = UIStackView(arrangedSubviews: sortButtons + [sortMenu])
        sortRow.distribution = .fillEqually
        let header = UIStackView(arrangedSubviews: [search, summary, sortRow])
        header.axis = .vertical
        header.spacing = ExamplePageViewController.inlineSpacing
        for item in [header, table, selectionButton] {
            item.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(item)
        }
        let width = view.readableContentGuide
        let target = ExampleControls.minimumTargetSize
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: ExamplePageViewController.inlineSpacing),
            header.leadingAnchor.constraint(equalTo: width.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: width.trailingAnchor),
            search.heightAnchor.constraint(greaterThanOrEqualToConstant: target),
            sortRow.heightAnchor.constraint(greaterThanOrEqualToConstant: target),
            table.topAnchor.constraint(equalTo: header.bottomAnchor),
            table.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            table.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            table.bottomAnchor.constraint(equalTo: selectionButton.topAnchor),
            selectionButton.leadingAnchor.constraint(equalTo: width.leadingAnchor),
            selectionButton.trailingAnchor.constraint(equalTo: width.trailingAnchor),
            selectionButton.heightAnchor.constraint(greaterThanOrEqualToConstant: target),
            selectionButton.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
        ])
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (page: Self, _: UITraitCollection) in
            page.reload(scrollToTop: false)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(loadCatalog), name: ExampleProviders.didChangeNotification, object: nil)
        loadCatalog()
    }

    // MARK: - Actions

    @objc private func loadCatalog() {
        let snapshot = ExampleProviders.catalog
        guard models.isEmpty || revision != snapshot?.revision else { return }
        revision = snapshot?.revision
        models = ComparisonModel.catalog(from: snapshot)
        picked = models.first { $0.id == picked?.id }
        updateFilters()
        reload()
    }

    @objc private func searchChanged() {
        query.search = search.text ?? ""
        reload()
    }

    @objc private func finishSearch() {
        search.resignFirstResponder()
    }

    private func clearFilters() {
        query.provider = nil
        query.freeOnly = false
        query.imagesOnly = false
        updateFilters()
        reload()
    }

    private func updateFilters() {
        func option(_ title: String, selected: Bool, change: @escaping (inout ComparisonQuery) -> Void) -> UIAction {
            UIAction(title: title, state: selected ? .on : .off) { [weak self] _ in
                guard let self else { return }
                change(&query)
                updateFilters()
                reload()
            }
        }
        let providers = Set(models.map(\.provider)).sorted().map { provider in
            option(provider, selected: query.provider == provider) { $0.provider = provider }
        }
        let all = option("All providers", selected: query.provider == nil) { $0.provider = nil }
        var items: [UIMenuElement] = [
            UIMenu(title: query.provider ?? "Provider", children: [all] + providers),
            option("Free tier", selected: query.freeOnly) { $0.freeOnly.toggle() },
            option("Image input", selected: query.imagesOnly) { $0.imagesOnly.toggle() },
        ]
        if query.isFiltered {
            items.append(UIAction(title: "Clear filters") { [weak self] _ in self?.clearFilters() })
        }
        filterItem.image = UIImage(systemName: query.isFiltered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
        filterItem.menu = UIMenu(children: items)
    }

    // MARK: - UI Updates

    private func select(_ model: ComparisonModel?) {
        picked = model
        updateSelection()
        table.reloadData()
        if UIAccessibility.isVoiceOverRunning {
            UIAccessibility.post(notification: .announcement, argument: model.map { "\($0.info.displayName) selected. Choose another model." } ?? "Selection cleared.")
        }
    }

    private func updateSelection() {
        var config: UIButton.Configuration = picked == nil ? .plain() : .tinted()
        config.title = picked?.info.displayName ?? (stacked ? "Pick two models" : "Choose two models to compare")
        config.titleLineBreakMode = .byTruncatingTail
        config.image = picked == nil ? nil : UIImage(systemName: "xmark.circle.fill")
        config.imagePlacement = .trailing
        config.imagePadding = ExamplePageViewController.inlineSpacing
        config.baseForegroundColor = picked == nil ? .secondaryLabel : ExampleControls.linkTextColor
        selectionButton.configuration = config
        selectionButton.isUserInteractionEnabled = picked != nil
        selectionButton.accessibilityTraits = picked == nil ? .staticText : .button
        selectionButton.accessibilityLabel = picked.map { "Selected \($0.info.displayName), \($0.provider)" } ?? config.title
        selectionButton.accessibilityHint = picked == nil ? nil : "Clears the selection."
    }

    private func reload(scrollToTop: Bool = true) {
        sections = query.sections(in: models)
        let count = sections.reduce(0) { $0 + $1.models.count }
        let filters = [query.provider, query.freeOnly ? "Free tier" : nil, query.imagesOnly ? "Images" : nil].compactMap(\.self)
        let countText = count == 1 ? "1 model" : "\(count) models"
        summary.text = stacked ? countText : ([countText] + filters + ["List prices per 1M tokens"]).joined(separator: " · ")
        filterItem.accessibilityValue = filters.isEmpty ? "All models" : filters.joined(separator: ", ")
        updateSortControls()
        updateSelection()
        table.backgroundView = sections.isEmpty ? emptyButton : nil
        table.reloadData()
        if scrollToTop { table.contentOffset = .zero }
    }

    private func updateSortControls() {
        sortMenu.isHidden = !stacked
        sortButtons.forEach { $0.isHidden = stacked }
        if stacked {
            let direction = query.ascending ? "Ascending" : "Descending"
            sortMenu.configuration?.title = "\(query.metric.rawValue) \(query.ascending ? "↑" : "↓")"
            sortMenu.accessibilityValue = "\(query.metric.rawValue), \(direction)"
            let columns = ComparisonQuery.Metric.allCases.map { metric in
                UIAction(title: metric.rawValue, state: metric == query.metric ? .on : .off) { [weak self] _ in
                    guard let self, query.metric != metric else { return }
                    query.sort(by: metric)
                    reload()
                }
            }
            let reverse = UIAction(title: query.ascending ? "Sort descending" : "Sort ascending") { [weak self] _ in
                self?.query.ascending.toggle()
                self?.reload()
            }
            sortMenu.menu = UIMenu(children: columns + [reverse])
            return
        }
        for (button, metric) in zip(sortButtons, ComparisonQuery.Metric.allCases) {
            let active = query.metric == metric
            var config: UIButton.Configuration = active ? .tinted() : .plain()
            config.title = metric.rawValue
            config.image = active ? UIImage(systemName: query.ascending ? "arrow.up" : "arrow.down") : nil
            config.imagePlacement = .trailing
            config.imagePadding = ExamplePageViewController.inlineSpacing
            config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(textStyle: .footnote)
            config.baseForegroundColor = active ? ExampleControls.linkTextColor : .label
            config.cornerStyle = .medium
            config.contentInsets = .zero
            button.configuration = config
            button.accessibilityValue = active ? (query.ascending ? "Ascending" : "Descending") : nil
        }
    }
}

// MARK: - Table View

extension ModelComparisonViewController: UITableViewDataSource, UITableViewDelegate {
    func numberOfSections(in tableView: UITableView) -> Int {
        sections.count
    }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        guard query.metric != .context else { return nil }
        return sections[section].currency?.rawValue ?? "No fixed list price"
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        sections[section].models.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let cell = tableView.dequeueReusableCell(withIdentifier: "model", for: indexPath) as? ModelComparisonCell else {
            preconditionFailure("Expected a model comparison cell")
        }
        let model = sections[indexPath.section].models[indexPath.row]
        cell.configure(model, sort: query.metric, picked: picked?.id == model.id, hasSelection: picked != nil)
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        finishSearch()
        let model = sections[indexPath.section].models[indexPath.row]
        if let picked, picked.id != model.id {
            navigationController?.pushViewController(ModelComparisonDetailViewController(first: picked, second: model), animated: true)
        } else {
            select(picked == nil ? model : nil)
        }
    }
}
