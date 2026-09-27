//
//  ChatViewController.swift
//  SophonExample
//
//  Multi-turn plain-text conversation through the cross-provider `LLMClient`:
//  role-tagged LLMMessage history in, model reply out via generateText. The
//  provider and model come from the shared picker; the history is
//  provider-neutral, so a switch mid-conversation just continues it. A menu of
//  test messages, each with a catch, sends the same probe to whatever is in use.
//

import SophonCore
import UIKit

final class ChatViewController: ExamplePageViewController {
    // MARK: - Properties

    private var contents: [LLMMessage] = []
    private var sendTask: Task<Void, Never>?
    /// True from send() until its task lands a reply or an error. A cancelled
    /// task never clears it: the newer send owns the state by then.
    private var isSending = false
    /// The remaining turns of a running test message; the next goes out when a
    /// reply lands. A typed message, an error, or Reset drops them.
    private var queuedMessages: [String] = []

    private lazy var modelPicker: ExampleModelPicker = {
        let picker = ExampleModelPicker(owner: self)
        picker.onChange = { [weak self] in self?.noteProviderChange() }
        return picker
    }()

    private lazy var transcriptTextView = makeResultTextView()

    private lazy var messageField: UITextField = {
        let field = UITextField()
        field.placeholder = "Message"
        field.borderStyle = .roundedRect
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.returnKeyType = .send
        field.text = "In one sentence, who are you?"
        field.addAction(UIAction { [weak self] _ in self?.sendFromField() }, for: .editingDidEndOnExit)
        return field
    }()

    private lazy var sendButton = makeActionButton("Send") { [weak self] in self?.sendFromField() }

    private lazy var templateButton: UIButton = {
        let button = makeMenuButton(accessibilityLabel: "Test messages", hint: "Opens canned messages, each with a catch.")
        button.configuration?.title = "Send a test message"
        button.menu = UIMenu(children: ExampleChatTemplate.all.map { template in
            UIAction(title: template.title, subtitle: template.catchNote) { [weak self] _ in self?.run(template) }
        })
        return button
    }()

    /// Lets Command-Return reach the page before the message field is focused.
    override var canBecomeFirstResponder: Bool { true }

    override var keyCommands: [UIKeyCommand]? {
        let send = UIKeyCommand(input: "\r", modifierFlags: .command, action: #selector(sendFromKeyboard))
        send.discoverabilityTitle = "Send"
        return [send]
    }

    // MARK: - Init

    deinit {
        sendTask?.cancel()
    }

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()

        addSectionHeader("Provider and Model")
        stackView.addArrangedSubview(modelPicker.button)

        addSectionHeader("Transcript")
        stackView.addArrangedSubview(transcriptTextView)

        addSectionHeader("Message")
        stackView.addArrangedSubview(messageField)
        let buttonRow = UIStackView(arrangedSubviews: [
            sendButton,
            makeSecondaryButton("Reset") { [weak self] in self?.reset() },
        ])
        buttonRow.spacing = 12
        buttonRow.distribution = .fillEqually
        stackView.addArrangedSubview(buttonRow)
        addFootnote(
            "Each turn appends a role-tagged LLMMessage (user or assistant) and resends the whole history, so the model sees the full conversation. "
                + "Switch provider or model above at any point; the history carries over."
        )

        addSectionHeader("Test Messages")
        stackView.addArrangedSubview(templateButton)
        addFootnote(
            "Each one carries a catch a model gets wrong when it pattern-matches instead of reading: a letter count, a negative constraint, an instruction hidden in the data, a two-turn recall. "
                + "The transcript notes what a careful reply looks like before the message goes out, so sending the same one after a provider or model switch compares them."
        )
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // Settings can change the selection while this page is off screen.
        modelPicker.reload()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        becomeFirstResponder()
    }

    // MARK: - Actions

