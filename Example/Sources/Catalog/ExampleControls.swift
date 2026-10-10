//
//  ExampleControls.swift
//  SophonExample
//
//  Small factories for the controls the demo pages and their section views
//  share, so a button or a field looks and behaves the same wherever it sits.
//

import UIKit

@MainActor
enum ExampleControls {
    // MARK: - Constants

    /// The smallest touch target the Human Interface Guidelines allow, in points.
    static let minimumTargetSize: CGFloat = 44

    /// Text color for an error. `.systemRed` reaches about 3.2:1 on the result
    /// background in light mode, short of the 4.5:1 that small text needs, so
    /// each appearance gets a red that clears 6:1 on both page backgrounds.
    static let errorTextColor = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 1, green: 0.54, blue: 0.5, alpha: 1)
            : UIColor(red: 0.7, green: 0.11, blue: 0.11, alpha: 1)
    }

    /// Text color for a link. The system tint reaches about 4:1 on white in
    /// light mode, short of 4.5:1, so each appearance gets a blue that clears
    /// 5:1 on the light page, cell, and grouped backgrounds and 7:1 on the
    /// dark ones.
    static let linkTextColor = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.4, green: 0.7, blue: 1, alpha: 1)
            : UIColor(red: 0, green: 0.4, blue: 0.8, alpha: 1)
    }

    static let cornerRadius: CGFloat = 8
    private static let textInset: CGFloat = 8
    private static let inlineImagePadding: CGFloat = 4
    private static let menuImagePadding: CGFloat = 8
    private static let inputHeight: CGFloat = 140
    private static let resultHeight: CGFloat = 220
    private static let resultFontSize: CGFloat = 13

    /// The monospaced font of a result view, for a page that styles its lines itself.
    static var resultFont: UIFont {
        UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .monospacedSystemFont(ofSize: resultFontSize, weight: .regular))
    }

    // MARK: - Buttons

    static func makeActionButton(_ title: String, action: @escaping () -> Void) -> UIButton {
        var config = UIButton.Configuration.filled()
        config.title = title
        config.cornerStyle = .medium
        config.buttonSize = .large
        return makeButton(config, action: action)
    }

    static func makeSecondaryButton(_ title: String, action: @escaping () -> Void) -> UIButton {
        var config = UIButton.Configuration.gray()
        config.title = title
        config.cornerStyle = .medium
        config.buttonSize = .large
        return makeButton(config, action: action)
    }

    /// A compact icon-and-title button for a row shared with a label; it hugs
    /// its content so the label takes the rest of the row. The medium size is
    /// shorter than a touch target, so the height has a floor.
    static func makeInlineButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> UIButton {
        var config = UIButton.Configuration.gray()
        config.title = title
        config.image = UIImage(systemName: systemImage)
        config.imagePadding = inlineImagePadding
        config.cornerStyle = .medium
        config.buttonSize = .medium
        config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(textStyle: .footnote)
        let button = makeButton(config, action: action)
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: minimumTargetSize).isActive = true
        return button
    }

    /// A plain button that opens `url` in the browser, aligned with the text around it.
    static func makeLinkButton(_ title: String, url: URL) -> UIButton {
        var config = UIButton.Configuration.plain()
        config.title = title
        config.image = UIImage(systemName: "arrow.up.right.square")
        config.imagePlacement = .trailing
        config.imagePadding = inlineImagePadding
        config.contentInsets.leading = 0
        config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(textStyle: .footnote)
        let button = makeButton(config) { UIApplication.shared.open(url) }
        // UIKit resolves the configuration again on every state and appearance
        // change, so the link color goes in on each pass, not once here.
        button.configurationUpdateHandler = { button in
            button.configuration?.baseForegroundColor = linkTextColor
        }
        button.contentHorizontalAlignment = .leading
        button.accessibilityTraits = .link
        button.accessibilityHint = "Opens in the browser."
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: minimumTargetSize).isActive = true
        return button
    }

    /// A pull-down: the menu is the primary action, a chevron marks it, and
    /// VoiceOver gets a label and hint (callers keep the value current).
    static func makeMenuButton(accessibilityLabel: String, hint: String) -> UIButton {
        var config = UIButton.Configuration.gray()
        config.cornerStyle = .medium
        config.buttonSize = .large
        config.image = UIImage(systemName: "chevron.up.chevron.down")
        config.imagePlacement = .trailing
        config.imagePadding = menuImagePadding
        config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(textStyle: .footnote)
        let button = UIButton(configuration: config)
        button.showsMenuAsPrimaryAction = true
        button.isPointerInteractionEnabled = true
        button.accessibilityLabel = accessibilityLabel
        button.accessibilityHint = hint
        return button
    }

    /// Buttons of equal width side by side.
    static func makeButtonRow(_ buttons: [UIButton]) -> UIStackView {
        let row = UIStackView(arrangedSubviews: buttons)
        row.spacing = ExamplePageViewController.itemSpacing
        row.distribution = .fillEqually
        return row
    }

    /// Every button answers a pointer hover, for iPad with a trackpad or mouse.
    private static func makeButton(_ configuration: UIButton.Configuration, action: @escaping () -> Void) -> UIButton {
        let button = UIButton(configuration: configuration, primaryAction: UIAction { _ in action() })
        button.isPointerInteractionEnabled = true
        return button
    }

    // MARK: - Labels

    /// A section title. VoiceOver's headings rotor jumps between them.
    static func makeHeaderLabel(_ text: String) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .preferredFont(forTextStyle: .headline)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .label
        label.numberOfLines = 0
        label.accessibilityTraits = .header
        return label
    }

    static func makeFootnoteLabel(_ text: String? = nil) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .preferredFont(forTextStyle: .footnote)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .secondaryLabel
        label.numberOfLines = 0
        return label
    }

    static func makeBodyLabel(_ text: String? = nil) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .preferredFont(forTextStyle: .body)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        return label
    }

    // MARK: - Text Input

    /// A rounded single-line field, at least a touch target tall.
    static func makeTextField(placeholder: String) -> UITextField {
        let field = UITextField()
        field.placeholder = placeholder
        field.borderStyle = .roundedRect
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.heightAnchor.constraint(greaterThanOrEqualToConstant: minimumTargetSize).isActive = true
        return field
    }

    /// An editable multi-line field. A text view has no visible label of its
    /// own, so VoiceOver gets `label` as its name.
    static func makeInputTextView(text: String, label: String) -> UITextView {
        let textView = UITextView()
        textView.text = text
        textView.accessibilityLabel = label
        textView.font = .preferredFont(forTextStyle: .body)
        textView.adjustsFontForContentSizeCategory = true
        textView.layer.borderColor = UIColor.separator.resolvedColor(with: textView.traitCollection).cgColor
        textView.layer.borderWidth = 1
        textView.layer.cornerRadius = cornerRadius
        textView.textContainerInset = UIEdgeInsets(top: textInset, left: textInset, bottom: textInset, right: textInset)
        pinScaledHeight(inputHeight, of: textView)
        // A CGColor never adapts on its own; re-resolve it when light and dark flip.
        _ = textView.registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (textView: UITextView, _: UITraitCollection) in
            textView.layer.borderColor = UIColor.separator.resolvedColor(with: textView.traitCollection).cgColor
        }
        return textView
    }

    /// A read-only monospaced view for what a page produced; `label` names it for VoiceOver.
    static func makeResultTextView(label: String) -> UITextView {
        let textView = UITextView()
        textView.isEditable = false
        textView.accessibilityLabel = label
        textView.font = resultFont
        textView.adjustsFontForContentSizeCategory = true
        textView.backgroundColor = .secondarySystemBackground
        textView.layer.cornerRadius = cornerRadius
        textView.textContainerInset = UIEdgeInsets(top: textInset, left: textInset, bottom: textInset, right: textInset)
        pinScaledHeight(resultHeight, of: textView)
        return textView
    }

    /// A height that follows the text size: scaled when the view is made, and
    /// again whenever the user changes the size while the view is alive.
    private static func pinScaledHeight(_ height: CGFloat, of textView: UITextView) {
        let constraint = textView.heightAnchor.constraint(equalToConstant: UIFontMetrics.default.scaledValue(for: height))
        constraint.isActive = true
        _ = textView.registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (textView: UITextView, _: UITraitCollection) in
            constraint.constant = UIFontMetrics.default.scaledValue(for: height, compatibleWith: textView.traitCollection)
        }
    }
}
