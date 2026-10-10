//
//  LLMJSONExtractor.swift
//  SophonCore
//
//  Extraction and repair of JSON embedded in LLM text output: markdown fences,
//  leading and trailing prose, and truncation cut-offs. Scans UTF-8 bytes:
//  every structural character is ASCII and never occurs inside a multi-byte
//  sequence, while a `Character` scan would fuse a quote with a following
//  combining mark and read "\r\n" as one unit. Every cut therefore lands on a
//  character boundary, and the result is valid UTF-8 whenever the input was.
//

import Foundation

/// Finds and repairs the JSON in a model's text output.
public enum LLMJSONExtractor {
    /// Strip markdown fences and leading/trailing prose around a JSON payload.
    /// A payload cut off mid-structure comes back from its opening bracket on,
    /// so it reaches `repairTruncatedJSON` without the prose before it; text
    /// with no bracket at all comes back trimmed, fences removed.
    public static func extractJSON(from text: String) -> String {
        var result = text.trimmingCharacters(in: .whitespacesAndNewlines)

        if result.hasPrefix("```json") {
            result = String(result.dropFirst(7))
        } else if result.hasPrefix("```") {
            result = String(result.dropFirst(3))
        }
        if result.hasSuffix("```") {
            result = String(result.dropLast(3))
        }
        result = result.trimmingCharacters(in: .whitespacesAndNewlines)

        return extractOutermostBraces(from: result) ?? result
    }

    /// Extract the outermost balanced `{...}` or `[...]` from mixed text, honoring
    /// string literals and escapes. Prose can carry brackets of its own, some
    /// of them valid JSON ("Per the guide [1], the result is {...}"), others
    /// never closed ("see [docs"), so the first few openers are all tried.
    /// A balanced candidate is never looked inside. An opener that never
    /// closes is either a truncated payload or a stray bracket in the prose,
    /// so the scan goes on from the byte after it. The winner, in order:
    /// the earliest unclosed candidate (from its opener to the end of the
    /// text) that `repairTruncatedJSON` turns into valid JSON and that is
    /// longer than every balanced candidate that parsed, so a truncated
    /// payload reaches the repair step whole even behind a bracket in the
    /// prose (`Note [see: {"a": "tr`); else the largest balanced candidate
    /// that parses, the earlier one on a tie; else the first balanced
    /// candidate; else the first unclosed one. Returns nil when the text
    /// holds no `{` or `[`.
    public static func extractOutermostBraces(from text: String) -> String? {
        let bytes = Array(text.utf8)
        var firstBalanced: Range<Int>?
        var largestParsed: Range<Int>?
        var unclosedStarts: [Int] = []
        var candidates = 0
        var cursor = 0

        while cursor < bytes.count, candidates < maxCandidates {
            guard let start = bytes[cursor...].firstIndex(where: { $0 == Byte.openBrace || $0 == Byte.openBracket }) else { break }
            candidates += 1
            guard let end = balancedEnd(in: bytes, from: start) else {
                unclosedStarts.append(start)
                cursor = start + 1
                continue
            }
            let range = start ..< end + 1
            // The whole input is one structure: the decoder validates it next, no need to parse twice.
            if range.count == bytes.count { return text }
            if range.count > largestParsed?.count ?? 0, parses(bytes[range]) {
                largestParsed = range
            }
            if firstBalanced == nil { firstBalanced = range }
            cursor = end + 1
        }

        for start in unclosedStarts where bytes.count - start > largestParsed?.count ?? 0 {
            if let candidate = String(bytes: bytes[start...], encoding: .utf8),
               let repaired = repairTruncatedJSON(candidate), parses(repaired.utf8) {
                return candidate
            }
        }
        if let range = largestParsed ?? firstBalanced {
            return String(bytes: bytes[range], encoding: .utf8)
        }
        return unclosedStarts.first.flatMap { String(bytes: bytes[$0...], encoding: .utf8) }
    }

