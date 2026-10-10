//
//  LLMRequestVariant.swift
//  SophonCore
//
//  Per-attempt knobs the retry loop hands to the request builder: whether to
//  down-scale the images (used after a transport failure or a 413) and which
//  model ID to target (swapped when the selected model turns out to be retired).
//

import Foundation

/// What the retry loop wants from the request builder for one attempt.
public struct LLMRequestVariant: Sendable, Equatable {
    /// Whether to encode images at the smaller fallback size for this attempt.
    public let useCompressedImages: Bool
    /// The model ID this attempt targets.
    public let modelID: String

    public init(useCompressedImages: Bool, modelID: String) {
        self.useCompressedImages = useCompressedImages
        self.modelID = modelID
    }
}
