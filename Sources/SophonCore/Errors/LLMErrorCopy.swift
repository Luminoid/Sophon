//
//  LLMErrorCopy.swift
//  SophonCore
//
//  User-facing copy for the error cases every provider shares (parse failures,
//  rate limits, transport errors, ...), resolved once from SophonCore's own
//  string bundle so the provider targets only carry their provider-flavored
//  lines. Classic `.lproj/Localizable.strings`, like the provider targets.
//

import Foundation

/// The localized sentences every provider's errors share. A sentence that
/// carries a value (a wait, a system detail) is a static function instead
/// of a case.
public enum LLMErrorCopy: Sendable {
    case invalidResponse
    case imageEncodingFailed
    case emptyInput
    case responseTruncated
    case requestTooLarge
    case apiKeyInaccessible

    /// The localized sentence for the case.
    public var text: String {
        switch self {
        case .invalidResponse:
            String(localized: "llm.error.invalidResponse", bundle: .module)
        case .imageEncodingFailed:
            String(localized: "llm.error.imageEncodingFailed", bundle: .module)
        case .emptyInput:
            String(localized: "llm.error.emptyInput", bundle: .module)
        case .responseTruncated:
            String(localized: "llm.error.responseTruncated", bundle: .module)
        case .requestTooLarge:
            String(localized: "llm.error.requestTooLarge", bundle: .module)
        case .apiKeyInaccessible:
            String(localized: "llm.error.apiKeyInaccessible", bundle: .module)
        }
    }

    /// The rate-limit sentence. With a wait of at least a second (pass the
    /// error's `detail?.retryAfter`) it names the wait, rounded up to whole
    /// seconds in localized units: "Too many requests. Try again in 1 minute,
    /// 30 seconds." Without one, or with less than a second, it is the
    /// generic "Too many requests. Please wait and try again."
    public static func rateLimited(retryAfter: TimeInterval? = nil) -> String {
        guard let retryAfter, retryAfter.isFinite, retryAfter >= 1 else {
            return String(localized: "llm.error.rateLimited", bundle: .module)
        }
        // Capped like `LLMErrorDetail.retryAfter` (an hour), so two units say any wait exactly.
        let seconds = Int(min(retryAfter, LLMRetryPolicy.delayCeiling).rounded(.up))
        let wait = Duration.seconds(seconds).formatted(
            .units(allowed: [.hours, .minutes, .seconds], width: .wide, maximumUnitCount: 2).locale(copyLocale)
        )
        return String(format: String(localized: "llm.error.rateLimitedRetryAfter", bundle: .module), wait)
    }

    /// "Network error (<detail>)", for a transport failure whose system
    /// description is worth showing.
    public static func networkError(detail: String) -> String {
        String(format: String(localized: "llm.error.networkErrorDetail", bundle: .module), detail)
    }

    /// The language the copy resolved in, for a value formatted into a
    /// sentence: the `.lproj` the bundle picks its strings from. It differs
    /// from `Locale.current` when the app runs in a language Sophon ships no
    /// copy for, and a wait spelled in the user's language inside an English
    /// sentence reads as a bug. `Locale.current` when the lookup finds none.
    private static var copyLocale: Locale {
        let folder = Bundle.module.url(forResource: "Localizable", withExtension: "strings")?.deletingLastPathComponent()
        guard let folder, folder.pathExtension == "lproj" else { return .current }
        return Locale(identifier: folder.deletingPathExtension().lastPathComponent)
    }
}