    /// Best-effort repair of JSON cut off mid-structure: closes a dangling
    /// string (dropping an escape the cut left incomplete), drops a last
    /// member the cut left unusable (a trailing comma, a key with no value or
    /// a bare colon, a half-written literal or number), then appends the
    /// unbalanced closing braces/brackets. Returns nil when there is nothing
    /// to repair.
    public static func repairTruncatedJSON(_ text: String) -> String? {
        var bytes = Array(text.utf8)
        // Each open container's closer, and where its last member starts: the
        // opener itself or the comma after the member before.
        var stack: [(closer: UInt8, memberStart: Int)] = []
        var inString = false
        var escaped = false
        var stringStart = 0
        for (index, byte) in bytes.enumerated() {
            if inString {
                if escaped {
                    escaped = false
                } else if byte == Byte.backslash {
                    escaped = true
                } else if byte == Byte.quote {
                    inString = false
                }
                continue
            }
            switch byte {
            case Byte.quote:
                inString = true
                stringStart = index
            case Byte.openBrace: stack.append((Byte.closeBrace, index))
            case Byte.openBracket: stack.append((Byte.closeBracket, index))
            case Byte.closeBrace, Byte.closeBracket: if stack.last?.closer == byte { stack.removeLast() }
            case Byte.comma: if !stack.isEmpty { stack[stack.count - 1].memberStart = index }
            default: break
            }
        }
        guard inString || !stack.isEmpty else { return nil }

        if inString {
            bytes.removeSubrange(incompleteEscapeStart(in: bytes, stringStart: stringStart) ..< bytes.count)
            bytes.append(Byte.quote)
        } else {
            while let last = bytes.last, Byte.whitespace.contains(last) {
                bytes.removeLast()
            }
        }
        if let open = stack.last, isCutShortMember(bytes[(open.memberStart + 1)...], inObject: open.closer == Byte.closeBrace) {
            // A comma goes with the member after it; an opener stays.
            let cut = bytes[open.memberStart] == Byte.comma ? open.memberStart : open.memberStart + 1
            bytes.removeSubrange(cut ..< bytes.count)
        }
        while let closer = stack.popLast() {
            bytes.append(closer.closer)
        }
        return String(bytes: bytes, encoding: .utf8)
    }

    // MARK: - Helpers

    /// Openers tried before giving up on finding a candidate that parses.
    private static let maxCandidates = 8

    private enum Byte {
        static let openBrace = UInt8(ascii: "{")
        static let closeBrace = UInt8(ascii: "}")
        static let openBracket = UInt8(ascii: "[")
        static let closeBracket = UInt8(ascii: "]")
        static let quote = UInt8(ascii: "\"")
        static let backslash = UInt8(ascii: "\\")
        static let comma = UInt8(ascii: ",")
        static let colon = UInt8(ascii: ":")
        static let minus = UInt8(ascii: "-")
        static let letterU = UInt8(ascii: "u")
        static let whitespace: Set<UInt8> = [0x20, 0x0A, 0x0D, 0x09]
        static let digits = Set(UInt8(ascii: "0") ... UInt8(ascii: "9"))
        /// The bytes a number holds besides its digits.
        static let numberMarks: Set<UInt8> = [UInt8(ascii: "."), UInt8(ascii: "e"), UInt8(ascii: "E"), UInt8(ascii: "+"), UInt8(ascii: "-")]
    }

    private static func parses(_ bytes: some Sequence<UInt8>) -> Bool {
        (try? JSONSerialization.jsonObject(with: Data(bytes))) != nil
    }

    /// Index of the byte that closes the structure opened at `start`, or nil
    /// when the text ends first.
    private static func balancedEnd(in bytes: [UInt8], from start: Int) -> Int? {
        let open = bytes[start]
        let close = open == Byte.openBrace ? Byte.closeBrace : Byte.closeBracket
        var depth = 0
        var inString = false
        var escaped = false

        for index in start ..< bytes.count {
            let byte = bytes[index]
            if escaped { escaped = false; continue }
            if byte == Byte.backslash, inString { escaped = true; continue }
            if byte == Byte.quote { inString.toggle(); continue }
            guard !inString else { continue }
            if byte == open {
                depth += 1
            } else if byte == close {
                depth -= 1
                if depth == 0 { return index }
            }
        }
        return nil
    }

