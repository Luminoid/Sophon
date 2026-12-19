# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- **Compare Models** in the Example app lets you search current models offline, sort prices and context windows, and compare two models side by side without an API key.
- Gemini Helium is available as a free-tier preset and through the Gemini model feed. Mistral 5 Nano and Flash are paid preview presets. Update exhaustive switches over `GeminiModel` and `MistralModel` for the new cases.
- `LLMSupportedProvider.models(from:)` now shows optional display names for downloaded models. Existing feeds and saved IDs keep working. Older apps can still read the ID lists.

### Fixed

- Stored `qwen3.5-plus` selections now follow [QwenCloud's recommended replacement](https://docs.qwencloud.com/changelog/model-deprecations/qwen3.5-legacy-models), `qwen3.8-flash`. The separate `qwen-plus` alias still resolves to `qwen3.7-plus`.
- Groq's free access description now names the two eligible GPT-OSS presets and their per-minute and daily limits.

## [0.3.0] - 2026-12-17

Sophon now supports Gemini, OpenAI-compatible services and Claude through one interface for chat, structured output, image input and model discovery. Existing Gemini apps can keep importing `SophonGemini`.

### Added

- `SophonOpenAI` supports OpenAI’s Responses API and Chat Completions, with presets for OpenAI, Groq, Mistral, OpenRouter, DeepSeek, Qwen, GLM, Kimi and Doubao. `SophonAnthropic` supports Claude’s Messages API.
- `LLMClient` provides `generateStructured`, `generateText`, `generateReply` and `listModels`. Append the assistant message returned by `generateReply` to preserve conversation context. Handle errors across providers with `LLMClientError.kind`.
- Model catalogs expose pricing, free access, capabilities, retirement dates and recommended defaults. New presets include Gemini 4 Carbon, Hydrogen and Neon.
- `LLMSupportedProvider` offers app imports for Gemini, OpenAI, Groq, DeepSeek, Doubao and both regions of GLM and Kimi. `LLMModelFeed` lets apps fetch new model IDs from trusted HTTPS JSON on demand and reuse the last successful download offline.
- `SophonLog` reports request timing, retries and token usage. Private debug details can include provider errors and excerpts from failed responses.
- The Example app adds a provider picker, separate regional credentials, manual catalog refresh and image input. Chat keeps history across model changes and starts fresh when the provider, region or key changes.

### Changed

- Gemini now defaults to 3.8 Flash and falls back to 3.5 Flash-Lite. Both previously used 3.1 Flash-Lite. The default catalog now uses `GeminiModel.current` and resolves older selections to available successors.
- `GeminiContent.role` is now `LLMRole?`. Use `.assistant` for a model reply. `GeminiGenerationConfig.temperature` is now `Double?` and is omitted for unsupported models and custom IDs.
- `GeminiError.invalidResponse` carries a reason. `rateLimited` and `serverError` carry details. Match server errors with `case let .serverError(code, _)`.
- Update exhaustive switches over `GeminiError`, `GeminiModel`, `SophonLogLevel` and `SophonKeychain.KeychainError`.
- Cancellation throws `CancellationError`. Gemini distinguishes daily quota exhaustion from temporary rate limits. The default retry policy stops when the server requests a wait longer than `maxDelay`.
- `LLMJSONExtractor.extractOutermostBraces(from:)` can return an incomplete JSON fragment for repair where it previously returned `nil`.
- Keychain saves reject empty keys. `SophonKeychain.delete(account:)` and `deleteAPIKey()` now return a Boolean indicating whether the key is gone.

### Deprecated

- Replace `SophonKeychain.load(account:)` with `try SophonKeychain.read(account:)` to distinguish a missing key from an inaccessible Keychain.
- Use `retriesWithFallbackModelWhenRetired` in place of `retriesWithFallbackModelOn404`. Read `fallbackImageDimension` and `fallbackCompressionQuality` from `LLMImageEncoder`.

### Removed

- Replace `GeminiClientConfiguration.logHandler`, `SophonLogHandler` and `SophonLog.defaultHandler` with `SophonLog.handler`. The handler runs on the emitting thread and receives private details directly.
- Read configuration from `GeminiAPIClient.configuration` in place of `GeminiModelStore.configuration`. Move calls to `GeminiAPIClient.retryAfterSeconds(from:cap:)` to `LLMHTTP.retryAfterSeconds(from:cap:)`.

### Fixed

- Custom Gemini selections accept surrounding whitespace and a leading `models/`. Resetting to a custom fallback now saves its model ID.
- Gemini preserves the saved model when a request pins a different retired model or a response arrives after cancellation.
- Replacing an API key no longer deletes the saved key before the update succeeds.
- Gemini requests block redirects to a different origin.
- Image resizing now enforces pixel limits on high-resolution images regardless of display scale.

## [0.2.0] - 2026-09-06

### Added

- `GeminiModel` presets for Gemini 3.5 Flash-Lite, 3.6 Flash, 3.7 Flash, and 3.8 Flash (all free-tier). Stored 3 Flash Preview selections resolve to 3.6 Flash and 3.1 Flash-Lite to 3.5 Flash-Lite.

### Fixed

- `LLMDecoding.int` no longer traps on out-of-range values; non-finite doubles are rejected and confidence is clamped to 0...1.

## [0.1.0] - 2026-07-14

Initial release: a shared Gemini kernel extracted from three production iOS apps that previously each carried it as copy-pasted code.

### Added

- `SophonCore`: `LLMDecoding` lenient decoders, `LLMJSONExtractor` (markdown-fence stripping, outermost-brace extraction, truncated-JSON repair, decoding-error formatting), `SophonKeychain` (account-parameterized), `SophonLogger` pluggable log handler (os.Logger default).
- `SophonGemini`: `GeminiAPIClient` (per-attempt request variants, Retry-After honoring, jitter, same-call 404 model fallback, truncated-JSON recovery, multi-turn, injectable URLSession), `GeminiClientConfiguration` (per-app keychain account, defaults keys, catalog, timeouts, retry policy, log handler), `GeminiRetryPolicy` with `.default` and `.minimal` presets plus per-call override, `generateStructured` / `generateText` conveniences, union `GeminiModel` catalog with successor-map resolution in `GeminiModelStore`, unified `GeminiError`, availability/masked-key helpers, UIKit-gated image encoding.
- Localized error copy (en, es, zh-Hans, zh-Hant) resolved from the package bundle. Shipped as classic `.lproj/Localizable.strings`: command-line SwiftPM copies `.xcstrings` raw without compiling, which breaks `String(localized:bundle:)` under `swift test`.
- 110 tests: client and decoding behavior, both retry-policy presets, model-store resolution matrix, media-before-text part ordering, `propertyOrdering` schema encoding, image-encoder pixel cap and ordering, string-catalog resolution lock.
- Example app (`Example/`, XcodeGen-generated): API key and model settings, schema-constrained structured output, multi-turn chat, and the offline JSON extractor.

[Unreleased]: https://github.com/Luminoid/Sophon/compare/0.3.0...HEAD
[0.3.0]: https://github.com/Luminoid/Sophon/compare/0.2.0...0.3.0
[0.2.0]: https://github.com/Luminoid/Sophon/compare/0.1.0...0.2.0
[0.1.0]: https://github.com/Luminoid/Sophon/releases/tag/0.1.0
