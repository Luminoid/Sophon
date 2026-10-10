//
//  LLMResponseDecodingTests.swift
//  SophonCoreTests
//
//  The structured-decode step every client shares: brace repair of a payload
//  cut short, and the schema-mismatch line that describes model output
//  without quoting it.
//

import Foundation
import SophonCore
import SophonTestSupport
import Testing

struct LLMResponseDecodingTests {
    private struct Plant: Decodable, Equatable {
        let name: String
        let height: Int
    }

    private struct Rejected: Error {}

    private static func decode(_ text: String, responseText: String? = nil, recorder: LLMLogRecorder) throws -> Plant {
        try recorder.record {
            try LLMDecoding.decodeStructured(
                Plant.self,
                from: text,
                responseText: responseText,
                providerName: "Fake",
                label: "plant",
                category: .core,
                invalidResponse: { Rejected() }
            )
        }
    }

    @Test
    func `A payload cut short is recovered by brace repair with a warning`() throws {
        let recorder = LLMLogRecorder()
        let plant = try Self.decode(#"{"name":"Fern","height":3"#, recorder: recorder)
        #expect(plant == Plant(name: "Fern", height: 3))
        #expect(recorder.messages(at: .warning) == ["Fake plant: recovered truncated JSON via brace repair (25 bytes)"])
    }

    @Test
    func `A payload cut short behind an unclosed bracket in the prose still decodes`() throws {
        let response = #"Note [see below: {"name":"Fern","height":3"#
        let recorder = LLMLogRecorder()
        let plant = try Self.decode(LLMJSONExtractor.extractJSON(from: response), responseText: response, recorder: recorder)
        #expect(plant == Plant(name: "Fern", height: 3))
    }

    @Test
    func `A schema mismatch logs a fingerprint of the output, never the output`() {
        let recorder = LLMLogRecorder()
        let text = #"{"name":"Dana's secret fern","size":3}"#
        #expect(throws: Rejected.self) {
            _ = try Self.decode(text, responseText: "Here you go:\n```json\n\(text)\n```", recorder: recorder)
        }
        let errors = recorder.entries(at: .error)
        #expect(errors.count == 1)
        #expect(errors.first?.message == "Failed to decode Fake plant: missing key 'height' at the top level; top-level object with 2 keys; "
            + "\(text.utf8.count) bytes; fences or prose stripped: yes; repair attempted: no")
        #expect(!recorder.contains("Dana"), "model output stays out of every public message")
        #expect(errors.first?.privateDetail?.contains("height") == true)
        #expect(errors.first?.privateDetail?.contains("top-level keys [name, size]") == true, "key names are model output, so they stay private")
    }

    @Test
    func `A schema mismatch writes the raw output only in a private debug line`() {
        let recorder = LLMLogRecorder()
        let text = #"{"name":"Dana's secret fern","size":3}"#
        #expect(throws: Rejected.self) {
            _ = try Self.decode(text, recorder: recorder)
        }
        #expect(recorder.messages(at: .debug) == ["Fake plant raw response"])
        #expect(recorder.entries(at: .debug).map(\.privateDetail) == [text])
        #expect(recorder.messages(at: .error).first?.hasPrefix("Failed to decode Fake plant: missing key 'height' at the top level;") == true, "the public text is the fingerprint")
        #expect(!recorder.contains("Dana"), "never the output, at any level")
        #expect(recorder.entries.filter { $0.privateDetail?.contains(text) == true }.map(\.level) == [.debug], "only the debug line carries the output")
    }

    @Test
    func `The raw output in the debug line is cut to 500 characters`() {
        let recorder = LLMLogRecorder()
        let text = #"{"name":""# + String(repeating: "x", count: 1000) + #""}"#
        #expect(throws: Rejected.self) {
            _ = try Self.decode(text, recorder: recorder)
        }
        #expect(recorder.entries(at: .debug).map(\.privateDetail) == [String(text.prefix(500))])
    }

    @Test
    func `decodingErrorDetail formats key not found`() {
        let error = DecodingError.keyNotFound(
            TestCodingKey(stringValue: "name"),
            .init(codingPath: [], debugDescription: "missing")
        )
        #expect(LLMJSONExtractor.decodingErrorDetail(error).contains("name"))
    }

    private struct TestCodingKey: CodingKey {
        var stringValue: String
        var intValue: Int?

        init(stringValue: String) {
            self.stringValue = stringValue
        }

        init?(intValue: Int) {
            stringValue = "\(intValue)"
            self.intValue = intValue
        }
    }

    @Test
    func `Dictionary keys in a coding path stay private`() {
        struct Garden: Decodable {
            let beds: [String: Int]
        }
        let summary = LLMJSONExtractor.decodingErrorSummary(Self.decodingError(Garden.self, #"{"beds":{"Dana's rose bed":"x"}}"#))
        #expect(summary == "type mismatch: expected Int at beds.<key>")

        struct Row: Decodable {
            let cells: [Int]
        }
        let indexed = LLMJSONExtractor.decodingErrorSummary(Self.decodingError(Row.self, #"{"cells":[1,"two"]}"#))
        #expect(indexed == "type mismatch: expected Int at cells.[1]")
    }

    private static func decodingError(_ type: (some Decodable).Type, _ json: String) -> any Error {
        do {
            _ = try JSONDecoder().decode(type, from: Data(json.utf8))
            return CancellationError()
        } catch {
            return error
        }
    }

    @Test
    func `The fingerprint names the coding path and says when repair ran`() {
        let recorder = LLMLogRecorder()
        #expect(throws: Rejected.self) {
            _ = try Self.decode(#"{"name":"Fern","height":"tall""#, responseText: #"{"name":"Fern","height":"tall""#, recorder: recorder)
        }
        let line = recorder.messages(at: .error).first ?? ""
        #expect(line.contains("not valid JSON"))
        #expect(line.contains("fences or prose stripped: no"))
        #expect(line.contains("repair attempted: yes"))

        let mismatch = LLMLogRecorder()
        #expect(throws: Rejected.self) {
            _ = try Self.decode(#"{"name":"Fern","height":"tall"}"#, recorder: mismatch)
        }
        #expect(mismatch.messages(at: .error).first?.contains("type mismatch: expected Int at height") == true)
        #expect(mismatch.messages(at: .error).first?.contains("fences or prose stripped: unknown") == true)
        #expect(!mismatch.contains("tall"))
    }

    @Test
    func `Every invalid-response reason has a stable name`() {
        #expect(LLMInvalidResponseReason.allCases.map(\.rawValue) == [
            "undecodableEnvelope", "unexpectedFinish", "emptyText", "schemaMismatch", "notHTTP", "undecodableModelList",
        ])
    }
}
