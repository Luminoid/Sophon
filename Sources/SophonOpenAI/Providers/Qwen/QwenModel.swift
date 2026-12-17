//
//  QwenModel.swift
//  SophonOpenAI
//
//  The Alibaba Model Studio (Qwen) catalog type and its endpoints: the cases,
//  the custom-ID escape hatch, the China and international endpoint presets,
//  and the client typealiases. The model list (presets, metadata, lifecycle,
//  recommended pair) lives in QwenModel+Catalog.swift.
//

import Foundation
import SophonCore

/// Alibaba Model Studio (Qwen) presets.
public enum QwenModel: OpenAIRegionalModel {
    case qwen4Max
    case qwen4_35BA3B
    case qwen38Max
    case qwen37Max
    case qwen37Plus
    case qwen35Plus
    case qwenPlus
    case qwen38Flash
    case qwen37Flash
    case qwen35Flash
    case qwenFlash
    case qwenTurbo
    case custom(String)

    public static func endpoint(region: OpenAIEndpointRegion) -> OpenAIEndpoint {
        switch region {
        case .international:
            endpoint(
                baseURL: "https://dashscope-intl.aliyuncs.com/compatible-mode/v1",
                keyHint: "https://modelstudio.console.alibabacloud.com/?tab=model#/api-key"
            )
        case .china:
            endpoint(
                baseURL: "https://dashscope.aliyuncs.com/compatible-mode/v1",
                keyHint: "https://bailian.console.aliyun.com/?tab=model#/api-key"
            )
        }
    }

    /// The two regions differ in where they answer and where a key comes from.
    private static func endpoint(baseURL: String, keyHint: String) -> OpenAIEndpoint {
        OpenAIEndpoint(
            displayName: "Qwen",
            keyPrefix: "qwen",
            baseURL: OpenAIEndpoint.url(baseURL),
            wireFormat: .chatCompletions,
            structuredOutputMode: .jsonObject,
            freeAccess: freeAccess,
            keyHintURL: URL(string: keyHint)
        )
    }

    public static let defaultEndpoint = endpoint(region: .international)

    public var customModelID: String? {
        if case let .custom(id) = self { return id }
        return nil
    }
}

/// The configuration of a Qwen client.
public typealias QwenClientConfiguration = OpenAICompatibleConfiguration<QwenModel>
/// The client for Qwen.
public typealias QwenAPIClient = OpenAICompatibleClient<QwenModel>
