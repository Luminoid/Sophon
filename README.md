# Sophon

[![Swift](https://img.shields.io/badge/Swift-6.2-orange.svg)](https://swift.org)
[![Platforms](https://img.shields.io/badge/platforms-iOS%2018%2B%20%7C%20macOS%2015%2B%20%7C%20Mac%20Catalyst%2018%2B-blue.svg)](Package.swift)
[![Release](https://img.shields.io/github/v/release/Luminoid/Sophon)](https://github.com/Luminoid/Sophon/releases/latest)
[![CI](https://github.com/Luminoid/Sophon/actions/workflows/ci.yml/badge.svg)](https://github.com/Luminoid/Sophon/actions/workflows/ci.yml)
[![License](https://img.shields.io/badge/license-MIT-green.svg)](LICENSE)

LLM client for Swift. Sophon is a Swift Package for iOS 18+, macOS 15+, and Mac Catalyst that talks to Google Gemini, OpenAI and every OpenAI-compatible endpoint (Groq, Mistral, OpenRouter, DeepSeek, Qwen, GLM, Kimi, Doubao), and Anthropic's Claude through one kernel: schema-constrained structured output written once and encoded in each provider's dialect, configurable retry policies, model catalogs that carry lifecycle and free-tier metadata and fall back automatically when a provider retires a model, live model listing, optional [manual catalog updates](#manual-catalog-updates), and lenient decoding for the JSON that LLMs actually return. The request/retry/decoding kernel was extracted from three production iOS apps that each carried it as copy-pasted code, and it ships in all three today (see [Used in](#used-in)).

> 智子, the proton-sized intelligence from *The Three-Body Problem*: it observes and reports.

## Targets

| Product | Depends on | Contents |
|---------|-----------|----------|
| `SophonCore` | nothing | `LLMSchema` (one schema, two dialects), `LLMMessage` / `LLMPart`, `LLMRetryPolicy` + `LLMRetryLoop` + `LLMHTTP`, `LLMModelPreset` / `LLMModelInfo` / `LLMModelStore` / `LLMModelFeed` / `LLMCatalogAudit`, `LLMProviderConfiguration` (key + availability helpers), the `LLMClient` protocol, `LLMClientError` with its provider-neutral `kind`, `LLMErrorCopy` (the error copy every provider shares), `LLMDecoding` (lenient LLM JSON decoding), `LLMJSONExtractor` (fence stripping, payload extraction, truncation repair), `SophonKeychain`, `SophonLog`, UIKit-gated `LLMImageEncoder` |
| `SophonGemini` | `SophonCore` | `GeminiAPIClient`, `GeminiClientConfiguration`, `GeminiModel` catalog, `GeminiError`, Gemini request/response DTOs |
| `SophonOpenAI` | `SophonCore`, `SophonGemini` | `OpenAICompatibleClient` (Responses API and Chat Completions), `OpenAIEndpoint`, `OpenAIError`, `LLMSupportedProvider` for app imports, catalogs + endpoint presets for OpenAI, Groq, Mistral, OpenRouter, DeepSeek, Qwen, GLM, Kimi, Doubao |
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

## Upgrading from 0.2

Review the [0.3.0 migration notes](CHANGELOG.md#changed) before updating. Revisit exhaustive switches over `GeminiModel` (Carbon, Hydrogen and Neon), `GeminiError`, `SophonKeychain.KeychainError` and `SophonLogLevel`. Use `SophonLog.handler` in place of the per-client handler. Read `GeminiContent.role` as an `LLMRole?` and `GeminiGenerationConfig.temperature` as a `Double?`.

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

For chat, append the returned assistant message to the same conversation. This preserves the extra context [Kimi K3 and K3.1](https://platform.kimi.ai/docs/guide/use-thinking-models) may return across turns.

```swift
var history = [LLMMessage(parts: [.text("How much light does a fern need?")], role: .user)]
let turn = try await client.generateReply(label: "chat", contents: history)
history.append(turn)
let visibleText = turn.parts.compactMap(\.text).joined()
```

Keep the same client for that conversation. The Kimi continuation stays in memory and goes back only through that client on K3 requests. Displayed text and encoded `LLMMessage` values omit it. Keep separate histories for each provider, region and account. For Gemini, put images on user turns and keep system instructions text-only.

Image-heavy flows use the closure-based `send` so retries can re-encode smaller images and swap models:

```swift
let result = try await client.send(MyResult.self, label: "identify") { variant in
    let parts = try await client.encodeImages(images, variant: variant)
    return try client.buildRequest(parts: parts, promptText: prompt, apiKey: apiKey, modelID: variant.modelID, responseSchema: schema)
}
```

Apps that let users pick a provider hold `any LLMClient`; it covers `generateStructured`, `generateText`, `generateReply`, `listModels()`, and the current model ID, with the same defaulted arguments as the concrete clients. Whatever the provider, a thrown `LLMClientError` has a `kind` (`.invalidAPIKey`, `.rateLimited`, `.insufficientQuota`, `.modelRetired`, ...), so one `switch` decides what to tell the user. A rate-limit error's description names the wait the server asked for, and Gemini's daily free-tier cap is its own case (`dailyQuotaExceeded`, kind `.insufficientQuota`), never retried, since it lifts only at midnight Pacific time.

Sophon sends `store: false` to the Responses API by default. Set `storesResponses` to opt into later retrieval. [OpenAI’s retention rules](https://developers.openai.com/api/docs/guides/your-data/) also cover abuse monitoring, which is separate from response retrieval.

Use a trusted HTTPS endpoint without embedded credentials, a query or a fragment. Generation and listing requests follow redirects only within the original scheme, host and port. The optional `HTTP-Referer` attribution is omitted for URLs with user information, a query or a fragment.

For structured requests, GLM versions before 5.3 receive JSON instructions in the prompt without a `response_format` field. Qwen 3.5 and 3.6 text models receive `enable_thinking: false` on structured requests. Plain chat keeps the provider’s thinking default.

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

A stored selection outside the app's roster walks the catalog's `successor` chain (the provider's documented replacements) and only then falls back, so pruning presets never strands a user's stored choice. The roster always wins: a default or fallback outside `availableModels` resolves to an offered preset (the app's default when offered, else the first free-tier preset still served), so the client never runs a model the app's own picker can't show. A roster built with `current(minimumGeneration:)` can leave out the recommended fallback; the store then stands in an offered model. A valid `.custom(id)` passes through (as the preset it names, when the roster offers one, so the catalog's facts apply), and `listModels()` returns what the provider serves right now for pickers that want the live roster (`listFreeModels()` on OpenRouter). `LLMCatalogAudit.violations(in:)` checks a catalog's invariants, its dates read against the day the catalog was verified (`verifiedOn`); every Sophon catalog passes it in tests. `staleness(in:asOf:)` compares a catalog with today and `upcomingChanges(in:asOf:)` lists the shutdowns it already knows are coming, for an app that wants to warn ahead of one. Every catalog also exposes `keyHintURL`, where the user gets a key.

Use `LLMModelID.isSafeForSelection(_:)` before saving a custom ID. The model store ignores invalid selections, including malformed paths and common credential prefixes. Keep secrets in Keychain. The ID check cannot recognize every kind of credential.

Sophon recommends Gemini 3.8 Flash, GPT-6 Luna, Claude Sonnet 5.5, Groq GPT-OSS 120B, Mistral Small 4, OpenRouter Nemotron 3.5 Super VL, DeepSeek V4.1 Flash, Qwen 4 35B A3B, GLM-4.7 Flash, Kimi K3.1 Pro, and Doubao Seed 2.1 Lite. Providers with a permanent free tier start on a free model. OpenRouter’s fallback is the paid `openrouter/auto` router because its free roster rotates.

Choose `GeminiModel.geminiHelium` for [Gemini Helium](https://aistudio.google.com/docs/changelog#12-18-2026). Its API ID is `gemini-helium` and it appears in the Gemini 4 generation filter. The [Mistral 5 previews](https://mistral.ai/news/mistral-5/) are available as `MistralModel.mistral5Nano` and `MistralModel.mistral5Flash`.

`LLMModelPricing` gives the base input and output rates per million tokens. Long prompts, caching and regional pricing can change the bill. On OpenAI's Responses API, Sophon sends system text as top-level `instructions`. [GPT-6.2 and later](https://developers.openai.com/api/docs/guides/prompt-caching) bill those tokens at the uncached rate even when other input is reused.

## Importing supported models

Use `LLMSupportedProvider.allCases` in an app’s provider picker. Apps can import Gemini, OpenAI, Groq, DeepSeek, Doubao and both the China and international regions of GLM and Kimi. Each endpoint has a separate feed key. Use that key to keep credentials and saved choices separate across regions.

```swift
import SophonGemini
import SophonOpenAI

let providers = LLMSupportedProvider.allCases
let provider = LLMSupportedProvider.glmChina
let endpoint = provider.endpoint
let choices = provider.models(for: GLMModel.self)  // [GLMModel]
let details = provider.models()                    // [LLMModelInfo]
let gemini = LLMSupportedProvider.gemini.models(for: GeminiModel.self)
```

Each provider offers its current presets. A mismatched catalog type returns an empty list. Check eligibility with `GeminiModel.isSupported` or the equivalent on another catalog. Use `GeminiAPIClient` for Gemini, whose `endpoint` is nil. The other cases supply an `OpenAIEndpoint`. Access and pricing depend on the account.

The Example labels eligible endpoints **Supported**. It keeps the other clients, live API listings and manual ID entry available for testing. Direct integrations such as an existing `GeminiModel.current` picker continue to work independently. To enforce the import policy throughout a picker, build it from `LLMSupportedProvider` and validate saved selections against its choices.

## Manual catalog updates

Apps can add compatible models on supported endpoints without another app release. **Check GitHub for new models** in the Example downloads [Catalog/models.json](Catalog/models.json) only on a tap. Use one `LLMModelFeed` per cache file and supply a trusted, direct HTTPS URL without credentials, a query, a fragment or redirects.

```swift
let feed = LLMModelFeed(
    url: catalogURL,
    cacheFile: URL.cachesDirectory.appending(path: "model-feed.json")
)

// On launch, restore local choices without a request.
let previous = await feed.cached()
let cachedChoices = provider.models(from: previous)

// In the refresh action, keep the previous choices if the download fails.
let snapshot = try await feed.refresh()
let refreshedChoices = provider.models(from: snapshot)
```

Use `provider.models(from:)` for the picker. Show `displayName` and save `modelID`. When restoring a selection or refreshing the list, find the matching ID in the active provider's choices to update the button title. Fall back to the stored model's own display name if the cache disappears. The typed `models(for:from:)` API still returns presets and `.custom(id)` values.

For a picker with a narrower roster, append only `snapshot.additions(for: GLMModel.self, provider: provider.rawValue)` after checking each new model’s pricing and capabilities. New IDs use `.custom` and omit temperature. The feed cannot change selections, install code, or set endpoints or defaults.

To add a compatible model, edit the list for its region. Include its name in the optional `displayNames` map. Increment `revision` for every change, including a name correction.

```json
{
  "schemaVersion": 1,
  "revision": 1,
  "providers": {
    "gemini": ["gemini-helium"]
  },
  "displayNames": {
    "gemini": { "gemini-helium": "Gemini Helium" }
  }
}
```

An app that understands display names can show **Gemini Helium** even if it shipped before that preset. Older readers ignore the extra field and show `gemini-helium` for a downloaded ID. Built-in names always win. A missing name falls back to the ID.

The same import rules apply to downloads and older caches. Use these exact keys and model ID prefixes.

| Feed key | Accepted prefix |
| --- | --- |
| `gemini` | `gemini-` without Google's `models/` path |
| `openAI` | `gpt-` except `gpt-oss-` |
| `groq` | `openai/gpt-oss-` |
| `deepSeek` | `deepseek-` |
| `glm.china`, `glm.international` | `glm-` |
| `kimi.china`, `kimi.international` | `kimi-` |
| `doubao` | `doubao-` |

- Use a nonempty suffix without slashes or colons. Imports skip every compiled ID, including hidden or retired presets.
- The feed accepts up to 256 KiB and 256 unique IDs per provider. IDs are at most 256 ASCII characters using letters, digits and `-./:_~`. Each path component must have a name other than `.` or `..`.
- Each display name must match an ID in the same provider list. Use 1 to 256 UTF-8 bytes on one line, without surrounding whitespace or control characters.
- A failed download, invalid file, older revision or conflicting reuse of a revision leaves the last good cache intact. The feed trusts the HTTPS host and its maintainers. It sends no provider keys or prompts.
- Changes to supported providers, endpoints, request formats, preset metadata, defaults and retirement rules still ship in the app.

## Free access

The catalogs describe access for users who bring their own API keys. Each catalog's `verifiedOn` records when its terms were last checked.

| Provider | Free access | Notes |
|----------|-------------|-------|
| [Gemini](https://aistudio.google.com/docs/pricing) | Permanent free tier | Helium, Hydrogen and current 3.x Flash and Flash-Lite models have free quotas. Carbon, Neon and 3.1 Pro require billing. |
| [Groq](https://console.groq.com/docs/rate-limits) | Permanent free plan | GPT-OSS 20B and 120B each allow 10 requests and 8K tokens per minute, 100 requests and 200K tokens per day. |
| [OpenRouter](https://openrouter.ai/docs/api/reference/limits) | Permanent free models | The rotating `:free` roster allows 20 requests per minute and 50 per day, rising to 1,000 per day after $10 in lifetime credit purchases. |
| [GLM](https://docs.z.ai/guides/overview/pricing) | Permanent free models | Both sites offer glm-4.7-flash and glm-4.6v-flash. |
| [Qwen](https://www.alibabacloud.com/help/en/model-studio/model-pricing) | New-user quota | Eligible models receive 1M tokens for 90 days in Beijing and Singapore. |
| [Doubao](https://docs.volcengine.com/docs/ark/model-pricing?lang=zh) | New-user quota | New accounts get 500K tokens per eligible text model. |
| [Mistral](https://docs.mistral.ai/admin/billing-usage/usage-limits) | Paid | API usage requires prepaid credits or a qualifying plan. |
| [DeepSeek](https://api-docs.deepseek.com/quick_start/pricing) | Paid | The catalog quotes peak rates. Off-peak hours cost half as much. |
| [Kimi](https://platform.kimi.com/docs/guide/account-and-payments) | Paid | Both sites require a top-up. |
| [OpenAI](https://help.openai.com/en/articles/8264644-setting-up-and-managing-prepaid-api-billing) | Paid | New accounts use prepaid billing unless they have an eligible grant. |
| [Claude](https://platform.claude.com/docs/en/about-claude/pricing) | Paid | New accounts receive no automatic trial credit. |

Not in the catalogs but reachable through `OpenAIEndpoint(...)` plus `.custom(id)`: SiliconFlow, Tencent Hunyuan, Baidu Qianfan, MiniMax, Xiaomi MiMo, NVIDIA NIM, and local servers.

## Provider setup errors

- **Mistral** returns HTTP 402 with code 2314 or 2306 when the account lacks API access. Enable pay-as-you-go with a positive balance or choose a plan with API usage. Sophon reports `OpenAIError.apiAccessRequired` and skips retries. See [Mistral’s error glossary](https://docs.mistral.ai/resources/error-glossary).
- **Qwen** returns `401 invalid_api_key` when the key is invalid or doesn't match the endpoint. The Example uses standard Model Studio keys from Beijing for China and Singapore for international. Coding Plan and Token Plan have separate endpoints. See [Alibaba's authentication guide](https://help.aliyun.com/zh/model-studio/error-code).
- **Doubao** can return HTTP 404 for access restrictions. Sophon keeps the selected model and returns a non-retryable `invalidRequest` with a recovery hint. Check the model ID and activation in the Ark console. If the account requires an inference endpoint, choose **Custom…** in the model menu and enter the authorized `ep-…` ID. See [Ark error codes](https://console.volcengine.com/ark/region%3Acn-beijing/docs/error-codes).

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
| `debug` | `.debug` | Per-attempt model, endpoint, HTTP timing, sizes and private failure excerpts |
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
SophonLog.minimumLevel = .info
SophonLog.handler = { entry in
    MyLogStore.append(
        level: entry.level.rawValue,
        category: "Sophon/\(entry.category)",
        message: entry.message
    )
}
```

A success line names the provider, label, model, elapsed time, HTTP status, the attempt count when it retried, the provider's request ID (Claude's `request-id` header, `x-request-id` on OpenAI and most compatible endpoints, Gemini's `responseId`), and the token counts the response reported. A failure summary adds the error kind (with the `invalidResponse` reason), the request size, and the wait the server asked for; truncation warnings name the output-token limit and the usage.

The clients log preset IDs and label other models `custom`. The standalone `LLMRetryLoop.run` helper has no catalog and labels every model `custom` in public messages. A transient retry line records the failed attempt’s duration separately from the planned wait. A successful retry reports both total time and the duration of the final attempt.

Set `SophonLog.minimumLevel = .debug` to trace individual attempts. The public lines show the method, timeout, byte counts, status and transport duration. The debug entry’s `privateDetail` can include the selected model ID and endpoint origin (scheme, host and port). Paths and query strings are omitted.

Debug mode can also include up to 512 UTF-8 bytes of a provider error, refusal, unfinished reply, failed structured output or unexpected plain-text or HTML response. Sophon skips authentication failures and unrecognized JSON envelopes. It filters likely credentials and checks for echoed request data during decoding. A large or unreadable request body suppresses textual excerpts. Sophon does not dump request bodies, headers, images, hidden reasoning or successful replies.

**Treat debug logs as sensitive.** A provider can repeat or paraphrase private information in an error or refusal. Filters cannot detect every such case. Unified logging marks these details private, but `SophonLog.handler` receives them directly. Leave `privateDetail` out of exports and remove request IDs before sharing logs publicly. Use static labels, provider names and defaults keys. Thrown errors and their `detail` fields can also contain private data.

Watch it live with `log stream --level debug --predicate 'subsystem == "dev.luminoid.sophon"'`.

## Error copy

`GeminiError`, `OpenAIError`, and `AnthropicError` descriptions resolve from localized strings (en, es, zh-Hans, zh-Hant) with app-neutral wording: provider-flavored lines live in each provider target, and the cases every provider shares (parse failure, rate limit, network error, image encoding, empty input, truncation, oversized request, locked Keychain) come from `LLMErrorCopy` in `SophonCore`. The OpenAI-compatible copy names the endpoint ("Groq API key not set"). A key the Keychain refuses to read (device locked) is `apiKeyInaccessible`, not "API key not set"; `configuration.apiKeyStatus()` tells the two apart. Descriptions that carry a detail (the provider's message, a status code, a model ID) place it inside the sentence in every locale. Apps that want feature-specific copy ("Gemini returned a trip we couldn't read") map the cases at their feature layer. For a bug report, `invalidResponse` carries an `LLMInvalidResponseReason` (the body was not the provider's shape, generation stopped early, no text came back, the text did not match the schema, the response was not HTTP, or the model listing could not be read), and `rateLimited` and `serverError` carry an `LLMErrorDetail` with the provider's own message, the wait it asked for, and its request ID; every error type exposes both through `LLMClientError` as `invalidResponseReason` and `detail`. The provider's message is not localized and may quote the request, so keep it out of user-facing copy.

## Example App

Open **Setup → Compare Models** to browse all current presets offline without an API key. Search by name, provider or model ID, and filter by provider, free tier or image input. Tap **Input**, **Output** or **Context** to sort, then tap again to reverse the order. Prices are per million tokens and sort within each currency. A model can offer a free tier and still have paid rates.

Tap one model, then another to see their prices, capabilities and catalog dates side by side. The first choice stays selected across searches and filters. Comparing models leaves your settings unchanged. Regional endpoints share one row per model and use the catalog’s international price list. Models added by a manual refresh show their names and IDs, with unverified details marked unknown.

The `Example/` directory contains a small iOS catalog app exercising the package end to end: a provider list (all fourteen endpoints, grouped by how each can be used for free; the China and international sites of Qwen, GLM, and Kimi are rows of their own, each with its own key, switch, and model) with per-provider API key and model settings (the stored key shows its last four characters, can be revealed in full until the app leaves the foreground, and copies to a device-local clipboard that clears after a minute), catalog metadata, and live model listing (OpenRouter lists its free roster, and valid IDs can be picked as custom models), a provider-and-model picker on the generation pages, schema-constrained structured output, multi-turn chat with a system message and a menu of test messages that each carry a catch (a letter count, a negative constraint, an instruction hidden in the data, a two-turn recall), a picture and a question sent through `encodeImages`, and the offline JSON extractor (no API key needed).

Chat keeps the conversation across model changes. Switching provider or region, replacing the key or deleting it cancels a pending turn and starts a fresh history. Earlier messages stay visible in the transcript. Changing the key also clears that provider’s live API listing.

Example chat allows one transient retry within a 60-second deadline for the whole turn, including backoff. A retired model can still trigger a fallback within that deadline. Other pages and package defaults keep their configured behavior.

Key actions are logged under `dev.luminoid.sophon.example`, next to Sophon's own lines under `dev.luminoid.sophon`, with `.debug` enabled in the Example’s Debug builds and `.info` in Release. The Xcode project is committed, so open it directly:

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
xcodebuild test -project Example/SophonExample.xcodeproj -scheme SophonExample \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=26.2' # Example app tests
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
