//
//  ModelComparisonDetailViewController.swift
//  SophonExample
//

import SophonCore
import UIKit

/// Two catalog entries as they were when the user opened the comparison.
final class ModelComparisonDetailViewController: UIViewController {
    private typealias Layout = ExamplePageViewController

    private let models: [ComparisonModel]
    private let page = UIStackView()
    private let content = UIStackView()
    private var stacked: Bool { traitCollection.preferredContentSizeCategory.isAccessibilityCategory }

    init(first: ComparisonModel, second: ComparisonModel) {
        models = [first, second]
        super.init(nibName: nil, bundle: nil)
        title = "Model Comparison"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Layout

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        page.axis = .vertical
        page.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(page)

        let scroll = UIScrollView()
        page.addArrangedSubview(scroll)
        scroll.addSubview(content)
        content.axis = .vertical
        content.spacing = Layout.itemSpacing
        content.translatesAutoresizingMaskIntoConstraints = false
        let guide = scroll.contentLayoutGuide
        NSLayoutConstraint.activate([
            page.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            page.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            page.leadingAnchor.constraint(equalTo: view.readableContentGuide.leadingAnchor),
            page.trailingAnchor.constraint(equalTo: view.readableContentGuide.trailingAnchor),
            content.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            content.topAnchor.constraint(equalTo: guide.topAnchor, constant: Layout.itemSpacing),
            content.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
            content.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -Layout.sectionSpacing),
        ])
        populate()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (controller: Self, previous: UITraitCollection) in
            if controller.stacked != previous.preferredContentSizeCategory.isAccessibilityCategory {
                controller.populate()
            }
        }
    }

    private func populate() {
        // Keep the column headings above the scroll view. At accessibility
        // sizes each value gets the full width and its own model name.
        if page.arrangedSubviews.count > 1 { page.arrangedSubviews.first?.removeFromSuperview() }
        content.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if !stacked {
            let headings = columns { model in
                let name = ExampleControls.makeHeaderLabel(model.info.displayName)
                let provider = ExampleControls.makeFootnoteLabel(model.provider)
                name.textAlignment = .center
                provider.textAlignment = .center
                return self.vertical([provider, name])
            }
            inset(headings)
            page.insertArrangedSubview(headings, at: 0)
        }

        content.addArrangedSubview(card([
            row("Context window in tokens") { $0.info.contextWindow?.formatted() },
            row("Image input") { $0.info.supportsImageInput ? "Yes" : "No" },
            row("Adjustable temperature") { $0.info.supportsTemperature ? "Yes" : "No" },
        ]))
        content.addArrangedSubview(prices())
        var details = [row("Model ID", identifier: true) { $0.info.modelID }]
        if models.contains(where: { $0.info.releaseDate != nil }) {
            details.append(row("Released") { $0.info.releaseDate.map(ExampleModelOption.day) })
        }
        if models.contains(where: { $0.verifiedOn != nil }) {
            details.append(row("Catalog verified") { $0.verifiedOn.map(ExampleModelOption.day) })
        }
        content.addArrangedSubview(card(details))
        if models.contains(where: \.isAddition) {
            content.addArrangedSubview(ExampleControls.makeFootnoteLabel("The GitHub catalog supplies names and IDs only. Check prices and capabilities with the provider for new models."))
        }
    }

    // MARK: - Prices

    private func prices() -> UIStackView {
        func rate(_ title: String, _ key: KeyPath<LLMModelPricing, Double>) -> UIView {
            row(title, note: { model in
                let other = model.id == self.models[0].id ? self.models[1] : self.models[0]
                guard let currency = model.info.pricing?.currency,
                      let difference = model.savingsPerMillion(comparedTo: other, rate: key) else { return nil }
                return "\(ExampleModelOption.price(difference, in: currency)) less"
            }, value: { model in
                guard let price = model.info.pricing else { return model.unlistedPrice }
                return ExampleModelOption.price(price[keyPath: key], in: price.currency)
            })
        }

        var rows: [UIView] = []
        if models.contains(where: { $0.info.pricing != nil }) {
            rows.append(rate("Input per 1M tokens", \.inputPerMillion))
            rows.append(rate("Output per 1M tokens", \.outputPerMillion))
            rows.append(row("Price list") { model in
                guard let price = model.info.pricing else { return model.unlistedPrice }
                let validity = price.validThrough.map { "Through \(ExampleModelOption.day($0))" }
                return [price.currency.rawValue, model.priceSource, validity].compactMap(\.self).joined(separator: " · ")
            })
        } else {
            rows.append(row("List price") { $0.unlistedPrice })
        }
        rows.append(row("Permanent free tier") { $0.hasFreeTier ? "Yes" : "No" })
        return card(rows)
    }

    // MARK: - Rows

    private func row(_ title: String, identifier: Bool = false, note: (ComparisonModel) -> String? = { _ in nil }, value: (ComparisonModel) -> String?) -> UIView {
        let heading = stacked ? ExampleControls.makeHeaderLabel(title) : ExampleControls.makeFootnoteLabel(title)
        if !stacked { heading.textAlignment = .center }
        let values = columns { model in
            // A feed-only model's capability flags are client defaults.
            let text = model.isAddition && !identifier ? "Unknown" : value(model) ?? "Not listed"
            let label = ExampleControls.makeBodyLabel(text)
            if identifier { label.font = ExampleControls.resultFont }
            let name = "\(model.info.displayName) · \(model.provider)"
            label.accessibilityLabel = "\(name), \(title)"
            label.accessibilityValue = text
            var parts: [UIView] = []
            if self.stacked {
                let caption = ExampleControls.makeFootnoteLabel(name)
                caption.isAccessibilityElement = false
                parts.append(caption)
            } else {
                label.textAlignment = .center
            }
            parts.append(label)
            if let note = note(model) {
                let difference = ExampleControls.makeFootnoteLabel(note)
                difference.textColor = ExampleControls.linkTextColor
                difference.textAlignment = label.textAlignment
                difference.isAccessibilityElement = false
                label.accessibilityValue = "\(text), \(note)"
                parts.append(difference)
            }
            return parts.count == 1 ? label : self.vertical(parts)
        }
        return vertical([heading, values])
    }

    private func columns(_ makeView: (ComparisonModel) -> UIView) -> UIStackView {
        let stack = UIStackView(arrangedSubviews: models.map(makeView))
        stack.spacing = Layout.itemSpacing
        if stacked {
            stack.axis = .vertical
        } else {
            stack.distribution = .fillEqually
            stack.alignment = .top
        }
        return stack
    }

    private func vertical(_ views: [UIView]) -> UIStackView {
        let stack = UIStackView(arrangedSubviews: views)
        stack.axis = .vertical
        stack.spacing = Layout.inlineSpacing
        return stack
    }

    private func card(_ rows: [UIView]) -> UIStackView {
        let group = vertical(rows)
        group.spacing = Layout.itemSpacing
        group.backgroundColor = .secondarySystemGroupedBackground
        group.layer.cornerRadius = ExampleControls.cornerRadius
        inset(group)
        return group
    }

    private func inset(_ stack: UIStackView) {
        let padding = Layout.itemSpacing
        stack.isLayoutMarginsRelativeArrangement = true
        stack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: padding, leading: padding, bottom: padding, trailing: padding)
    }
}
