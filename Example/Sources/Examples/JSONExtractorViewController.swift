//
//  JSONExtractorViewController.swift
//  SophonExample
//
//  SophonCore's LLMJSONExtractor, demonstrated offline: paste messy LLM
//  output, get a parseable JSON string back.
//

import SophonCore
import UIKit

final class JSONExtractorViewController: ExamplePageViewController {
    // MARK: - Constants

    /// A fenced response cut off mid-object, the way a MAX_TOKENS truncation
    /// actually arrives.
    private static let sampleText = """
    ```json
    {
      "name": "Sophon",
      "tags": ["swift", "gemini"],
      "nested": {"answer": 42
    """

    // MARK: - Properties

    private lazy var inputTextView = ExampleControls.makeInputTextView(text: Self.sampleText, label: "LLM output")

    override var primaryActionTitle: String? { "Extract" }
    override var resultAccessibilityLabel: String { "Extracted JSON" }

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()

        addSectionHeader("LLM Output")
        stackView.addArrangedSubview(inputTextView)
        stackView.addArrangedSubview(ExampleControls.makeActionButton("Extract") { [weak self] in self?.extract() })

        addSectionHeader("Extracted JSON")
        stackView.addArrangedSubview(resultTextView)
        addFootnote(
            "Two steps, mirroring the client's decode path: extractJSON strips fences and isolates the outermost balanced braces; "
                + "if the result still fails to parse, repairTruncatedJSON closes dangling strings, arrays, and objects. No API key needed."
        )
    }

    // MARK: - Actions

    override func performPrimaryAction() {
        extract()
    }

    private func extract() {
        // The result sits under the keyboard.
        dismissKeyboard()
        let text = (inputTextView.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            showResult("Paste some LLM output to extract JSON from.")
            return
        }
        var json = LLMJSONExtractor.extractJSON(from: text)
        var repairApplied = false
        if !parses(json), let repaired = LLMJSONExtractor.repairTruncatedJSON(json) {
            json = repaired
            repairApplied = true
        }
        let isValid = parses(json)
        showResult(
            json + "\n\nTruncation repair applied: \(repairApplied ? "yes" : "no")\nParses as JSON: \(isValid ? "yes" : "no")",
            isError: !isValid,
            announcement: isValid ? "Extracted JSON that parses." : "The extracted text does not parse as JSON."
        )
    }

    // MARK: - Helpers

    private func parses(_ string: String) -> Bool {
        (try? JSONSerialization.jsonObject(with: Data(string.utf8))) != nil
    }
}
