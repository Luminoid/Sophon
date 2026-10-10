//
//  ChatViewController.swift
//  SophonExample
//
//  Multi-turn plain-text conversation through the cross-provider `LLMClient`:
//  a system message and the role-tagged LLMMessage history in, model reply out
//  via generateText. The provider and model come from the shared picker; the
//  history is provider-neutral, so a switch mid-conversation just continues
//  it. A menu of test messages, each with a catch, sends the same probe to
//  whatever is in use.
//

import SophonCore
import UIKit

final class ChatViewController: ExampleGenerationPageViewController {
    // MARK: - Constants

    /// The most user and assistant messages a request carries. Every turn
    /// resends the history, so without a cap a long chat makes each request
    /// larger than the last. Even, so the history keeps opening with a user turn.
    private static let maxHistoryMessages = 40
    /// The most lines the transcript keeps; the oldest drop off first.
    private static let maxTranscriptLines = 120
    /// Sent ahead of the history on every turn. Each client puts it where its
    /// provider expects one: Gemini's `system_instruction`, a system message
    /// on the OpenAI-compatible wires, Claude's `system` field.
    private static let systemInstruction = "You are a concise assistant in a demo app. Answer in plain text without Markdown, in as few words as the question allows."

    // MARK: - Properties

    private struct TranscriptLine {
        let text: String
        let isError: Bool
    }

    /// The user and assistant turns, oldest first. The system message is not
    /// part of it: it goes out ahead of whatever the history holds.
    private var contents: [LLMMessage] = []
    private var transcript: [TranscriptLine] = []
    private var sendTask: Task<Void, Never>?
    /// True from send() until its task lands a reply or an error, or until the turn is cancelled.
    private var isSending = false
    /// The remaining turns of a running test message; the next goes out when a
    /// reply lands. A typed message, an error, a provider or model switch, or
    /// Reset drops them.
    private var queuedMessages: [String] = []

    private lazy var messageField: UITextField = {
        let field = ExampleControls.makeTextField(placeholder: "Message")
        field.returnKeyType = .send
        field.text = "In one sentence, who are you?"
        // Return sends and leaves the keyboard up for the next message
        // (`.editingDidEndOnExit` would close it after every send).
        field.addAction(UIAction { [weak self] _ in self?.sendFromField() }, for: .primaryActionTriggered)
        return field
    }()

    private lazy var sendButton = ExampleControls.makeActionButton("Send") { [weak self] in self?.sendFromField() }

    private lazy var templateButton: UIButton = {
        let button = ExampleControls.makeMenuButton(accessibilityLabel: "Test messages", hint: "Opens canned messages, each with a catch.")
        button.configuration?.title = "Send a test message"
        button.menu = UIMenu(children: ExampleChatTemplate.all.map { template in
            UIAction(title: template.title, subtitle: template.catchNote) { [weak self] _ in self?.run(template) }
        })
        return button
    }()

    override var primaryActionTitle: String? { "Send" }
    override var resultAccessibilityLabel: String { "Transcript" }

    /// Command-R starts over, next to the page's Command-Return.
    override var keyCommands: [UIKeyCommand]? {
        let reset = UIKeyCommand(input: "r", modifierFlags: .command, action: #selector(resetFromKeyboard))
        reset.discoverabilityTitle = "Reset Chat"
        return (super.keyCommands ?? []) + [reset]
    }

    // MARK: - Init

    deinit {
        sendTask?.cancel()
    }

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()

        addModelPickerSection()

        addSectionHeader("Transcript")
        stackView.addArrangedSubview(resultTextView)

        addSectionHeader("Message")
        stackView.addArrangedSubview(messageField)
        stackView.addArrangedSubview(ExampleControls.makeButtonRow([
            sendButton,
            ExampleControls.makeSecondaryButton("Reset") { [weak self] in self?.reset() },
        ]))
        addFootnote(
            "Every request opens with a system message (\"\(Self.systemInstruction)\"), followed by the history: "
                + "each turn appends a role-tagged LLMMessage (user or assistant) and resends all of it, so the model sees the whole conversation. "
                + "The history keeps the last \(Self.maxHistoryMessages) messages and drops the oldest pair beyond that; the transcript keeps its last \(Self.maxTranscriptLines) lines. "
                + "Switch provider or model above at any point; the history carries over."
        )

        addSectionHeader("Test Messages")
        stackView.addArrangedSubview(templateButton)
        addFootnote(
            "Each one carries a catch a model gets wrong when it pattern-matches instead of reading: a letter count, a negative constraint, an instruction hidden in the data, a two-turn recall. "
                + "The transcript notes what a careful reply looks like before the message goes out, so sending the same one after a provider or model switch compares them."
        )
    }

    // MARK: - Actions

    override func performPrimaryAction() {
        sendFromField()
    }