    /// Where the string that opens at `stringStart` and runs to the end of
    /// `bytes` must be cut before its closing quote is appended: at a
    /// backslash the cut left dangling or a `\u` escape it left short of four
    /// hex digits, and before a high surrogate that lost its low half;
    /// `bytes.count` when the string's content is whole.
    private static func incompleteEscapeStart(in bytes: [UInt8], stringStart: Int) -> Int {
        var index = stringStart + 1
        // A complete `\uD800`-`\uDBFF` escape is invalid JSON on its own until its low surrogate follows.
        var pendingHighSurrogate: Int?
        while index < bytes.count {
            guard bytes[index] == Byte.backslash else {
                pendingHighSurrogate = nil
                index += 1
                continue
            }
            guard index + 1 < bytes.count else { return pendingHighSurrogate ?? index }
            guard bytes[index + 1] == Byte.letterU else {
                pendingHighSurrogate = nil
                index += 2
                continue
            }
            let digits = bytes[(index + 2) ..< min(index + 6, bytes.count)]
            guard let value = hexValue(of: digits) else {
                // Not hex: malformed rather than cut short, so leave it to the decoder.
                pendingHighSurrogate = nil
                index += 2
                continue
            }
            guard digits.count == 4 else { return pendingHighSurrogate ?? index }
            pendingHighSurrogate = (0xD800 ... 0xDBFF).contains(value) ? index : nil
            index += 6
        }
        return pendingHighSurrogate ?? bytes.count
    }

    /// The value of up to four ASCII hex digits; nil when any byte is not one.
    private static func hexValue(of digits: ArraySlice<UInt8>) -> Int? {
        var value = 0
        for digit in digits {
            guard let nibble = Int(String(UnicodeScalar(digit)), radix: 16) else { return nil }
            value = value * 16 + nibble
        }
        return value
    }

    /// Whether `member`, the text after an open container's last opener or
    /// comma, is what a cut leaves of a member: nothing at all (a trailing
    /// comma), a key with no value or with only its colon, or a literal or
    /// number cut short. A complete member stays, and so does anything else
    /// that does not parse (prose, a malformed value): dropping it would
    /// turn a bracket in prose into an empty container that parses.
    private static func isCutShortMember(_ member: ArraySlice<UInt8>, inObject: Bool) -> Bool {
        var rest = member.drop(while: Byte.whitespace.contains)
        guard !rest.isEmpty else { return true }
        let wrapped = [inObject ? Byte.openBrace : Byte.openBracket] + member + [inObject ? Byte.closeBrace : Byte.closeBracket]
        guard !parses(wrapped) else { return false }
        if inObject {
            guard rest.first == Byte.quote, let keyEnd = closingQuote(in: rest) else { return false }
            rest = rest[(keyEnd + 1)...].drop(while: Byte.whitespace.contains)
            guard let colon = rest.first else { return true }
            guard colon == Byte.colon else { return false }
            rest = rest.dropFirst().drop(while: Byte.whitespace.contains)
            guard !rest.isEmpty else { return true }
        }
        return isScalarPrefix(rest)
    }

    /// Index of the quote that closes the string opening at `string`'s first byte; nil when none does.
    private static func closingQuote(in string: ArraySlice<UInt8>) -> Int? {
        var escaped = false
        for index in string.indices.dropFirst() {
            if escaped {
                escaped = false
            } else if string[index] == Byte.backslash {
                escaped = true
            } else if string[index] == Byte.quote {
                return index
            }
        }
        return nil
    }

    /// Whether `token` is the start of `true`, `false`, `null`, or a number.
    private static func isScalarPrefix(_ token: ArraySlice<UInt8>) -> Bool {
        if ["true", "false", "null"].contains(where: { $0.utf8.starts(with: token) }) { return true }
        guard let first = token.first, first == Byte.minus || Byte.digits.contains(first) else { return false }
        return token.allSatisfy { Byte.digits.contains($0) || Byte.numberMarks.contains($0) }
    }
}
