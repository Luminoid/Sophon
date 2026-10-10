//
//  GeminiImageEncoder.swift
//  SophonGemini
//
//  UIImage → base64 inlineData parts for multimodal requests: the shared
//  `LLMImageEncoder` behind the client's `maxImages` cap and error type.
//  UIKit-gated so the Foundation-only surface still builds on macOS hosts.
//

#if canImport(UIKit)
    import Foundation
    import SophonCore
    import UIKit

    public extension GeminiAPIClient {
        /// Default long-edge cap for uploaded photos, in pixels.
        static let maxImageDimension = LLMImageEncoder.maxImageDimension
        /// Default JPEG quality for uploaded photos.
        static let imageCompressionQuality = LLMImageEncoder.imageCompressionQuality
        /// Fallback long-edge cap, in pixels, used when a transport failure or a 413 triggers a re-encode on retry.
        @available(*, deprecated, renamed: "LLMImageEncoder.fallbackImageDimension")
        static let fallbackImageDimension = LLMImageEncoder.fallbackImageDimension
        /// Fallback JPEG quality used when a transport failure or a 413 triggers a re-encode on retry.
        @available(*, deprecated, renamed: "LLMImageEncoder.fallbackCompressionQuality")
        static let fallbackCompressionQuality = LLMImageEncoder.fallbackCompressionQuality

        /// Resize and JPEG-encode images into inline parts, at most `maxImages` of them.
        func encodeImages(
            _ images: [UIImage],
            maxDimension: CGFloat = GeminiAPIClient.maxImageDimension,
            quality: CGFloat = GeminiAPIClient.imageCompressionQuality
        ) async throws -> [GeminiPart] {
            try await encodeImages(images, variant: nil, maxDimension: maxDimension, quality: quality)
        }

        /// Encode images at the size dictated by the retry variant: full size normally, down-scaled
        /// after a transport failure or a 413 triggers a re-encode.
        func encodeImages(_ images: [UIImage], variant: GeminiRequestVariant) async throws -> [GeminiPart] {
            try await encodeImages(images, variant: variant, maxDimension: LLMImageEncoder.maxImageDimension, quality: LLMImageEncoder.imageCompressionQuality)
        }

        private func encodeImages(_ images: [UIImage], variant: LLMRequestVariant?, maxDimension: CGFloat, quality: CGFloat) async throws -> [LLMPart] {
            try await LLMImageEncoder.encode(
                images,
                maxImages: configuration.maxImages,
                variant: variant,
                maxDimension: maxDimension,
                quality: quality,
                category: .gemini,
                encodingFailed: { GeminiError.imageEncodingFailed }
            )
        }
    }
#endif
