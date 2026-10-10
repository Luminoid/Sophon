//
//  LLMJSONExtractorTests.swift
//  SophonCoreTests
//
//  Unit tests for JSON extraction from LLM text output and truncation repair.
//

import Foundation
import SophonCore
import Testing

struct LLMJSONExtractorTests {
    // MARK: - extractJSON

    @Test
    func `extractJSON strips json markdown fence`() {
        let text = "```json\n{\"name\": \"Fern\"}\n```"
        #expect(LLMJSONExtractor.extractJSON(from: text) == "{\"name\": \"Fern\"}")
    }

    @Test
    func `extractJSON strips plain markdown fence`() {
        let text = "```\n{\"name\": \"Fern\"}\n```"
        #expect(LLMJSONExtractor.extractJSON(from: text) == "{\"name\": \"Fern\"}")
    }

    @Test
    func `extractJSON pulls object out of leading prose`() {
        let text = "Here is the result: {\"name\": \"Cactus\"} hope it helps"
        #expect(LLMJSONExtractor.extractJSON(from: text) == "{\"name\": \"Cactus\"}")
    }

    @Test
    func `extractJSON passes bare object through`() {
        #expect(LLMJSONExtractor.extractJSON(from: " {\"a\": 1} ") == "{\"a\": 1}")
    }

    @Test
    func `extractJSON passes bare array through`() {
        #expect(LLMJSONExtractor.extractJSON(from: "[1, 2]") == "[1, 2]")
    }

    @Test(arguments: [
        #"{"name": "Cactus"} hope it helps"#,
        "```json\n{\"name\": \"Cactus\"}\n```\nLet me know if you need more.",
        "```\n{\"name\": \"Cactus\"}\n```   \n\nAnything else?",
        #"Result [high confidence]: {"name": "Cactus"}"#,
        #"Sure. [see note] and {braces} aside, the answer is {"name": "Cactus"}."#,
        // A citation is valid JSON of its own; the payload is the larger structure.
        #"Per the care guide [1], here is the result: {"name": "Cactus"}"#,
        #"{"name": "Cactus"} (sources: [1], [2])"#,
    ])
    func `extractJSON finds the payload among prose and fences`(text: String) {
        #expect(LLMJSONExtractor.extractJSON(from: text) == #"{"name": "Cactus"}"#)
    }

    @Test
    func `extractJSON leaves a truncated payload whole for the repair step`() {
        // Handing back the inner array would hide the truncation from repairTruncatedJSON.
        let truncated = #"{"tags": ["a", "b"], "note": "cut of"#
        #expect(LLMJSONExtractor.extractJSON(from: truncated) == truncated)
        #expect(LLMJSONExtractor.repairTruncatedJSON(truncated) == truncated + "\"}")
    }

    @Test
    func `extractJSON returns the first balanced structure when none parses`() {
        #expect(LLMJSONExtractor.extractJSON(from: #"see {"a": [1, 2],} and {"b": 1,}"#) == #"{"a": [1, 2],}"#)
    }

    @Test
    func `extractJSON returns input when no JSON found`() {
        #expect(LLMJSONExtractor.extractJSON(from: "no json here") == "no json here")
    }

    // MARK: - extractOutermostBraces

    @Test
    func `extractOutermostBraces handles nesting`() {
        let text = "x {\"a\": {\"b\": 1}} y"
        #expect(LLMJSONExtractor.extractOutermostBraces(from: text) == "{\"a\": {\"b\": 1}}")
    }

    @Test
    func `extractOutermostBraces ignores braces inside strings`() {
        let text = "{\"a\": \"}{\"}"
        #expect(LLMJSONExtractor.extractOutermostBraces(from: text) == "{\"a\": \"}{\"}")
    }

    @Test
    func `extractOutermostBraces returns an unclosed structure whole`() {
        #expect(LLMJSONExtractor.extractOutermostBraces(from: "{\"a\": 1") == "{\"a\": 1")
        #expect(LLMJSONExtractor.extractOutermostBraces(from: "no brackets here") == nil)
    }

    @Test
    func `A bracket in the prose does not stand in for a truncated payload`() throws {
        let text = "Note [x] then {\"name\": \"Fern\", \"confidence\": 0.9"
        let extracted = LLMJSONExtractor.extractJSON(from: text)
        #expect(extracted == "{\"name\": \"Fern\", \"confidence\": 0.9")
        let repaired = try #require(LLMJSONExtractor.repairTruncatedJSON(extracted))
        #expect((try? JSONSerialization.jsonObject(with: Data(repaired.utf8))) != nil, "the payload reaches the repair step and parses")
    }

    @Test
    func `A larger parsed candidate still wins over a short unclosed tail`() {
        let text = "{\"name\": \"Fern\"} and then ["
        #expect(LLMJSONExtractor.extractOutermostBraces(from: text) == "{\"name\": \"Fern\"}")
    }

    @Test(arguments: [
        #"Result (see [docs): {"a": 1}"#,
        #"{"a": 1} Let me know if you need more fields [name, age and so on for more"#,
        #"{"a": 1} Let me know about the [care routine"#,
        #"{"a": 1} see [1, more on that later"#,
    ])
    func `An unclosed bracket in the prose does not stand in for the payload`(text: String) {
        #expect(LLMJSONExtractor.extractJSON(from: text) == #"{"a": 1}"#)
    }

