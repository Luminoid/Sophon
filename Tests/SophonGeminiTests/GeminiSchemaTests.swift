//
//  GeminiSchemaTests.swift
//  SophonGeminiTests
//
//  What Gemini adds to the shared schema: the `GeminiSchema` alias encodes in
//  the OpenAPI dialect the API takes, and the generation config carries it.
//  The dialects themselves are covered in SophonCoreTests (`LLMSchemaTests`).
//

import Foundation
import SophonGemini
import SophonTestSupport
import Testing

struct GeminiSchemaTests {
    @Test
    func `The alias encodes in the dialect Gemini takes`() throws {
        let schema = GeminiSchema.object(
            properties: [
                "name": .string(description: "Plant name"),
                "pot": .object(properties: ["hasDrainageHole": .boolean()]),
            ],
            required: ["name"],
            propertyOrdering: ["name", "pot"]
        )
        let json = try LLMTestSupport.encodeToDictionary(schema)

        #expect(json["type"] as? String == "OBJECT")
        #expect(json["required"] as? [String] == ["name"])
        #expect(json["propertyOrdering"] as? [String] == ["name", "pot"])
        #expect(json["additionalProperties"] == nil, "Gemini rejects the strict dialect's keys")
        let properties = try #require(json["properties"] as? [String: Any])
        #expect((properties["pot"] as? [String: Any])?["type"] as? String == "OBJECT")
    }

    @Test
    func `GenerationConfig encodes responseSchema when provided`() throws {
        let config = GeminiGenerationConfig(
            responseMimeType: "application/json",
            temperature: 0.1,
            responseSchema: .object(properties: ["name": .string()], required: ["name"])
        )
        let json = try LLMTestSupport.encodeToDictionary(config)

        #expect(json["response_mime_type"] as? String == "application/json")
        #expect(json["temperature"] as? Double == 0.1)
        let schema = json["response_schema"] as? [String: Any]
        #expect(schema?["type"] as? String == "OBJECT")
    }

    @Test
    func `GenerationConfig omits temperature when nil`() throws {
        let json = try LLMTestSupport.encodeToDictionary(GeminiGenerationConfig(responseMimeType: "text/plain", temperature: nil))
        #expect(json["temperature"] == nil)
        #expect(json["response_mime_type"] as? String == "text/plain")
    }

    /// Gemini is the one wire that takes an explicit field order.
    @Test @MainActor
    func `A Gemini request body still carries the schema's propertyOrdering`() throws {
        let schema = GeminiSchema.object(
            properties: ["zeta": .string(), "alpha": .number()],
            required: ["zeta"],
            propertyOrdering: ["zeta", "alpha"]
        )
        let request = try GeminiAPIClient(configuration: GeminiTestSupport.makeConfiguration()).buildRequest(promptText: "P", apiKey: "k", responseSchema: schema)
        let config = try #require(LLMTestSupport.jsonObject(request.httpBody)?["generationConfig"] as? [String: Any])
        let encoded = try #require(config["response_schema"] as? [String: Any])
        #expect(encoded["propertyOrdering"] as? [String] == ["zeta", "alpha"])
    }

    @Test
    func `GenerationConfig omits responseSchema when nil`() throws {
        let config = GeminiGenerationConfig(
            responseMimeType: "application/json",
            temperature: 0.1
        )
        let json = try LLMTestSupport.encodeToDictionary(config)

        #expect(json["response_schema"] == nil)
    }
}
