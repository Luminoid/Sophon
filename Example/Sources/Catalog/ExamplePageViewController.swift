//
//  ExamplePageViewController.swift
//  SophonExample
//
//  Base class for example pages: a vertical stack inside a scroll view, the
//  spacing every page shares, a result view with one way to fill it, and the
//  Command-Return shortcut for a page's main action, kept reachable by taking
//  first responder back whenever the keyboard goes away. The controls
//  themselves come from ExampleControls.
//

import UIKit

// Subclassed by the demo pages (SwiftFormat's per-file preferFinalClasses can't see them).
// swiftformat:disable:next preferFinalClasses
class ExamplePageViewController: UIViewController {
    // MARK: - Constants

    /// Between the views of a section, and between the buttons of a row.
    static let itemSpacing: CGFloat = 12
    /// Above a section header.
    static let sectionSpacing: CGFloat = 24
    /// Between a label and the compact buttons that share its row.
    static let inlineSpacing: CGFloat = 8
    private static let contentPadding: CGFloat = 16
    /// Readable line length on iPad; phones never reach it.
    private static let maxContentWidth: CGFloat = 700
    /// Content priorities go up to 1000, so 999 is the highest value that
    /// still yields to a required constraint.
    private static let fillPriority = UILayoutPriority(999)

    // MARK: - Properties

    private lazy var scrollView: UIScrollView = {
        let scrollView = UIScrollView()
        scrollView.keyboardDismissMode = .onDrag
        scrollView.alwaysBounceVertical = true
        return scrollView
    }()

    let stackView: UIStackView = {
        let stackView = UIStackView()
        stackView.axis = .vertical
        stackView.spacing = ExamplePageViewController.itemSpacing
        return stackView
    }()

    /// Where a page shows what it produced; the page adds it to the stack
    /// where it belongs and fills it through `showResult`.
    private(set) lazy var resultTextView = ExampleControls.makeResultTextView(label: resultAccessibilityLabel)

    /// What VoiceOver calls the result view; pages name it after the section it sits in.
    var resultAccessibilityLabel: String { "Result" }

    /// Between `viewDidAppear` and `viewWillDisappear`: the stretch in which
    /// the page takes first responder back after the keyboard leaves.
    private var isOnScreen = false

    /// The page's main action as the keyboard shortcut overlay names it.
    /// Command-Return runs `performPrimaryAction()`; nil for a page without one.
    var primaryActionTitle: String? { nil }

    /// Lets Command-Return reach the page before a field is focused.
    override var canBecomeFirstResponder: Bool { primaryActionTitle != nil }

    override var keyCommands: [UIKeyCommand]? {
        guard let primaryActionTitle else { return nil }
        let command = UIKeyCommand(input: "\r", modifierFlags: .command, action: #selector(performPrimaryAction))
        command.discoverabilityTitle = primaryActionTitle
        return [command]
    }

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        // The guide sits at the view's bottom edge while the keyboard is hidden, so
        // the scroll view still runs under the home indicator (the content inset
        // adjustment keeps the content clear of it) and rises with the keyboard.
        view.keyboardLayoutGuide.usesBottomSafeArea = false
        // A pushed page's key commands are found only through the responder chain,
        // and a keyboard dropped by a scroll or by Return leaves no first responder.
        // A selector-based observer unregisters itself when the page goes away.
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardDidHide), name: UIResponder.keyboardDidHideNotification, object: nil)

        view.addSubview(scrollView)
        scrollView.addSubview(stackView)
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        stackView.translatesAutoresizingMaskIntoConstraints = false
        // Fill the frame width on phones; on iPad the required cap wins and the
        // inequalities keep the content guide at least as wide as the stack plus padding.
        // The fill must outrank every content-size constraint below required: for a
        // multi-line label that shares a horizontal stack with views whose hugging is
        // required, UIKit adds a text-width constraint at priority 950, and a fill
        // below that lets the row's content decide the width of the whole page.
        let fillWidth = stackView.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -2 * Self.contentPadding)
        fillWidth.priority = Self.fillPriority
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            scrollView.contentLayoutGuide.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
            stackView.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: Self.contentPadding),
            stackView.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -Self.contentPadding),
            stackView.leadingAnchor.constraint(greaterThanOrEqualTo: scrollView.contentLayoutGuide.leadingAnchor, constant: Self.contentPadding),
            stackView.trailingAnchor.constraint(lessThanOrEqualTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -Self.contentPadding),
            stackView.centerXAnchor.constraint(equalTo: scrollView.contentLayoutGuide.centerXAnchor),
            stackView.widthAnchor.constraint(lessThanOrEqualToConstant: Self.maxContentWidth),
            fillWidth,
        ])
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        isOnScreen = true
        if canBecomeFirstResponder {
            becomeFirstResponder()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isOnScreen = false
        // Drop the keyboard before a push or pop; left up, UIKit snapshots it for the transition.
        view.endEditing(true)
        // A page under a pushed one would otherwise keep answering Command-Return.
        resignFirstResponder()
    }

    // MARK: - Setup

    func addSectionHeader(_ text: String) {
        if let last = stackView.arrangedSubviews.last {
            stackView.setCustomSpacing(Self.sectionSpacing, after: last)
        }
        stackView.addArrangedSubview(ExampleControls.makeHeaderLabel(text))
    }

    func addFootnote(_ text: String) {
        stackView.addArrangedSubview(ExampleControls.makeFootnoteLabel(text))
    }

    // MARK: - Actions

    /// What Command-Return runs. Pages with a `primaryActionTitle` override it.
    @objc func performPrimaryAction() {}

    /// Drops the keyboard and takes first responder back, so the page's key
    /// commands keep answering: with the field resigned and nothing else
    /// focused, Command-Return would reach no one.
    func dismissKeyboard() {
        view.endEditing(true)
        if canBecomeFirstResponder {
            becomeFirstResponder()
        }
    }

    /// A drag on the page (`.onDrag`) or Return in a field dropped the
    /// keyboard. Only the page on screen in the key window reclaims, and not
    /// while a presented controller (an alert with a field) still owns the
    /// input or a field of the page is still focused (attaching a hardware
    /// keyboard hides the software one and leaves the field editing).
    @objc private func keyboardDidHide() {
        guard isOnScreen, canBecomeFirstResponder, !isFirstResponder, view.window?.isKeyWindow == true,
              presentedViewController?.isBeingDismissed ?? true, !Self.containsFirstResponder(view) else { return }
        becomeFirstResponder()
    }

    // MARK: - UI Updates

    /// Fills the result view and tells VoiceOver, which otherwise gives no
    /// sign that the wait is over. An error takes the error color.
    /// - Parameter announcement: What VoiceOver says when the text itself is too long to read out.
    func showResult(_ text: String, isError: Bool = false, announcement: String? = nil) {
        resultTextView.text = text
        resultTextView.textColor = isError ? ExampleControls.errorTextColor : .label
        announce(announcement ?? text)
    }

    func announce(_ text: String) {
        UIAccessibility.post(notification: .announcement, argument: text)
    }

    /// Spinner and enabled state move together, so a page never shows a spinner on a tappable button.
    func setBusy(_ busy: Bool, on button: UIButton) {
        button.configuration?.showsActivityIndicator = busy
        button.isEnabled = !busy
    }

    // MARK: - Helpers

    /// Whether `view` or one of its descendants is first responder; a page holds a few dozen views.
    private static func containsFirstResponder(_ view: UIView) -> Bool {
        view.isFirstResponder || view.subviews.contains { containsFirstResponder($0) }
    }
}
