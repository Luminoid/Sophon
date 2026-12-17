//
//  OpenAIRequestMapper.swift
//  SophonOpenAI
//
//  Maps provider-neutral messages onto the two wire formats, including the
//  structured-output mode: strict `json_schema`, or `json_object` with the
//  schema spelled out in the prompt for providers that lack schema enforcement.
//  System and assistant turns carry text only on both wires (system text is
//  hoisted; a prior assistant turn is the model's own output, which the
//  Responses API takes as `output_text`), so their media parts are dropped, and
//  a message left with no parts is skipped (an empty `content` is a 400 on
//  several providers). A plain-text document in a user turn goes out as its
//  decoded text (Chat Completions `file` parts are PDF-oriented), and one that
//  is not base64 of UTF-8 text is dropped with a warning. A request whose
//  caller decodes JSON without a schema asks for JSON mode and says so in
//  the prompt.
//

import Foundation
import SophonCore

/// Maps a request plan onto the body of either wire format.
enum OpenAIRequestMapper {
    static let jsonObjectInstruction = "Respond only with a JSON object that matches this JSON schema:"

    static func body(for plan: OpenAIRequestPlan) throws -> OpenAIRequestBody {
        var undecodableDocuments = 0
        let messages = try messagesForStructuredMode(plan)
            .map { message in
                if message.role == .assistant, !message.parts.contains(where: \.isMedia) { return message }
                return LLMMessage(parts: wireParts(of: message, undecodableDocuments: &undecodableDocuments), role: message.role)
            }
            .filter { !$0.parts.isEmpty }
        if undecodableDocuments > 0 {
            SophonLog.warning(
                .openAI,
                "\(plan.endpoint.displayName): dropped \(undecodableDocuments) plain-text document(s) that are not base64 of UTF-8 text"
            )
        }
        switch plan.endpoint.wireFormat {
        case .chatCompletions:
            return .chat(chatRequest(plan, messages: messages))
        case .responses:
            return .responses(responsesRequest(plan, messages: messages))
        }
    }

    /// Only a user turn carries media on either wire, and a plain-text
    /// document there goes as its text; one that does not decode is dropped
    /// and counted in `undecodableDocuments`.
    private static func wireParts(of message: LLMMessage, undecodableDocuments: inout Int) -> [LLMPart] {
        switch message.role {
        case .user, nil:
            message.parts.compactMap { part in
                guard part.mimeType == "text/plain", case let .inlineData(_, data) = part else { return part }
                guard let text = LLMPart.decodedPlainText(data) else {
                    undecodableDocuments += 1
                    return nil
                }
                return .text(text)
            }
        case .system, .assistant:
            message.parts.filter { !$0.isMedia }
        }
    }

    // MARK: - Structured-output mode

    /// In `.jsonObject` mode the provider only guarantees valid JSON, so the
    /// schema rides in the prompt: appended to the last user text part. JSON
    /// mode without a schema needs the word "JSON" in the prompt (providers
    /// reject it otherwise), so an instruction is appended when it is missing.
    private static func messagesForStructuredMode(_ plan: OpenAIRequestPlan) throws -> [LLMMessage] {
        guard let schema = plan.schema else {
            guard plan.expectsJSON, plan.usesPromptOnlyJSON || !mentionsJSON(plan) else { return plan.messages }
            return appending("\n\n\(LLMMessage.jsonOnlyInstruction)", to: plan.messages)
        }
        guard plan.endpoint.structuredOutputMode == .jsonObject || plan.usesPromptOnlyJSON else {
            return plan.messages
        }
        // The schema is the only constraint on the model in this mode, so a
        // failure to spell it out must fail the request, not ship "{}".
        // Sorted keys: the schema is part of the prompt, which must not change from one launch to the next.
        guard let schemaJSON = try String(bytes: LLMHTTP.makeBodyEncoder().encode(schema.encoded(as: .jsonSchema)), encoding: .utf8) else {
            throw OpenAIError.invalidRequest("The response schema could not be rendered for the prompt.")
        }
        return appending("\n\n\(jsonObjectInstruction)\n\(schemaJSON)", to: plan.messages)
    }

    /// Whether the provider will find the word where it looks for it. The
    /// Responses API reads its input messages; system text leaves them for
    /// `instructions`, so a mention there does not count.
    private static func mentionsJSON(_ plan: OpenAIRequestPlan) -> Bool {
        let read = plan.endpoint.wireFormat == .responses ? plan.messages.filter { $0.role != .system } : plan.messages
        return read.mentionsJSON
    }

