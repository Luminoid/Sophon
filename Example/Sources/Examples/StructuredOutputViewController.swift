//
//  StructuredOutputViewController.swift
//  SophonExample
//
//  One-call structured generation through the cross-provider `LLMClient`:
//  prompt in, schema-constrained JSON out, decoded straight into a Swift type.
//  The schema is written once; each client encodes it in its provider's
//  dialect. The provider and model come from the shared picker.
//

import SophonCore
import UIKit

private struct TextAnalysis: Decodable {
    let sentiment: String
    let keywords: [String]
    let summary: String
}

final class StructuredOutputViewController: ExamplePageViewController {
    // MARK: - Constants

    private static let sampleText = """
    The new observatory opened to record crowds this weekend. Visitors praised \
    the planetarium shows, though several noted the parking situation was \
    frustrating and the cafe ran out of food by noon.
    """

    private static let schema = LLMSchema.object(
        properties: [
            "sentiment": .string(description: "Overall sentiment of the text", enumValues: ["positive", "mixed", "negative"]),
            "keywords": .array(items: .string(), description: "Three to five key topics"),
            "summary": .string(description: "One-sentence summary"),
        ],
        required: ["sentiment", "keywords", "summary"],
        propertyOrdering: ["sentiment", "keywords", "summary"]
    )

    // MARK: - Properties

    private var generateTask: Task<Void, Never>?

    private lazy var modelPicker = ExampleModelPicker(owner: self)
    private lazy var inputTextView = makeInputTextView(text: Self.sampleText)
    private lazy var resultTextView = makeResultTextView()
    private lazy var analyzeButton = makeActionButton("Analyze") { [weak self] in self?.analyze() }

    /// Lets Command-Return reach the page before the input view is focused.
    override var canBecomeFirstResponder: Bool { true }

    override var keyCommands: [UIKeyCommand]? {
        let analyze = UIKeyCommand(input: "\r", modifierFlags: .command, action: #selector(analyzeFromKeyboard))
        analyze.discoverabilityTitle = "Analyze"
        return [analyze]
    }

    // MARK: - Init

    deinit {
        generateTask?.cancel()
    }

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()

        addSectionHeader("Provider and Model")
        stackView.addArrangedSubview(modelPicker.button)

        addSectionHeader("Input")
        stackView.addArrangedSubview(inputTextView)
        stackView.addArrangedSubview(analyzeButton)

        addSectionHeader("Decoded Result")
        stackView.addArrangedSubview(resultTextView)
        addFootnote(
            "generateStructured sends the LLMSchema in the provider's dialect (Gemini responseSchema, OpenAI strict json_schema or json_object, Anthropic output_config), "
                + "retries transient failures per the retry policy, repairs truncated JSON, and decodes into TextAnalysis."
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

    private func analyze() {
        let text = (inputTextView.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            resultTextView.text = "Enter some text to analyze."
            return
        }
        let provider = ExampleProviders.selected
        guard provider.isAvailable else {
            resultTextView.text = "Set up \(provider.title) in Settings (API key and toggle), or pick another provider above."
            return
        }
        generateTask?.cancel()
        setBusy(true, on: analyzeButton)
        resultTextView.text = ""
        let prompt = "Analyze the following text.\n\n" + text
        let modelID = provider.client.currentModelID
        let started = ContinuousClock.now
        ExampleLog.info("Structured Output: analyzing \(text.count) characters with \(provider.title) (\(modelID))")
        // A cancelled task must not touch UI afterwards: a newer analyze owns
        // the result view and button by then.
        generateTask = Task { [weak self] in
            do {
                let analysis = try await provider.client.generateStructured(
                    TextAnalysis.self,
                    label: "exampleAnalyze",
                    prompt: prompt,
                    parts: [],
                    schema: Self.schema,
                    temperature: 0.1,
                    retryPolicy: nil
                )
                guard let self, !Task.isCancelled else { return }
                ExampleLog.info("Structured Output: \(provider.title) returned a TextAnalysis in \(ExampleLog.elapsed(since: started))")
                resultTextView.text = """
                provider: \(provider.title) (\(modelID))
                sentiment: \(analysis.sentiment)
                keywords: \(analysis.keywords.joined(separator: ", "))
                summary: \(analysis.summary)
                """
                setBusy(false, on: analyzeButton)
            } catch {
                guard let self, !Task.isCancelled else { return }
                ExampleLog.error("Structured Output: \(provider.title) (\(modelID)) failed: \(error.localizedDescription)")
                resultTextView.text = "Error: \(error.localizedDescription)"
                setBusy(false, on: analyzeButton)
            }
        }
    }

    @objc private func analyzeFromKeyboard() {
        analyze()
    }
}
