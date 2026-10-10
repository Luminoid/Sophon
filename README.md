# Sophon

[![Swift](https://img.shields.io/badge/Swift-6.2-orange.svg)](https://swift.org)
[![Platforms](https://img.shields.io/badge/platforms-iOS%2018%2B%20%7C%20macOS%2015%2B%20%7C%20Mac%20Catalyst%2018%2B-blue.svg)](Package.swift)
[![Release](https://img.shields.io/github/v/release/Luminoid/Sophon)](https://github.com/Luminoid/Sophon/releases/latest)
[![CI](https://github.com/Luminoid/Sophon/actions/workflows/ci.yml/badge.svg)](https://github.com/Luminoid/Sophon/actions/workflows/ci.yml)
[![License](https://img.shields.io/badge/license-MIT-green.svg)](LICENSE)

LLM client for Swift. Sophon is a Swift Package for iOS 18+, macOS 15+, and Mac Catalyst that talks to Google Gemini, OpenAI and every OpenAI-compatible endpoint (Groq, Mistral, OpenRouter, DeepSeek, Qwen, GLM, Kimi, Doubao), and Anthropic's Claude through one kernel: schema-constrained structured output written once and encoded in each provider's dialect, configurable retry policies, model catalogs that carry lifecycle and free-tier metadata and fall back automatically when a provider retires a model, live model listing, and lenient decoding for the JSON that LLMs actually return. The request/retry/decoding kernel was extracted from three production iOS apps that each carried it as copy-pasted code, and it ships in all three today (see [Used in](#used-in)).

> 智子, the proton-sized intelligence from *The Three-Body Problem*: it observes and reports.

## Targets

| Product | Depends on | Contents |
|---------|-----------|----------|
| `SophonCore` | nothing | `LLMSchema` (one schema, two dialects), `LLMMessage` / `LLMPart`, `LLMRetryPolicy` + `LLMRetryLoop` + `LLMHTTP`, `LLMModelPreset` / `LLMModelInfo` / `LLMModelStore` / `LLMCatalogAudit`, `LLMProviderConfiguration` (key + availability helpers), the `LLMClient` protocol, `LLMClientError` with its provider-neutral `kind`, `LLMErrorCopy` (the error copy every provider shares), `LLMDecoding` (lenient LLM JSON decoding), `LLMJSONExtractor` (fence stripping, payload extraction, truncation repair), `SophonKeychain`, `SophonLog`, UIKit-gated `LLMImageEncoder` |
| `SophonGemini` | `SophonCore` | `GeminiAPIClient`, `GeminiClientConfiguration`, `GeminiModel` catalog, `GeminiError`, Gemini request/response DTOs |
| `SophonOpenAI` | `SophonCore` | `OpenAICompatibleClient` (Responses API and Chat Completions), `OpenAIEndpoint`, `OpenAIError`, catalogs + endpoint presets for OpenAI, Groq, Mistral, OpenRouter, DeepSeek, Qwen, GLM, Kimi, Doubao |
| `SophonAnthropic` | `SophonCore` | `AnthropicAPIClient`, `AnthropicClientConfiguration`, `AnthropicModel` catalog, `AnthropicError`, Messages API DTOs |

Platforms: iOS 18+, Mac Catalyst 18+, macOS 15+ (Foundation surface only; image encoding is `#if canImport(UIKit)`). On macOS outside Mac Catalyst the API key lives in the login keychain. `SophonCore` ships a privacy manifest for its `UserDefaults` use.

## Installation

Add to your `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/Luminoid/Sophon.git", from: "0.3.0"),
]
```

Sophon is listed on the [Swift Package Index](https://swiftpackageindex.com/Luminoid/Sophon), which hosts the DocC API reference for [SophonCore](https://swiftpackageindex.com/Luminoid/Sophon/documentation/sophoncore), [SophonGemini](https://swiftpackageindex.com/Luminoid/Sophon/documentation/sophongemini), [SophonOpenAI](https://swiftpackageindex.com/Luminoid/Sophon/documentation/sophonopenai), and [SophonAnthropic](https://swiftpackageindex.com/Luminoid/Sophon/documentation/sophonanthropic).

## Usage

Each app defines one configuration and one shared client per provider it ships. Only the Keychain account is required; Sophon supplies the model defaults (see [Letting Sophon choose models](#letting-sophon-choose-models)).

```swift
import SophonGemini

extension GeminiClientConfiguration {
    static let myApp = GeminiClientConfiguration(keychainAccount: "com.myapp.geminiAPIKey")
}

extension GeminiAPIClient {
    static let shared = GeminiAPIClient(configuration: .myApp)
}
```

OpenAI-compatible providers share one client type; the catalog picks the endpoint, and providers with a China split take a region:

```swift
import SophonOpenAI

extension DeepSeekClientConfiguration {
    static let myApp = DeepSeekClientConfiguration(keychainAccount: "com.myapp.deepSeekAPIKey")
}

extension QwenClientConfiguration {
    static let myApp = QwenClientConfiguration(
        keychainAccount: "com.myapp.qwenAPIKey",
        endpoint: QwenModel.endpoint(region: .china)
    )
}

let deepSeek = DeepSeekAPIClient(configuration: .myApp)
let qwen = QwenAPIClient(configuration: .myApp)
```

Claude:

```swift
import SophonAnthropic

let claude = AnthropicAPIClient(configuration: AnthropicClientConfiguration(keychainAccount: "com.myapp.anthropicAPIKey"))
```

One-call structured generation is the same call on every client. The schema is written once; each client encodes it in its provider's dialect (Gemini `responseSchema`, OpenAI strict `json_schema` or `json_object`, Anthropic `output_config`):

```swift
struct Extraction: Decodable { let title: String }

let result = try await GeminiAPIClient.shared.generateStructured(
    Extraction.self,
    label: "extract",
    prompt: promptText,
    schema: .object(properties: ["title": .string()], required: ["title"])
)
```

Multi-turn plain text:

```swift
let reply = try await claude.generateText(
    label: "followUp",
    contents: [
        LLMMessage(parts: [.text("You are a botanist.")], role: .system),
        LLMMessage(parts: [.text("Is my monstera overwatered?")], role: .user),
    ]
)
```

Image-heavy flows use the closure-based `send` so retries can re-encode smaller images and swap models:

```swift
let result = try await client.send(MyResult.self, label: "identify") { variant in
    let parts = try await client.encodeImages(images, variant: variant)
    return try client.buildRequest(parts: parts, promptText: prompt, apiKey: apiKey, modelID: variant.modelID, responseSchema: schema)
}
```

Apps that let users pick a provider hold `any LLMClient`; it covers `generateStructured`, `generateText`, `listModels()`, and the current model ID, with the same defaulted arguments as the concrete clients. Whatever the provider, a thrown `LLMClientError` has a `kind` (`.invalidAPIKey`, `.rateLimited`, `.insufficientQuota`, `.modelRetired`, ...), so one `switch` decides what to tell the user. A rate-limit error's description names the wait the server asked for, and Gemini's daily free-tier cap is its own case (`dailyQuotaExceeded`, kind `.insufficientQuota`), never retried, since it lifts only at midnight Pacific time.

Requests to OpenAI's Responses API send `store: false`, so OpenAI keeps no copy of the response; set `storesResponses` on the configuration to opt back in.

## Letting Sophon choose models

Every catalog carries metadata (`info`: lifecycle with shutdown dates, free-tier membership, image input, and sampling support, plus generation, release date, pricing, and context window where the provider publishes them) and three adoption helpers, so an app can decide once how much to delegate:

```swift
// Explicit presets: the app owns the roster and updates it by hand.
availableModels: [.gemini35FlashLite, .gemini36Flash, .gemini38Flash]

// Every non-deprecated preset: a Sophon update adds new models and drops retired ones.
availableModels: GeminiModel.current

// Narrower rosters: by generation, free tier, or image support.
availableModels: GeminiModel.current(minimumGeneration: 3)
availableModels: GLMModel.currentFreeTier
availableModels: OpenAIModel.currentWithImageInput

// Omitted: Sophon's recommended default and fallback plus `current`.
defaultModel: .recommendedDefault
fallbackModel: .recommendedFallback
```

A stored selection outside the app's roster walks the catalog's `successor` chain (the provider's documented replacements) and only then falls back, so pruning presets never strands a user's stored choice. The roster always wins: a default or fallback outside `availableModels` resolves to an offered preset (the app's default when offered, else the first free-tier preset still served), so the client never runs a model the app's own picker can't show. A roster built with `current(minimumGeneration:)` can leave out the recommended fallback; the store then stands in an offered model. `.custom(id)` always passes through (as the preset it names, when the roster offers one, so the catalog's facts apply), and `listModels()` returns what the provider serves right now for pickers that want the live roster (`listFreeModels()` on OpenRouter). `LLMCatalogAudit.violations(in:)` checks a catalog's invariants, its dates read against the day the catalog was verified (`verifiedOn`); every Sophon catalog passes it in tests. `staleness(in:asOf:)` compares a catalog with today and `upcomingChanges(in:asOf:)` lists the shutdowns it already knows are coming, for an app that wants to warn ahead of one. Every catalog also exposes `keyHintURL`, where the user gets a key.

Recommended defaults today: Gemini 3.8 Flash (fallback 3.5 Flash-Lite), GPT-6 Luna (GPT-5.6 Luna), Claude Sonnet 5.5 (Haiku 5.5), Groq gpt-oss-120b, Mistral Small 4, OpenRouter Nemotron 3.5 Lightning (free), DeepSeek V4.1 Flash, Qwen 3.7 Flash (Qwen 3.8 Flash), GLM-4.7 Flash, Kimi K2.6, Doubao Seed 2.1 Lite. Where a provider has a permanent free tier, the recommended default is on it; OpenRouter's fallback is the paid `openrouter/auto` router on purpose, because its free roster rotates and the safety net must not.

## Free access

Users bring their own API key, so the out-of-box experience matters. As of 2026-10-10 (each catalog's `freeAccess` carries the same facts):

| Provider | Free access | Notes |
|----------|-------------|-------|
| Gemini ([pricing](https://ai.google.dev/gemini-api/docs/pricing)) | Permanent free tier | 3.x Flash and Flash-Lite models on an AI Studio key with no billing account; 3.1 Pro is paid-only, and the 2.5 models answer only projects that used them before 2026-09-18 |
| Groq ([limits](https://console.groq.com/docs/rate-limits)) | Permanent free plan | Every production model, for example gpt-oss-120b at 30 RPM, 1K RPD, 200K TPD; a payment method only to upgrade to the Developer tier |
| Mistral | Permanent free plan | Free mode (the default for new accounts): included monthly usage of every model within the limits on the console's Limits page; data may be used for training unless you opt out |
| OpenRouter ([limits](https://openrouter.ai/docs/api-reference/limits)) | Permanent free models | IDs ending in `:free`: 20 RPM, 50 RPD (1,000 RPD after a one-time $10 credit); the roster rotates |
| GLM ([pricing](https://docs.z.ai/guides/overview/pricing)) | Permanent free models | glm-4.7-flash and glm-4.6v-flash at a low, undocumented concurrency (glm-4.5-flash only on Z.ai) |
| Qwen ([quota](https://help.aliyun.com/zh/model-studio/new-free-quota)) | New-user quota | 1M tokens per model for 90 days, on the China site (Beijing) and the international site (Singapore) |
| Doubao | New-user quota | 500K tokens per model for new Volcengine Ark accounts; the data-sharing reward plan stopped its daily packs for Seed 2.1 Pro and Turbo on 2026-10-08 |
| DeepSeek ([pricing](https://api-docs.deepseek.com/quick_start/pricing)) | Trial credit | No documented signup credit; a granted balance, when an account has one, is spent first, and off-peak hours bill at half price |
| Kimi | Trial credit | ¥15 voucher on the China platform after real-name verification (mainland phone sign-ups), valid three months, not usable on kimi-k3; the international platform has no signup credit (a $1 minimum top-up, then a one-time $5 voucher once top-ups reach $5) |
| OpenAI ([pricing](https://developers.openai.com/api/docs/pricing)) | Trial credit | A rate-limited free trial tier for new accounts (no published amount); complimentary daily tokens for organizations that opt into data sharing, on GPT-5 and older models |
| Claude | Trial credit | A small free credit for new Console accounts (may require phone verification); usage is prepaid afterwards |

Not in the catalogs but reachable through `OpenAIEndpoint(...)` plus `.custom(id)`: SiliconFlow, Tencent Hunyuan, Baidu Qianfan, MiniMax, Xiaomi MiMo, NVIDIA NIM, and local servers.

## Retry policies

Retry behavior is a parameter, not a baked-in default. Set it per app in the configuration, or override per call.

| | `.default` | `.minimal` |
|---|---|---|
| Attempts | 3 | 3 |
| Backoff | 0.8s base, 6s cap, random jitter up to 20% | 1s base, 6s cap, no jitter |
| Server-named wait (`Retry-After` in seconds or as an HTTP date, Gemini's `retryDelay`) | taken when it is within the 6s cap; a longer one ends the call with the error it came with | ignored |
| Retired model | retries the call on the fallback model | fails the call |
| Transport failure | re-encodes images smaller | no re-encode |
| Oversized request (HTTP 413) | re-encodes images smaller, once, and only when the request builder can (the `generate*` conveniences take pre-encoded parts, so they fail at once instead of re-sending the same body) | fails the call |

Either way, a retired model persists a reset of the stored selection to `fallbackModel` (or to another model the roster offers, when the roster lacks the fallback or the fallback is the model that failed), so the user's next call succeeds. Gemini treats every 404 as a retired model; the OpenAI-compatible and Claude clients reset only when the error body names the model, so a mistyped base URL never touches the user's selection. When the model that failed is one a feature pinned itself, the stored selection stays as it is: the client reads the model from the request it sent and compares IDs whole. That call fails with `pinnedModelRetired` (kind `.pinnedModelRetired`), whose description says the selected model was not changed, and it is not retried on the fallback, since the request would name the same model again.

A retry sent before the time the server named is refused again, which is why `.default` stops there instead of waiting out a shortened delay; the error it throws carries the wait (`detail.retryAfter`), and its description names it ("Too many requests. Try again in 37 seconds."). The policy is a plain value, so an app picks its own trade-off for every call or for one:

```swift
var policy = LLMRetryPolicy.default
policy.maxDelay = 15                                   // wait out server-named waits up to 15s, stop beyond that
// policy.stopsWhenServerDelayExceedsMaxDelay = false  // or: cut any wait to maxDelay and retry anyway

let configuration = GeminiClientConfiguration(keychainAccount: "gemini-api-key", retryPolicy: policy)

// A single call can override the configuration's policy, for example a background job that can wait a minute:
var patient = LLMRetryPolicy.default
patient.maxDelay = 60
let report = try await client.generateText(label: "nightly", contents: contents, retryPolicy: patient)
```

`maxDelay` also caps the policy's own backoff, but with three attempts at a 0.8s base that backoff never passes 1.6s, so in `.default` it decides only how long a server-named wait may be.

Every server error is retried except 501 and 505. A cancelled call throws `CancellationError`, whichever step it was in, and is never retried.

Every call ends in one log line: a `.notice` on success, an `.error` summary on failure (see [Logging](#logging)).

## Logging

Sophon writes to the unified log through `os.Logger`, under the subsystem `dev.luminoid.sophon`, and never links a logging framework. The categories are `Core` (the retry loop, transport, decoding, and image encoding when called directly), `Gemini`, `OpenAI`, `Anthropic` (each client's own lines, including the loop's lines for its calls), and `Models` (model selection).

| Level | Written as | What Sophon logs there |
|---|---|---|
| `debug` | `.debug` | Raw model output on a decode failure and a refusal's text, both in the private part |
| `info` | `.info` | Retries about to happen, cancelled requests, model listings |
| `notice` | `.default` | One line per successful call; the swap to the fallback model; a server wait the policy will not take; a stored model that resolves to another one |
| `warning` | `.error` | Rate limits, truncated or refused responses, brace-repaired JSON, dropped images |
| `error` | `.error` | One summary per failed call, and each failure where it is classified |
| `fault` | `.fault` | Unused so far |

Two settings, both safe to change from any thread:

- `SophonLog.minimumLevel` (default `.info`) decides what is written. Values above `.error` clamp to `.error`, so errors and faults always reach the unified log.
- `SophonLog.handler` receives every written entry (`SophonLogEntry`: timestamp, level, category, public message, private detail, file, line) in addition to the unified log, never instead of it. Use it to forward Sophon's lines to your own log store or crash reporter.

```swift
import SophonCore

// Once at launch, before the first Sophon call.
SophonLog.minimumLevel = .debug
SophonLog.handler = { entry in
    MyLogStore.append(
        level: entry.level.rawValue,
        category: "Sophon/\(entry.category)",
        message: entry.message,
        privateDetail: entry.privateDetail
    )
}
```

A success line names the provider, label, model, elapsed time, HTTP status, the attempt count when it retried, the provider's request ID (Claude's `request-id` header, `x-request-id` on OpenAI and most compatible endpoints, Gemini's `responseId`), and the token counts the response reported. A failure summary adds the error kind (with the `invalidResponse` reason), the request size, and the wait the server asked for; truncation warnings name the output-token limit and the usage.

Message text is public: static text, provider and model IDs, labels, HTTP statuses, error kinds and codes, counts, durations, sizes, and request IDs. Anything that could carry user content goes to the private part, which the unified log redacts in field logs: a provider's error message (it can quote the request), an error body Sophon does not recognize, model output, and an error's full description. An attached error contributes its type and case, or its domain and code, to the public text, never `localizedDescription`. No line carries an API key, public or private: a rejected key is logged by the provider's error type and code only, because providers echo part of the key in the message.

Watch it live with `log stream --level debug --predicate 'subsystem == "dev.luminoid.sophon"'`.

## Error copy

`GeminiError`, `OpenAIError`, and `AnthropicError` descriptions resolve from localized strings (en, es, zh-Hans, zh-Hant) with app-neutral wording: provider-flavored lines live in each provider target, and the cases every provider shares (parse failure, rate limit, network error, image encoding, empty input, truncation, oversized request, locked Keychain) come from `LLMErrorCopy` in `SophonCore`. The OpenAI-compatible copy names the endpoint ("Groq API key not set"). A key the Keychain refuses to read (device locked) is `apiKeyInaccessible`, not "API key not set"; `configuration.apiKeyStatus()` tells the two apart. Descriptions that carry a detail (the provider's message, a status code, a model ID) place it inside the sentence in every locale. Apps that want feature-specific copy ("Gemini returned a trip we couldn't read") map the cases at their feature layer. For a bug report, `invalidResponse` carries an `LLMInvalidResponseReason` (the body was not the provider's shape, generation stopped early, no text came back, the text did not match the schema, the response was not HTTP, or the model listing could not be read), and `rateLimited` and `serverError` carry an `LLMErrorDetail` with the provider's own message, the wait it asked for, and its request ID; every error type exposes both through `LLMClientError` as `invalidResponseReason` and `detail`. The provider's message is not localized and may quote the request, so keep it out of user-facing copy.

## Example App

The `Example/` directory contains a small iOS catalog app exercising the package end to end: a provider list (all fourteen endpoints, grouped by how each can be used for free; the China and international sites of Qwen, GLM, and Kimi are rows of their own, each with its own key, switch, and model) with per-provider API key and model settings (the stored key shows its last four characters, can be revealed in full until the app leaves the foreground, and copies to a device-local clipboard that clears after a minute), catalog metadata, and live model listing (OpenRouter lists its free roster, and any listed ID can be picked as a custom model), a provider-and-model picker on the generation pages, schema-constrained structured output, multi-turn chat with a system message and a menu of test messages that each carry a catch (a letter count, a negative constraint, an instruction hidden in the data, a two-turn recall), a picture and a question sent through `encodeImages`, and the offline JSON extractor (no API key needed). Key actions are logged under `dev.luminoid.sophon.example`, next to Sophon's own lines under `dev.luminoid.sophon`, with Sophon's threshold lowered to `.debug`. The Xcode project is committed, so open it directly:

```bash
open Example/SophonExample.xcodeproj
```

It is generated by [XcodeGen](https://github.com/yonaskolb/XcodeGen) from `Example/project.yml`. After editing that file or adding a source file, run `cd Example && xcodegen generate` with XcodeGen 2.46 or later and commit the result; `make check-project` fails when the committed project and XcodeGen's output differ.

## Development

```bash
brew bundle      # install swiftlint + swiftformat + xcodegen
make setup-hooks # wire pre-commit lint + format
make check       # SwiftLint --strict + SwiftFormat --lint
make check-project # the committed Example project matches XcodeGen's output
make build-strict # swift build with warnings as errors (library + tests)
make build-strict-ios # the same on the iOS simulator (UIKit-gated code)
make test        # xcodebuild, iOS simulator (canonical)
make test-host   # swift test (fast, Foundation-only surface)
make catalog-check # catalogs against today's date: passed shutdowns, stale verification
make build-example # the Example app for the simulator, unsigned
```

`make build-example` checks that the Example compiles. It builds without signing, and an unsigned app cannot reach the Keychain (every provider reads "key unreadable"), so run the app from Xcode to use it.

The same gates run on GitHub Actions for every push to `main` and every pull request (`.github/workflows/ci.yml`), along with Mac Catalyst, macOS, and Example builds. `catalog-check` runs on its own weekly schedule: a catalog is a dated snapshot, and a test that read the clock would fail whichever pull request landed on the wrong day.

## Used in

Sophon carries the Gemini integration in three App Store apps for iPhone, iPad, and Mac:

| App | What it is |
|-----|------------|
| [Plantfolio](https://apps.apple.com/us/app/plantfolio-plus/id6757148663) | Plant care: AI plant identification, seasonal watering schedules, collections ([site](https://plantfolio.luminoid.dev)) |
| [Petfolio](https://apps.apple.com/us/app/petfolio-pet-care/id6764127493) | Pet care: health logs, vet visits, medication schedules, Family Sharing ([site](https://petfolio.luminoid.dev)) |
| [TripDays](https://apps.apple.com/us/app/tripdays-trip-planner/id6794614173) | Collaborative travel planner: itineraries, paste-to-fill travel links, shared trips, expense splitting ([site](https://tripdays.luminoid.dev)) |

## License

MIT. © Luminoid. See [LICENSE](LICENSE) and [CHANGELOG](CHANGELOG.md).

## Related projects

- [Monolith](https://github.com/Luminoid/Monolith): CLI that scaffolds iOS apps, Swift Packages, and Swift CLIs (Sophon was scaffolded with it)
- Everything else at [luminoid.dev](https://luminoid.dev)
