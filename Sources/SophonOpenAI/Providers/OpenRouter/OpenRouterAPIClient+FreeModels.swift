//
//  OpenRouterAPIClient+FreeModels.swift
//  SophonOpenAI
//
//  OpenRouter's free roster rotates, so the catalog's `:free` presets are a
//  dated snapshot. These listings ask the API what is free right now.
//

import Foundation
import SophonCore

public extension OpenAICompatibleClient where Model == OpenRouterModel {
    /// The models OpenRouter serves free of charge right now (IDs ending in `:free`).
    func listFreeModels() async throws -> [LLMRemoteModel] {
        try await listModels().filter { $0.id.hasSuffix(":free") }
    }

    /// `listFreeModels()` with an explicit key.
    func listFreeModels(apiKey: String) async throws -> [LLMRemoteModel] {
        try await listModels(apiKey: apiKey).filter { $0.id.hasSuffix(":free") }
    }
}
