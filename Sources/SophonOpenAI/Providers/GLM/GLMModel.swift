//
//  GLMModel.swift
//  SophonOpenAI
//
//  The Zhipu / Z.ai GLM catalog type and its endpoints: the cases, the
//  custom-ID escape hatch, the China and international endpoint presets, and
//  the client typealiases. The model list (presets, metadata, lifecycle,
//  recommended pair) lives in GLMModel+Catalog.swift.
//

import Foundation
import SophonCore

/// Zhipu / Z.ai GLM presets.
public enum GLMModel: OpenAIRegionalModel {
    case glm54
    case glm53
    case glm53Flash
    case glm53FlashX
    case glm52
    case glm47
    case glm47FlashX
    case glm47Flash
    case glm45Flash
    case glm46V
    case glm46VFlashX
    case glm46VFlash
    case custom(String)

    public static func endpoint(region: OpenAIEndpointRegion) -> OpenAIEndpoint {
        switch region {
        case .international:
            endpoint(baseURL: "https://api.z.ai/api/paas/v4", keyHint: "https://z.ai/manage-apikey/apikey-list")
        case .china:
            endpoint(baseURL: "https://open.bigmodel.cn/api/paas/v4", keyHint: "https://open.bigmodel.cn/usercenter/apikeys")
        }
    }

    /// The two regions differ in where they answer and where a key comes from.
    private static func endpoint(baseURL: String, keyHint: String) -> OpenAIEndpoint {
        OpenAIEndpoint(
            displayName: "GLM",
            keyPrefix: "glm",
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

/// The configuration of a GLM client.
public typealias GLMClientConfiguration = OpenAICompatibleConfiguration<GLMModel>
/// The client for GLM.
public typealias GLMAPIClient = OpenAICompatibleClient<GLMModel>
