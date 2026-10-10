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

final class StructuredOutputViewController: ExampleGenerationPageViewController {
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

    private lazy var inputTextView = ExampleControls.makeInputTextView(text: Self.sampleText, label: "Text to analyze")
    private lazy var analyzeButton = ExampleControls.makeActionButton("Analyze") { [weak self] in self?.analyze() }

    override var primaryActionTitle: String? { "Analyze" }
    override var resultAccessibilityLabel: String { "Decoded result" }

    // MARK: - Init

    deinit {
        generateTask?.cancel()
    }

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()

        addModelPickerSection()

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

    // MARK: - Actions

    override func performPrimaryAction() {
        analyze()
    }

    private func analyze() {
        // The result sits under the keyboard.
        dismissKeyboard()
        let text = (inputTextView.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            showResult("Enter some text to analyze.")
            return
        }
        guard let provider = readyProvider() else { return }
        generateTask?.cancel()
        setBusy(true, on: analyzeButton)
        resultTextView.text = nil
        let prompt = "Analyze the following text.\n\n" + text
        let started = ContinuousClock.now
        ExampleLog.info("Structured Output: analyzing \(text.count) characters with \(provider.title) (\(provider.client.currentModelID))")
        // A cancelled task must not touch UI afterwards: a newer analyze owns
        // the result view and button by then.
        generateTask = Task { [weak self] in
            do {
                // The short form: no media parts, and the retry policy the configuration names.
                let analysis = try await provider.client.generateStructured(TextAnalysis.self, label: "exampleAnalyze", prompt: prompt, schema: Self.schema)
                guard let self, !Task.isCancelled else { return }
                // Read after the call: a retired model falls back to another one within it.
                let modelID = provider.client.currentModelID
                ExampleLog.info("Structured Output: \(provider.title) (\(modelID)) returned a TextAnalysis in \(ExampleLog.elapsed(since: started))")
                finishAnalyze()
                showResult("""
                provider: \(provider.title) (\(modelID))
                sentiment: \(analysis.sentiment)
                keywords: \(analysis.keywords.joined(separator: ", "))
                summary: \(analysis.summary)
                """)
            } catch {
                guard let self, !Task.isCancelled else { return }
                finishAnalyze()
                // A cancellation is the caller's doing, never a failure to show.
                guard !(error is CancellationError) else { return }
                ExampleLog.error("Structured Output: \(provider.title) (\(provider.client.currentModelID)) failed", error: error)
                showResult("Error: \(describe(error, from: provider))", isError: true)
            }
        }
    }

    // MARK: - UI Updates

    private func finishAnalyze() {
        setBusy(false, on: analyzeButton)
        reloadModelPicker()
    }
}