    private func sendFromField() {
        let message = (messageField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else { return }
        // A typed message interrupts a running test message.
        queuedMessages = []
        if send(message) {
            messageField.text = nil
        }
    }

    @objc private func sendFromKeyboard() {
        sendFromField()
    }

    private func run(_ template: ExampleChatTemplate) {
        guard let first = template.messages.first else { return }
        guard ExampleProviders.selected.isAvailable else {
            appendSetupHint()
            return
        }
        cancelInFlightTurnIfAny()
        ExampleLog.info("Chat: sending the \"\(template.title)\" test message (\(template.messages.count) turns)")
        appendTranscript("(Test: \(template.title) · \(template.catchNote) · a careful reply: \(template.expected))")
        queuedMessages = Array(template.messages.dropFirst())
        send(first)
    }

    /// Appends the turn and asks the provider in use; false when it is not set up.
    @discardableResult
    private func send(_ message: String) -> Bool {
        let provider = ExampleProviders.selected
        guard provider.isAvailable else {
            queuedMessages = []
            appendSetupHint()
            return false
        }
        cancelInFlightTurnIfAny()
        isSending = true
        setBusy(true, on: sendButton)
        contents.append(LLMMessage(parts: [.text(message)], role: .user))
        appendTranscript("You: \(message)")
        // Capture the history by value, and hold self weakly across the await so
        // a popped screen deallocates (deinit cancels) instead of riding out the
        // request. A cancelled task must not touch state afterwards: Reset or a
        // newer send owns the transcript and button by then.
        let history = contents
        let modelID = provider.client.currentModelID
        let started = ContinuousClock.now
        ExampleLog.info("Chat: sending a \(history.count)-message history to \(provider.title) (\(modelID))")
        sendTask = Task { [weak self] in
            do {
                let reply = try await provider.client.generateText(
                    label: "exampleChat",
                    contents: history,
                    temperature: 0.3,
                    retryPolicy: nil
                )
                guard let self, !Task.isCancelled else { return }
                ExampleLog.info("Chat: \(provider.title) replied in \(ExampleLog.elapsed(since: started)), \(reply.count) characters")
                contents.append(LLMMessage(parts: [.text(reply)], role: .assistant))
                appendTranscript("\(provider.title): \(reply)")
                finishSend()
                sendQueuedMessageIfAny()
            } catch {
                guard let self, !Task.isCancelled else { return }
                ExampleLog.error("Chat: \(provider.title) (\(modelID)) failed: \(error.localizedDescription)")
                // Drop the failed turn so a retry does not double-send it.
                if !contents.isEmpty { contents.removeLast() }
                queuedMessages = []
                appendTranscript("Error (turn discarded): \(error.localizedDescription)")
                finishSend()
            }
        }
        return true
    }

    private func sendQueuedMessageIfAny() {
        guard !queuedMessages.isEmpty else { return }
        send(queuedMessages.removeFirst())
    }

    /// The in-flight turn's reply is never coming; drop the turn so the history
    /// keeps alternating user and assistant.
    private func cancelInFlightTurnIfAny() {
        guard isSending else { return }
        sendTask?.cancel()
        if !contents.isEmpty { contents.removeLast() }
        ExampleLog.info("Chat: cancelled the in-flight turn and dropped it from the history")
        appendTranscript("(Previous message cancelled and dropped from the history.)")
    }

    private func reset() {
        sendTask?.cancel()
        finishSend()
        contents = []
        queuedMessages = []
        transcriptTextView.text = ""
        ExampleLog.info("Chat: transcript reset")
    }

    // MARK: - UI Updates

    private func noteProviderChange() {
        // Nothing to carry over yet; the picker already shows the new choice.
        guard !contents.isEmpty else { return }
        let provider = ExampleProviders.selected
        appendTranscript("(Now talking to \(provider.title) · \(provider.client.currentModelID); the history carries over.)")
    }

    private func appendSetupHint() {
        let provider = ExampleProviders.selected
        appendTranscript("Set up \(provider.title) in Settings (API key and toggle), or pick another provider above.")
    }

    private func finishSend() {
        isSending = false
        setBusy(false, on: sendButton)
    }

    private func appendTranscript(_ line: String) {
        let existing = transcriptTextView.text ?? ""
        transcriptTextView.text = existing.isEmpty ? line : existing + "\n\n" + line
        let bottom = NSRange(location: (transcriptTextView.text as NSString).length, length: 0)
        transcriptTextView.scrollRangeToVisible(bottom)
    }
}
