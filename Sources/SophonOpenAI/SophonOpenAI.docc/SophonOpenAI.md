# ``SophonOpenAI``

One client for OpenAI's Responses API and every OpenAI-compatible endpoint.

## Overview

``OpenAICompatibleClient`` is generic over a catalog that conforms to ``OpenAICompatibleModel``; the catalog supplies the ``OpenAIEndpoint`` (base URL, wire format, structured-output mode, auth header shape). Presets ship for OpenAI, Groq, Mistral, OpenRouter, DeepSeek, Qwen, GLM, Kimi, and Doubao, each with `<Name>ClientConfiguration` and `<Name>APIClient` aliases; Qwen, GLM, and Kimi answer on a China and an international endpoint (``OpenAIRegionalModel``). Any other compatible server takes a custom ``OpenAIEndpoint`` plus `.custom(id)` models.

Use ``LLMSupportedProvider`` for app catalog imports. Its cases cover Gemini, OpenAI, Groq, DeepSeek, Doubao and both regions of GLM and Kimi. Each case supplies current models with optional additions from a cached or refreshed `LLMModelFeed` snapshot. Gemini uses `GeminiAPIClient` and returns nil for its OpenAI-compatible endpoint.

## Topics

### Client

- ``OpenAICompatibleClient``
- ``OpenAICompatibleConfiguration``
- ``OpenAIError``

### Endpoints

- ``OpenAIEndpoint``
- ``OpenAIEndpointRegion``
- ``OpenAIWireFormat``
- ``OpenAIStructuredOutputMode``
- ``OpenAIMaxTokensField``

### Catalogs

- ``LLMSupportedProvider``
- ``OpenAICompatibleModel``
- ``OpenAIRegionalModel``
- ``OpenAIModel``
- ``GroqModel``
- ``MistralModel``
- ``OpenRouterModel``
- ``DeepSeekModel``
- ``QwenModel``
- ``GLMModel``
- ``KimiModel``
- ``DoubaoModel``