    /// `note` (led by a blank line) added to the last user text part, or sent
    /// as a user turn of its own when there is none.
    private static func appending(_ note: String, to messages: [LLMMessage]) -> [LLMMessage] {
        var messages = messages
        if let index = messages.lastIndex(where: { $0.role == .user || $0.role == nil }) {
            let message = messages[index]
            var parts = message.parts
            if let textIndex = parts.lastIndex(where: { $0.text != nil }), let text = parts[textIndex].text {
                parts[textIndex] = .text(text + note)
            } else {
                parts.append(.text(String(note.dropFirst(2))))
            }
            messages[index] = LLMMessage(parts: parts, role: message.role)
        } else {
            messages.append(LLMMessage(parts: [.text(String(note.dropFirst(2)))], role: .user))
        }
        return messages
    }

    // MARK: - Chat Completions

    private static func chatRequest(_ plan: OpenAIRequestPlan, messages: [LLMMessage]) -> OpenAIChatRequest {
        OpenAIChatRequest(
            model: plan.modelID,
            messages: messages.map { message in
                OpenAIChatMessage(role: chatRole(message.role), parts: message.parts.map(chatPart), continuation: message.continuation(for: plan.continuationOwner))
            },
            temperature: plan.chatTemperature,
            maxTokens: plan.endpoint.maxTokensField == .maxTokens ? plan.maxOutputTokens : nil,
            maxCompletionTokens: plan.endpoint.maxTokensField == .maxCompletionTokens ? plan.maxOutputTokens : nil,
            responseFormat: responseFormat(plan),
            enableThinking: plan.enableThinking
        )
    }

    private static func chatRole(_ role: LLMRole?) -> String {
        switch role {
        case .assistant: "assistant"
        case .system: "system"
        case .user, nil: "user"
        }
    }

    private static func chatPart(_ part: LLMPart) -> OpenAIChatContentPart {
        switch part {
        case let .text(text):
            .text(text)
        case let .inlineData(mimeType, data):
            if mimeType.hasPrefix("image/") {
                .imageURL(dataURL(mimeType: mimeType, data: data))
            } else {
                .file(filename: filename(for: mimeType), dataURL: dataURL(mimeType: mimeType, data: data))
            }
        }
    }

    private static func responseFormat(_ plan: OpenAIRequestPlan) -> OpenAIResponseFormat? {
        guard !plan.usesPromptOnlyJSON else { return nil }
        guard let schema = plan.schema else { return plan.expectsJSON ? .jsonObject : nil }
        switch plan.endpoint.structuredOutputMode {
        case .jsonSchema: return .jsonSchema(schema.encoded(as: .jsonSchema))
        case .jsonObject: return .jsonObject
        }
    }

    // MARK: - Responses API

    private static func responsesRequest(_ plan: OpenAIRequestPlan, messages: [LLMMessage]) -> OpenAIResponsesRequest {
        let instructions = messages.filter { $0.role == .system }.flatMap(\.parts).compactMap(\.text).joined(separator: "\n\n")
        let turns = messages.filter { $0.role != .system }
        return OpenAIResponsesRequest(
            model: plan.modelID,
            input: turns.map { message in
                let fromAssistant = message.role == .assistant
                return OpenAIResponsesInputMessage(
                    role: fromAssistant ? "assistant" : "user",
                    content: message.parts.map { responsesPart($0, fromAssistant: fromAssistant) }
                )
            },
            instructions: instructions.isEmpty ? nil : instructions,
            temperature: plan.temperature,
            maxOutputTokens: plan.maxOutputTokens,
            textFormat: textFormat(plan),
            store: plan.storesResponses
        )
    }

    /// An assistant turn's text is the model's earlier output (`output_text`);
    /// everything the user sends is an input part.
    private static func responsesPart(_ part: LLMPart, fromAssistant: Bool) -> OpenAIResponsesContentPart {
        switch part {
        case let .text(text) where fromAssistant:
            .outputText(text)
        case let .text(text):
            .inputText(text)
        case let .inlineData(mimeType, data):
            if mimeType.hasPrefix("image/") {
                .inputImage(dataURL: dataURL(mimeType: mimeType, data: data))
            } else {
                .inputFile(filename: filename(for: mimeType), dataURL: dataURL(mimeType: mimeType, data: data))
            }
        }
    }

    private static func textFormat(_ plan: OpenAIRequestPlan) -> OpenAIResponsesTextFormat? {
        guard let schema = plan.schema else { return plan.expectsJSON ? .jsonObject : nil }
        switch plan.endpoint.structuredOutputMode {
        case .jsonSchema: return .jsonSchema(schema.encoded(as: .jsonSchema))
        case .jsonObject: return .jsonObject
        }
    }

    // MARK: - Helpers

    private static func dataURL(mimeType: String, data: String) -> String {
        "data:\(mimeType);base64,\(data)"
    }

    private static func filename(for mimeType: String) -> String {
        mimeType == "application/pdf" ? "document.pdf" : "attachment"
    }
}
