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
    func `A schema mismatch logs a public fingerprint and a private debug excerpt`() {
        let recorder = LLMLogRecorder()
        let text = #"{"name":"Dana's secret fern","size":3}"#
        #expect(throws: Rejected.self) {
            _ = try Self.decode(text, responseText: "Here you go:\n```json\n\(text)\n```", recorder: recorder)
        }
        let errors = recorder.entries(at: .error)
        #expect(errors.count == 1)
        #expect(errors.first?.message == "Failed to decode Fake plant: missing key 'height' at the top level; top-level object with 2 keys; "
            + "\(text.utf8.count) bytes; fences or prose stripped: yes; repair attempted: no")
        #expect(!recorder.contains("Dana"))
        #expect(errors.first?.privateDetail == nil)
        #expect(recorder.entries(at: .debug).map(\.privateDetail) == [text])
    }

    @Test
    func `Array and scalar mismatches report their shape without object keys`() {
        for (text, shape) in [("[1,2]", "top-level array of 2"), ("null", "top-level scalar")] {
            let recorder = LLMLogRecorder()
            #expect(throws: Rejected.self) {
                _ = try Self.decode(text, recorder: recorder)
            }
            #expect(recorder.contains(shape))
            #expect(!recorder.containsAnywhere("top-level keys"))
        }
    }

    @Test
    func `At info level neither the response nor its keys reach a log handler`() {
        let recorder = LLMLogRecorder(minimumLevel: .info)
        let text = #"{"personal-field":"Dana's secret fern"}"#
        #expect(throws: Rejected.self) {
            _ = try Self.decode(text, recorder: recorder)
        }
        #expect(recorder.entries(at: .debug).isEmpty)
        #expect(!recorder.containsAnywhere("personal-field"))
        #expect(!recorder.containsAnywhere("Dana"))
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
