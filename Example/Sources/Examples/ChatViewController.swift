//
//  ChatViewController.swift
//  SophonExample
//
//  Multi-turn plain-text conversation through the cross-provider `LLMClient`:
//  a system message and the role-tagged LLMMessage history in, model reply out
//  via generateReply. The provider and model come from the shared picker; the
//  transcript stays on screen, but each provider, region or key change starts
//  fresh history. A menu of test messages, each with a catch, sends a probe to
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
    /// Includes retries and backoff for one chat turn.
    private static let turnTimeout: Duration = .seconds(60)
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

    /// Completed user and assistant pairs, oldest first. A failed or cancelled
    /// send never displaces the oldest pair.
    private var contents: [LLMMessage] = []
    /// The registry's selection key includes the region. A model change
    /// (including automatic fallback) keeps the same destination.
    private var historyProviderTitle: String?
    private var transcript: [TranscriptLine] = []
    private var sendTask: Task<Void, Never>?
    /// Only typed messages are offered for another try after an interruption.
    private var pendingTypedMessage: String?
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

        NotificationCenter.default.addObserver(self, selector: #selector(keyDidChange), name: ExampleProviders.keyDidChangeNotification, object: nil)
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
            "Each request sends the system message (\"\(Self.systemInstruction)\") and up to \(Self.maxHistoryMessages) recent messages. "
                + "Changing models keeps the conversation. Changing the provider, region or API key starts a new chat. "
                + "Earlier messages stay visible in the last \(Self.maxTranscriptLines) lines of the transcript."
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
        guard !message.isEmpty, let provider = readyChatProvider() else { return }
        // A typed message interrupts a running test message.
        queuedMessages = []
        send(message, to: provider, isTyped: true)
        messageField.text = nil
    }

    private func run(_ template: ExampleChatTemplate) {
        guard let first = template.messages.first, let provider = readyChatProvider() else { return }
        cancelInFlightTurnIfAny()
        ExampleLog.info("Chat: sending the \"\(template.title)\" test message (\(template.messages.count) turns)")
        appendTranscript("(Test: \(template.title) · \(template.catchNote) · a careful reply: \(template.expected))")
        queuedMessages = Array(template.messages.dropFirst())
        send(first, to: provider)
    }

    /// Asks `provider`, which the caller has found ready.
    /// - Parameter isTyped: The message came from the field, which gets it back if the turn fails.
    private func send(_ message: String, to provider: ExampleProviderDescriptor, isTyped: Bool = false) {
        cancelInFlightTurnIfAny()
        pendingTypedMessage = isTyped ? message : nil
        setBusy(true, on: sendButton)
        let userTurn = LLMMessage(parts: [.text(message)], role: .user)
        appendTranscript("You: \(message)")
        // Capture the history by value, and hold self weakly across the await so
        // a popped screen deallocates (deinit cancels) instead of riding out the
        // request. A cancelled task must not touch state afterwards: Reset or a
        // newer send owns the transcript and button by then.
        let system = LLMMessage(parts: [.text(Self.systemInstruction)], role: .system)
        let history = [system] + Array(contents.suffix(Self.maxHistoryMessages - 2)) + [userTurn]
        let started = ContinuousClock.now
        ExampleLog.info("Chat: sending a \(history.count - 1)-message history to \(provider.title) (\(provider.logModelID))")
        sendTask = Task { [weak self] in
            do {
                try Task.checkCancellation()
                let turn = try await Self.requestReply(from: provider.client, history: history)
                let reply = turn.parts.compactMap(\.text).joined()
                guard let self, !Task.isCancelled else { return }
                // A fallback or another window can change currentModelID during
                // the request. Sophon's retry summary identifies the attempt.
                ExampleLog.info("Chat: \(provider.title) replied in \(ExampleLog.elapsed(since: started)), \(reply.count) characters")
                contents.append(userTurn)
                contents.append(turn)
                trimHistory()
                finishSend()
                reloadModelPicker()
                appendTranscript("\(provider.title): \(reply)", announce: true)
                sendQueuedMessageIfAny()
            } catch {
                guard let self, !Task.isCancelled else { return }
                queuedMessages = []
                finishSend(restoreDraft: true)
                reloadModelPicker()
                // A transport cancellation can arrive without this task being cancelled.
                if error is CancellationError {
                    appendTranscript("(Message cancelled and dropped from the history.)", announce: true)
                    return
                }
                ExampleLog.error("Chat: \(provider.title) failed", error: error)
                appendTranscript("Error (turn discarded): \(describe(error, from: provider))", isError: true, announce: true)
            }
        }
    }

    /// One transient retry and a shared deadline for this page only. Cancelling
    /// the turn interrupts both the provider call and the deadline timer.
    private static func requestReply(from client: any LLMClient, history: [LLMMessage]) async throws -> LLMMessage {
        let deadline = ContinuousClock.now.advanced(by: turnTimeout)
        return try await withThrowingTaskGroup(of: LLMMessage.self) { group in
            group.addTask {
                try Task.checkCancellation()
                return try await client.generateReply(label: "exampleChat", contents: history, retryPolicy: LLMRetryPolicy(maxAttempts: 2))
            }
            group.addTask {
                try await Task.sleep(until: deadline, clock: .continuous)
                throw URLError(.timedOut)
            }
            defer { group.cancelAll() }
            guard let reply = try await group.next() else { throw CancellationError() }
            return reply
        }
    }

    /// Recheck the destination before accepting a new turn, even if a
    /// selection changed before the page received its notification.
    private func readyChatProvider() -> ExampleProviderDescriptor? {
        guard let provider = readyProvider() else { return nil }
        if historyProviderTitle != provider.title { startChat(with: provider.title) }
        return provider
    }

    private func startChat(with providerTitle: String) {
        let hadConversation = historyProviderTitle != nil
        historyProviderTitle = providerTitle
        guard hadConversation else { return }
        queuedMessages = []
        cancelInFlightTurnIfAny()
        contents = []
        appendTranscript("(New chat with \(providerTitle). Earlier messages won’t be sent.)", announce: true)
    }

    @objc private func keyDidChange(_ notification: Notification) {
        guard let title = notification.object as? String, historyProviderTitle == title else { return }
        startChat(with: title)
    }

    private func sendQueuedMessageIfAny() {
        guard !queuedMessages.isEmpty else { return }
        guard let provider = readyProvider(), provider.title == historyProviderTitle else {
            queuedMessages = []
            return
        }
        send(queuedMessages.removeFirst(), to: provider)
    }

    /// Only the owner of the current task can restore its draft or update the UI.
    private func cancelInFlightTurnIfAny() {
        guard let sendTask else { return }
        sendTask.cancel()
        finishSend(restoreDraft: true)
        ExampleLog.info("Chat: cancelled the in-flight turn and dropped it from the history")
        appendTranscript("(Previous message cancelled and dropped from the history.)")
    }

    @objc private func resetFromKeyboard() {
        reset()
    }

    private func reset() {
        sendTask?.cancel()
        finishSend()
        contents = []
        historyProviderTitle = nil
        queuedMessages = []
        transcript = []
        renderTranscript()
        ExampleLog.info("Chat: transcript reset")
    }

    // MARK: - UI Updates

    override func providerDidChange() {
        guard let historyProviderTitle else { return }
        let provider = ExampleProviders.selected
        guard historyProviderTitle == provider.title else {
            startChat(with: provider.title)
            return
        }
        // The remaining turns of a test message would go to the new choice,
        // and a test that changes provider halfway compares nothing.
        if !queuedMessages.isEmpty {
            queuedMessages = []
            appendTranscript("(Test message stopped: the switch dropped its remaining turns.)")
        }
        // Nothing to carry over yet; the picker already shows the new choice.
        guard !contents.isEmpty else { return }
        appendTranscript("(Next message goes to \(provider.title) · \(provider.client.currentModelID) with this chat’s history.)")
    }

    override func showSetupHint(_ hint: String) {
        appendTranscript(hint, announce: true)
    }

    private func finishSend(restoreDraft: Bool = false) {
        sendTask = nil
        if restoreDraft, let pendingTypedMessage, !messageField.hasText {
            messageField.text = pendingTypedMessage
        }
        pendingTypedMessage = nil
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