    private func sendFromField() {
        let message = (messageField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        // Nothing goes out for an empty field or a provider that is not set
        // up, so a running test message keeps its remaining turns.
        guard !message.isEmpty, let provider = readyProvider() else { return }
        // A typed message interrupts a running test message.
        queuedMessages = []
        send(message, to: provider, isTyped: true)
        messageField.text = nil
    }

    private func run(_ template: ExampleChatTemplate) {
        guard let first = template.messages.first, let provider = readyProvider() else { return }
        cancelInFlightTurnIfAny()
        ExampleLog.info("Chat: sending the \"\(template.title)\" test message (\(template.messages.count) turns)")
        appendTranscript("(Test: \(template.title) · \(template.catchNote) · a careful reply: \(template.expected))")
        queuedMessages = Array(template.messages.dropFirst())
        send(first, to: provider)
    }

    /// Appends the turn and asks `provider`, which the caller has found ready.
    /// - Parameter isTyped: The message came from the field, which gets it back if the turn fails.
    private func send(_ message: String, to provider: ExampleProviderDescriptor, isTyped: Bool = false) {
        cancelInFlightTurnIfAny()
        isSending = true
        setBusy(true, on: sendButton)
        contents.append(LLMMessage(parts: [.text(message)], role: .user))
        trimHistory()
        appendTranscript("You: \(message)")
        // Capture the history by value, and hold self weakly across the await so
        // a popped screen deallocates (deinit cancels) instead of riding out the
        // request. A cancelled task must not touch state afterwards: Reset or a
        // newer send owns the transcript and button by then.
        let history = [LLMMessage(parts: [.text(Self.systemInstruction)], role: .system)] + contents
        let started = ContinuousClock.now
        ExampleLog.info("Chat: sending a \(contents.count)-message history to \(provider.title) (\(provider.client.currentModelID))")
        sendTask = Task { [weak self] in
            do {
                // The short form: the default temperature, and the retry policy the configuration names.
                let reply = try await provider.client.generateText(label: "exampleChat", contents: history)
                guard let self, !Task.isCancelled else { return }
                // The model ID is read after the call: a retired model falls back to another one within it.
                ExampleLog.info("Chat: \(provider.title) (\(provider.client.currentModelID)) replied in \(ExampleLog.elapsed(since: started)), \(reply.count) characters")
                contents.append(LLMMessage(parts: [.text(reply)], role: .assistant))
                finishSend()
                reloadModelPicker()
                appendTranscript("\(provider.title): \(reply)", announce: true)
                sendQueuedMessageIfAny()
            } catch {
                guard let self, !Task.isCancelled else { return }
                // Drop the failed turn so a retry does not double-send it.
                if !contents.isEmpty { contents.removeLast() }
                queuedMessages = []
                finishSend()
                reloadModelPicker()
                // A cancellation is the caller's doing, never a failure to show.
                guard !(error is CancellationError) else { return }
                ExampleLog.error("Chat: \(provider.title) (\(provider.client.currentModelID)) failed", error: error)
                appendTranscript("Error (turn discarded): \(describe(error, from: provider))", isError: true, announce: true)
                // The field gets a typed message back for another try, unless the next one is already in it.
                if isTyped, !messageField.hasText {
                    messageField.text = message
                }
            }
        }
    }

    private func sendQueuedMessageIfAny() {
        guard !queuedMessages.isEmpty else { return }
        guard let provider = readyProvider() else {
            queuedMessages = []
            return
        }
        send(queuedMessages.removeFirst(), to: provider)
    }

    /// The in-flight turn's reply is never coming; drop the turn so the history
    /// keeps alternating user and assistant. Safe to call twice in a row: the
    /// first call clears `isSending`, so the second finds nothing in flight
    /// and leaves the history alone.
    private func cancelInFlightTurnIfAny() {
        guard isSending else { return }
        sendTask?.cancel()
        sendTask = nil
        finishSend()
        if !contents.isEmpty { contents.removeLast() }
        ExampleLog.info("Chat: cancelled the in-flight turn and dropped it from the history")
        appendTranscript("(Previous message cancelled and dropped from the history.)")
    }

    @objc private func resetFromKeyboard() {
        reset()
    }

    private func reset() {
        sendTask?.cancel()
        sendTask = nil
        finishSend()
        contents = []
        queuedMessages = []
        transcript = []
        renderTranscript()
        ExampleLog.info("Chat: transcript reset")
    }

    // MARK: - UI Updates

    override func providerDidChange() {
        // The remaining turns of a test message would go to the new choice,
        // and a test that changes provider halfway compares nothing.
        if !queuedMessages.isEmpty {
            queuedMessages = []
            appendTranscript("(Test message stopped: the switch dropped its remaining turns.)")
        }
        // Nothing to carry over yet; the picker already shows the new choice.
        guard !contents.isEmpty else { return }
        let provider = ExampleProviders.selected
        appendTranscript("(Now talking to \(provider.title) · \(provider.client.currentModelID); the history carries over.)")
    }

    override func showSetupHint(_ hint: String) {
        appendTranscript(hint, announce: true)
    }

    private func finishSend() {
        isSending = false
        setBusy(false, on: sendButton)
    }

    /// Drops the oldest user and assistant pair for as long as the history is over its cap.
    private func trimHistory() {
        let before = contents.count
        while contents.count > Self.maxHistoryMessages {
            contents.removeFirst(2)
        }
        if contents.count < before {
            ExampleLog.info("Chat: dropped the oldest \(before - contents.count) messages from the history")
        }
    }

    private func appendTranscript(_ line: String, isError: Bool = false, announce: Bool = false) {
        transcript.append(TranscriptLine(text: line, isError: isError))
        if transcript.count > Self.maxTranscriptLines {
            transcript.removeFirst(transcript.count - Self.maxTranscriptLines)
        }
        renderTranscript()
        if announce {
            self.announce(line)
        }
    }

    /// The lines with a blank line between them, errors in the error color.
    private func renderTranscript() {
        let text = NSMutableAttributedString()
        for (index, line) in transcript.enumerated() {
            let color = line.isError ? ExampleControls.errorTextColor : UIColor.label
            text.append(NSAttributedString(string: (index == 0 ? "" : "\n\n") + line.text, attributes: [.font: ExampleControls.resultFont, .foregroundColor: color]))
        }
        resultTextView.attributedText = text
        resultTextView.scrollRangeToVisible(NSRange(location: text.length, length: 0))
    }
}
