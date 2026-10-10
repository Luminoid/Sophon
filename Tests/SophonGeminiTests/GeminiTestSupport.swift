//
//  GeminiTestSupport.swift
//  SophonGeminiTests
//
//  The Gemini-specific configuration factory; isolated defaults and canned
//  responses come from the shared `SophonTestSupport` target.
//

import Foundation
import SophonGemini
import SophonTestSupport

enum GeminiTestSupport {
    static func makeConfiguration(
        defaults: UserDefaults? = nil,
        defaultModel: GeminiModel = .gemini31FlashLite,
        fallbackModel: GeminiModel = .gemini31FlashLite,
        availableModels: [GeminiModel] = GeminiModel.allStandardCases,
        apiBaseURL: String = "https://generativelanguage.googleapis.com/v1beta/models/",
        maxOutputTokens: Int? = nil,
        retryPolicy: GeminiRetryPolicy = .default,
        maxImages: Int = 6
    ) -> GeminiClientConfiguration {
        GeminiClientConfiguration(
            keychainAccount: "com.sophon.tests.geminiAPIKey",
            defaults: defaults ?? LLMTestSupport.makeDefaults(),
            defaultModel: defaultModel,
            fallbackModel: fallbackModel,
            availableModels: availableModels,
            apiBaseURL: apiBaseURL,
            maxOutputTokens: maxOutputTokens,
            retryPolicy: retryPolicy,
            maxImages: maxImages
        )
    }

    /// A policy with the recovery steps of `policy` and delays short enough for a test.
    static func fast(_ policy: GeminiRetryPolicy = .default) -> GeminiRetryPolicy {
        var fast = policy
        fast.baseDelay = 0.001
        fast.maxDelay = 0.002
        return fast
    }

    /// A `generateContent` success body carrying `text`.
    static func responseBody(text: String, finishReason: String = "STOP") -> Data {
        let body: [String: Any] = ["candidates": [["content": ["parts": [["text": text]]], "finishReason": finishReason]]]
        return (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
    }
}
