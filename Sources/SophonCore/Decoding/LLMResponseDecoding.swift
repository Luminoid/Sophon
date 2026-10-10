//
//  LLMResponseDecoding.swift
//  SophonCore
//
//  The last step every client shares: response text in, the caller's
//  `Decodable` out, with one conservative repair attempt for a payload the
//  model cut short without saying so, and the text a failure's log lines
//  carry about it.
//

import Foundation

public extension LLMDecoding {
    /// Decodes `text` (already stripped of fences and prose) as `type`.
    ///
    /// When the decode fails, the text is run through
    /// `LLMJSONExtractor.repairTruncatedJSON` and decoded once more; the
    /// repaired form counts only if it decodes cleanly, so this never masks a
    /// genuinely malformed response. A real truncation is the provider
    /// client's to report before it gets here. On failure an `.error` line
    /// describes the text without quoting it (its top-level shape, its size,
    /// whether repair was tried, the coding path), with the top-level key
    /// names in its private part, the raw text goes to a private `.debug` line, and `invalidResponse()` is thrown. Lines go
    /// under the `Core` category of `SophonLog`.
    static func decodeStructured<T: Decodable>(
        _ type: T.Type,
        from text: String,
        providerName: String,
        label: String,
        invalidResponse: () -> any Error
    ) throws -> T {
        try decodeStructured(
            type,
            from: text,
            responseText: nil,
            providerName: providerName,
            label: label,
            category: .core,
            invalidResponse: invalidResponse
        )
    }
}

package extension LLMDecoding {
    /// `decodeStructured` with the lines written under the client's own
    /// category. `responseText` is the text before `LLMJSONExtractor.extractJSON`
    /// ran, so the failure line can say whether fences or prose were stripped.
    static func decodeStructured<T: Decodable>(
        _: T.Type,
        from text: String,
        responseText: String?,
        providerName: String,
        label: String,
        category: SophonLog.Category,
        invalidResponse: () -> any Error
    ) throws -> T {
        let decodeError: any Error
        do {
            return try JSONDecoder().decode(T.self, from: Data(text.utf8))
        } catch {
            decodeError = error
        }
        let repaired = LLMJSONExtractor.repairTruncatedJSON(text).flatMap { $0 == text ? nil : $0 }
        if let repaired, let recovered = try? JSONDecoder().decode(T.self, from: Data(repaired.utf8)) {
            SophonLog.warning(category, "\(providerName) \(label): recovered truncated JSON via brace repair (\(text.utf8.count) bytes)")
            return recovered
        }
        let fingerprint = SchemaMismatchFingerprint(text: text, responseText: responseText, repairAttempted: repaired != nil, error: decodeError)
        SophonLog.error(
            category,
            "Failed to decode \(providerName) \(label): \(fingerprint.text)",
            private: [LLMJSONExtractor.decodingErrorDetail(decodeError), fingerprint.keys].compactMap(\.self).joined(separator: "; ")
        )
        SophonLog.debug(category, "\(providerName) \(label) raw response", private: String(text.prefix(500)))
        throw invalidResponse()
    }
}

/// What a schema-mismatch line may say about model output without quoting
/// it: the decoding error's kind and coding path, the top-level shape, the
/// size, and which recovery steps ran.
private struct SchemaMismatchFingerprint {
    /// Top-level keys listed at most; each is cut to `maxKeyLength` characters.
    private static let maxKeys = 12
    private static let maxKeyLength = 32

    /// The public part: no key names, since a dictionary-shaped answer's keys are model output.
    let text: String
    /// The top-level key names, for the private part of the line.
    let keys: String?

    init(text: String, responseText: String?, repairAttempted: Bool, error: any Error) {
        let trimmedResponse = responseText?.trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = trimmedResponse.map { $0 != text ? "yes" : "no" } ?? "unknown"
        let parts = [
            LLMJSONExtractor.decodingErrorSummary(error),
            Self.shape(of: text),
            "\(text.utf8.count) bytes",
            "fences or prose stripped: \(stripped)",
            "repair attempted: \(repairAttempted ? "yes" : "no")",
        ]
        self.text = parts.joined(separator: "; ")
        keys = Self.keyNames(of: text)
    }

    private static func keyNames(of text: String) -> String? {
        guard let dictionary = (try? JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed])) as? [String: Any] else {
            return nil
        }
        let keys = dictionary.keys.sorted()
        let shown = keys.prefix(maxKeys).map { String($0.prefix(maxKeyLength)) }
        let more = keys.count > maxKeys ? ", +\(keys.count - maxKeys) more" : ""
        return "top-level keys [\(shown.joined(separator: ", "))\(more)]"
    }

    private static func shape(of text: String) -> String {
        guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed]) else {
            return "not valid JSON"
        }
        switch object {
        case let dictionary as [String: Any]:
            return "top-level object with \(dictionary.count) keys"
        case let array as [Any]:
            return "top-level array of \(array.count)"
        default:
            return "top-level scalar"
        }
    }
}

// MARK: - Decoding Error Text

public extension LLMJSONExtractor {
    /// Human-readable summary of a `DecodingError` for log lines.
    static func decodingErrorDetail(_ error: Error) -> String {
        switch error {
        case let decodingError as DecodingError:
            switch decodingError {
            case let .keyNotFound(key, context):
                "Missing key '\(key.stringValue)' at \(context.codingPath.map(\.stringValue).joined(separator: "."))"
            case let .typeMismatch(type, context):
                "Type mismatch: expected \(type) at \(context.codingPath.map(\.stringValue).joined(separator: "."))"
            case let .valueNotFound(type, context):
                "Null value for \(type) at \(context.codingPath.map(\.stringValue).joined(separator: "."))"
            case let .dataCorrupted(context):
                "Data corrupted at \(context.codingPath.map(\.stringValue).joined(separator: ".")): \(context.debugDescription)"
            @unknown default:
                "Unknown decoding error"
            }
        default:
            error.localizedDescription
        }
    }
}

package extension LLMJSONExtractor {
    /// The kind and coding path of a `DecodingError`, without its debug
    /// description, which can quote the payload: safe for the public part of
    /// a log line. Path components that are dictionary keys come from the
    /// payload, so they show as `<key>`; schema keys show by name and array
    /// indices as `[n]`.
    static func decodingErrorSummary(_ error: Error) -> String {
        guard let decodingError = error as? DecodingError else {
            return "not a decoding error"
        }
        // Schema keys come from the decoded type's own `CodingKeys`; Foundation's
        // internal key types (leading underscore) carry array indices and
        // dictionary keys, and a dictionary key is payload.
        func component(_ key: any CodingKey) -> String {
            guard String(describing: type(of: key)).hasPrefix("_") else { return key.stringValue }
            return key.intValue.map { "[\($0)]" } ?? "<key>"
        }
        func path(_ context: DecodingError.Context) -> String {
            let joined = context.codingPath.map(component).joined(separator: ".")
            return joined.isEmpty ? "the top level" : joined
        }
        switch decodingError {
        case let .keyNotFound(key, context):
            return "missing key '\(key.stringValue)' at \(path(context))"
        case let .typeMismatch(type, context):
            return "type mismatch: expected \(type) at \(path(context))"
        case let .valueNotFound(type, context):
            return "null value for \(type) at \(path(context))"
        case let .dataCorrupted(context):
            return "data corrupted at \(path(context))"
        @unknown default:
            return "unknown decoding error"
        }
    }
}