    @Test
    func `A truncated payload behind an unclosed bracket in the prose reaches the repair step`() throws {
        let extracted = LLMJSONExtractor.extractJSON(from: #"Note [see below: {"name": "Fern", "c": 0.9"#)
        #expect(extracted == #"{"name": "Fern", "c": 0.9"#)
        let repaired = try #require(LLMJSONExtractor.repairTruncatedJSON(extracted))
        #expect(repaired == #"{"name": "Fern", "c": 0.9}"#)
    }

    @Test
    func `An unclosed bracket with nothing better around it comes back as it is`() {
        #expect(LLMJSONExtractor.extractOutermostBraces(from: "see [docs") == "[docs")
    }

    // MARK: - repairTruncatedJSON

    @Test
    func `repairTruncatedJSON closes unbalanced structures`() {
        let openObject = "{\"name\":\"Snake Plant\",\"confidence\":0.9"
        let openObjectFixed = "{\"name\":\"Snake Plant\",\"confidence\":0.9}"
        #expect(LLMJSONExtractor.repairTruncatedJSON(openObject) == openObjectFixed)

        #expect(LLMJSONExtractor.repairTruncatedJSON("{\"a\":1,") == "{\"a\":1}")
        #expect(LLMJSONExtractor.repairTruncatedJSON("{\"a\":\"hel") == "{\"a\":\"hel\"}")
        // Complete JSON needs no repair.
        #expect(LLMJSONExtractor.repairTruncatedJSON("{\"a\":1}") == nil)
    }

    @Test
    func `extractOutermostBraces reads a quote that a combining mark follows`() {
        // As Characters, the opening quote and U+0301 are one grapheme, and the string never opens.
        let text = "note {\"a\": \"\u{0301}abc}\"} end"
        #expect(LLMJSONExtractor.extractOutermostBraces(from: text) == "{\"a\": \"\u{0301}abc}\"}")
    }

    @Test
    func `repairTruncatedJSON drops a trailing comma before any line ending`() {
        #expect(LLMJSONExtractor.repairTruncatedJSON("{\"a\":1,\r\n") == "{\"a\":1}")
        #expect(LLMJSONExtractor.repairTruncatedJSON("{\"a\":1,\n\t ") == "{\"a\":1}")
    }

    @Test
    func `repairTruncatedJSON drops a backslash the cut left dangling`() {
        #expect(LLMJSONExtractor.repairTruncatedJSON(#"{"a":"path\"#) == #"{"a":"path"}"#)
    }

    @Test
    func `repairTruncatedJSON closes nested arrays and objects`() {
        #expect(LLMJSONExtractor.repairTruncatedJSON("{\"a\":[{\"b\":1") == "{\"a\":[{\"b\":1}]}")
    }

    @Test
    func `repairTruncatedJSON drops an escape the cut left incomplete`() {
        #expect(LLMJSONExtractor.repairTruncatedJSON(#"{"a":"x\u00"#) == #"{"a":"x"}"#)
        #expect(LLMJSONExtractor.repairTruncatedJSON(#"{"a":"x\u"#) == #"{"a":"x"}"#)
        // A high surrogate is invalid without the low half the cut took.
        #expect(LLMJSONExtractor.repairTruncatedJSON(#"{"a":"x\ud83d"#) == #"{"a":"x"}"#)
        #expect(LLMJSONExtractor.repairTruncatedJSON(#"{"a":"x\ud83d\ude"#) == #"{"a":"x"}"#)
        // Complete escapes, and an escaped backslash before a "u", stay.
        #expect(LLMJSONExtractor.repairTruncatedJSON(#"{"a":"x\ud83d\ude00"#) == #"{"a":"x\ud83d\ude00"}"#)
        #expect(LLMJSONExtractor.repairTruncatedJSON(#"{"a":"x\\u00"#) == #"{"a":"x\\u00"}"#)
    }

    @Test(arguments: [
        (#"{"a":1,"b""#, #"{"a":1}"#),
        (#"{"a":1,"b"#, #"{"a":1}"#),
        (#"{"a":1,"b":"#, #"{"a":1}"#),
        (#"{"a":1, "b" : "#, #"{"a":1}"#),
        (#"{"a":tru"#, "{}"),
        (#"{"a":1,"b":nul"#, #"{"a":1}"#),
        (#"{"a":1.5,"b":-"#, #"{"a":1.5}"#),
        (#"{"a":1,"b":2e"#, #"{"a":1}"#),
        (#"[1, 2, fals"#, "[1, 2]"),
        (#"{"a":[1,{"b":"#, #"{"a":[1,{}]}"#),
    ])
    func `repairTruncatedJSON drops a member the cut left without a value`(cut: String, repaired: String) throws {
        let result = try #require(LLMJSONExtractor.repairTruncatedJSON(cut))
        #expect(result == repaired)
        #expect((try? JSONSerialization.jsonObject(with: Data(result.utf8))) != nil)
    }

    @Test
    func `repairTruncatedJSON keeps a last member that is whole or not JSON at all`() {
        // A whole number or string value stays, even when the cut may have shortened it.
        #expect(LLMJSONExtractor.repairTruncatedJSON(#"{"a":1,"b":12"#) == #"{"a":1,"b":12}"#)
        #expect(LLMJSONExtractor.repairTruncatedJSON(#"{"a":1,"b":"te"#) == #"{"a":1,"b":"te"}"#)
        // Prose is not a member cut short: dropping it would make a bracket in prose parse.
        #expect(LLMJSONExtractor.repairTruncatedJSON("[docs") == "[docs]")
        #expect(LLMJSONExtractor.repairTruncatedJSON(#"[see: {"a": 1}"#) == #"[see: {"a": 1}]"#)
    }
}
