//
//  ModelComparisonCell.swift
//  SophonExample
//

import SophonCore
import UIKit

/// The metric columns use the same margins and equal widths as their sort buttons.
final class ModelComparisonCell: UITableViewCell {
    private lazy var nameLabel = ExampleControls.makeHeaderLabel("")
    private lazy var subtitleLabel = ExampleControls.makeFootnoteLabel()
    private lazy var marker = UIImageView()
    private lazy var values = ComparisonQuery.Metric.allCases.map { _ in ExampleControls.makeBodyLabel() }
    private lazy var metrics = UIStackView(arrangedSubviews: values)

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        isAccessibilityElement = true
        marker.contentMode = .center
        marker.setContentHuggingPriority(.required, for: .horizontal)
        marker.setContentCompressionResistancePriority(.required, for: .horizontal)
        let title = UIStackView(arrangedSubviews: [nameLabel, marker])
        title.alignment = .center
        title.spacing = ExamplePageViewController.inlineSpacing
        let stack = UIStackView(arrangedSubviews: [title, subtitleLabel, metrics])
        stack.axis = .vertical
        stack.setCustomSpacing(ExamplePageViewController.inlineSpacing, after: subtitleLabel)
        contentView.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let margin = contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: margin.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: margin.trailingAnchor),
            stack.topAnchor.constraint(equalTo: margin.topAnchor),
            stack.bottomAnchor.constraint(equalTo: margin.bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(_ model: ComparisonModel, sort: ComparisonQuery.Metric, picked: Bool, hasSelection: Bool) {
        let info = model.info
        nameLabel.text = info.displayName
        marker.image = UIImage(systemName: picked ? "checkmark.circle.fill" : "circle")
        marker.tintColor = picked ? ExampleControls.linkTextColor : .secondaryLabel
        var details = [model.provider]
        if model.hasFreeTier { details.append("Free tier") }
        if model.acceptsImages { details.append("Images") }
        if model.isAddition { details.append("From feed") }
        if let date = info.pricing?.validThrough { details.append("Rates through \(ExampleModelOption.day(date))") }
        subtitleLabel.text = details.joined(separator: " · ")

        let stacked = traitCollection.preferredContentSizeCategory >= .extraExtraLarge
        metrics.axis = stacked ? .vertical : .horizontal
        metrics.distribution = stacked ? .fill : .fillEqually
        var spoken = [info.displayName] + details
        let size = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traitCollection).pointSize
        for (label, metric) in zip(values, ComparisonQuery.Metric.allCases) {
            let text: String
            if metric == .context {
                text = info.contextWindow?.formatted() ?? "Unknown"
            } else if let pricing = info.pricing {
                let amount = metric == .input ? pricing.inputPerMillion : pricing.outputPerMillion
                text = ExampleModelOption.price(amount, in: pricing.currency)
            } else {
                text = model.unlistedPrice
            }
            let titled = metric == .context ? "Context \(text)" : "\(metric.rawValue) per 1M \(text)"
            label.text = stacked ? titled : text
            label.textAlignment = stacked ? .natural : .center
            label.textColor = metric == sort ? ExampleControls.linkTextColor : .label
            label.font = .monospacedDigitSystemFont(ofSize: size, weight: metric == sort ? .semibold : .regular)
            spoken.append(titled)
        }
        accessibilityLabel = spoken.joined(separator: ", ")
        accessibilityTraits = picked ? [.button, .selected] : .button
        if picked {
            accessibilityHint = "Deselects this model."
        } else {
            accessibilityHint = hasSelection ? "Compares with the selected model." : "Selects the first model to compare."
        }
    }
}
