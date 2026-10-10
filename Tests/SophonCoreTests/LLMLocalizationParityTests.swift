//
//  LLMLocalizationParityTests.swift
//  SophonCoreTests
//
//  Every target ships the same keys in all four locales, with the same
//  placeholders and no empty value. Reads the `.strings` files from the
//  source tree, so it covers all four targets from one suite.
//

import Foundation
import Testing

struct LLMLocalizationParityTests {
    private static let locales = ["en", "es", "zh-Hans", "zh-Hant"]

    /// `Sources/`, three levels up from this file.
    private static let sources = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Sources")

    private static func strings(target: String, locale: String) throws -> [String: String] {
        let url = sources.appendingPathComponent("\(target)/Resources/\(locale).lproj/Localizable.strings")
        let text = try String(contentsOf: url, encoding: .utf8)
        var entries: [String: String] = [:]
        for line in text.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("\"") else { continue }
            let match = try #require(
                trimmed.wholeMatch(of: /"((?:[^"\\]|\\.)+)"\s*=\s*"((?:[^"\\]|\\.)*)";/),
                "\(target)/\(locale): cannot parse the line \(trimmed)"
            )
            let key = String(match.1)
            #expect(entries[key] == nil, "\(target)/\(locale): duplicate key \(key)")
            entries[key] = String(match.2)
        }
        return entries
    }

    /// The format specifiers in a value, in order ("%@", "%d", "%1$@").
    private static func placeholders(in value: String) -> [String] {
        value.matches(of: /%(?:\d+\$)?(?:@|d|lld|f)/).map { String($0.0) }
    }

    @Test(arguments: ["SophonCore", "SophonGemini", "SophonOpenAI", "SophonAnthropic"])
    func `Every locale carries the same keys and placeholders`(target: String) throws {
        let english = try Self.strings(target: target, locale: "en")
        #expect(!english.isEmpty)

        for locale in Self.locales {
            let translated = try Self.strings(target: target, locale: locale)
            #expect(Set(translated.keys) == Set(english.keys), "\(target)/\(locale): keys differ from en")
            for (key, value) in translated {
                #expect(!value.isEmpty, "\(target)/\(locale): \(key) is empty")
                #expect(
                    Self.placeholders(in: value) == Self.placeholders(in: english[key] ?? ""),
                    "\(target)/\(locale): placeholders of \(key) differ from en"
                )
                if locale != "en", value.count > 12 {
                    #expect(value != english[key], "\(target)/\(locale): \(key) is still in English")
                }
            }
        }
    }

    @Test(arguments: ["SophonCore", "SophonGemini", "SophonOpenAI", "SophonAnthropic"])
    func `Every key a target ships is one its sources look up`(target: String) throws {
        let keys = try Self.strings(target: target, locale: "en").keys
        let directory = Self.sources.appendingPathComponent(target)
        let enumerator = try #require(FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil))
        var code = ""
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            code += try String(contentsOf: url, encoding: .utf8)
        }
        for key in keys {
            #expect(code.contains("\"\(key)\""), "\(target): \(key) is shipped but never looked up")
        }
    }
}
