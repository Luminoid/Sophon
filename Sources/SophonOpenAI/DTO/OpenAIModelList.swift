//
//  OpenAIModelList.swift
//  SophonOpenAI
//
//  Decodable model for `GET /models`, mapped onto `LLMRemoteModel`. Every
//  OpenAI-compatible provider serves the `{"data": [{"id": ...}]}` shape;
//  gateways such as OpenRouter add a display name and context length.
//

import Foundation
import SophonCore

struct OpenAIModelListResponse: Decodable {
    let data: [OpenAIModelListEntry]?
}

struct OpenAIModelListEntry: Decodable {
    let id: String
    let name: String?
    let contextLength: Int?

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decodeIfPresent(String.self, forKey: .name)
        // Context fields are optional metadata. Ignore unknown shapes so
        // recognizing a provider's spelling cannot invalidate another list.
        contextLength = [CodingKeys.contextLength, .contextWindow, .maxContextLength]
            .lazy.compactMap { try? container.decode(Int.self, forKey: $0) }
            .first { $0 > 0 }
    }

    private enum CodingKeys: String, CodingKey {
        case id, name
        case contextLength = "context_length"
        case contextWindow = "context_window"
        case maxContextLength = "max_context_length"
    }

    var remoteModel: LLMRemoteModel {
        LLMRemoteModel(id: id, displayName: name, inputTokenLimit: contextLength)
    }
}
