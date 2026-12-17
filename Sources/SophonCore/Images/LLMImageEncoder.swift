//
//  LLMImageEncoder.swift
//  SophonCore
//
//  UIImage → base64 inline-data parts for multimodal requests, shared by every
//  provider client: the per-request image cap, the retry-variant size switch,
//  and bounded off-main resize + JPEG encoding. UIKit-gated so the
//  Foundation-only surface still builds on macOS hosts.
//

#if canImport(UIKit)
    import Foundation
    import UIKit

    /// Why an image could not be turned into an inline part.
    public enum LLMImageEncodingError: Error, Equatable {
        /// UIKit produced no JPEG data for the image.
        case jpegEncodingFailed
    }

    /// Turns `UIImage`s into base64 JPEG parts, capped in count and in pixels.
    public enum LLMImageEncoder {
        /// Default long-edge cap for uploaded photos, in pixels.
        public static let maxImageDimension: CGFloat = 2048
        /// Default JPEG quality for uploaded photos.
        public static let imageCompressionQuality: CGFloat = 0.8
        /// Fallback long-edge cap, in pixels, used when a transport failure or a 413 triggers a re-encode on retry.
        public static let fallbackImageDimension: CGFloat = 1024
        /// Fallback JPEG quality used when a transport failure or a 413 triggers a re-encode on retry.
        public static let fallbackCompressionQuality: CGFloat = 0.6

        /// Images encoded at once. Each in-flight image holds its decoded
        /// source, the resized bitmap, the JPEG, and the base64 string, so the
        /// bound keeps peak memory flat for callers that raise `maxImages`.
        private static let concurrentEncodes = max(1, min(4, ProcessInfo.processInfo.activeProcessorCount))

        /// The first `maxImages` images (a negative cap counts as zero), logging
        /// a warning under `category` for any dropped. Synchronous, so the
        /// warning is written on the caller's actor before the encoding leaves it.
        package static func capped(_ images: [UIImage], maxImages: Int, category: SophonLog.Category) -> [UIImage] {
            let cap = max(0, maxImages)
            guard images.count > cap else { return images }
            SophonLog.warning(category, "encodeImages: dropping \(images.count - cap) image(s) over the configured maxImages of \(maxImages)")
            return Array(images.prefix(cap))
        }

        /// What every client's `encodeImages` does: cap the count, encode at
        /// the size the retry `variant` dictates, and report a failure as the
        /// client's own error. Runs the cap and its warning on the caller's
        /// actor, the encoding off it.
        public static func encode(
            _ images: [UIImage],
            maxImages: Int,
            variant: LLMRequestVariant?,
            maxDimension: CGFloat = maxImageDimension,
            quality: CGFloat = imageCompressionQuality,
            isolation: isolated (any Actor)? = #isolation,
            encodingFailed: () -> any Error
        ) async throws -> [LLMPart] {
            try await encode(
                images,
                maxImages: maxImages,
                variant: variant,
                maxDimension: maxDimension,
                quality: quality,
                category: .core,
                isolation: isolation,
                encodingFailed: encodingFailed
            )
        }

        /// `encode(_:maxImages:variant:...)` with the lines written under the client's own category.
        package static func encode(
            _ images: [UIImage],
            maxImages: Int,
            variant: LLMRequestVariant?,
            maxDimension: CGFloat = maxImageDimension,
            quality: CGFloat = imageCompressionQuality,
            category: SophonLog.Category,
            isolation _: isolated (any Actor)? = #isolation,
            encodingFailed: () -> any Error
        ) async throws -> [LLMPart] {
            let capped = capped(images, maxImages: maxImages, category: category)
            let size = sizing(for: variant, maxDimension: maxDimension, quality: quality)
            do {
                return try await encodeAll(capped, maxDimension: size.maxDimension, quality: size.quality, category: category)
            } catch is LLMImageEncodingError {
                throw encodingFailed()
            }
        }

        /// The long-edge cap and JPEG quality for `variant`: `maxDimension` and
        /// `quality` normally (also for a nil variant), the fallback size after
        /// a transport failure or a 413 triggers a re-encode. The fallback
        /// never encodes larger than the caller's own limits.
        private static func sizing(for variant: LLMRequestVariant?, maxDimension: CGFloat, quality: CGFloat) -> (maxDimension: CGFloat, quality: CGFloat) {
            guard let variant, variant.useCompressedImages else { return (maxDimension, quality) }
            return (min(maxDimension, fallbackImageDimension), min(quality, fallbackCompressionQuality))
        }

        /// Resize and JPEG-encode each image into an inline part, preserving
        /// input order. Runs off the caller's executor, at most
        /// `concurrentEncodes` images at a time, and stops with
        /// `CancellationError` once the calling task is cancelled. A JPEG
        /// failure is logged with the image's index and pixel size before
        /// `LLMImageEncodingError` is thrown.
        private static func encodeAll(
            _ images: [UIImage],
            maxDimension: CGFloat,
            quality: CGFloat,
            category: SophonLog.Category
        ) async throws -> [LLMPart] {
            // Resize inside the child tasks: a UIGraphicsImageRenderer redraw of a
            // large photo is tens of milliseconds and must not run on the MainActor.
            try await withThrowingTaskGroup(of: (Int, LLMPart).self) { group in
                var results: [(Int, LLMPart)] = []
                let total = images.count
                for (index, image) in images.enumerated() {
                    if index >= concurrentEncodes, let finished = try await group.next() {
                        results.append(finished)
                    }
                    let added = group.addTaskUnlessCancelled {
                        try Task.checkCancellation()
                        // The pool returns the decoded source and the resized bitmap as
                        // soon as this image is done, not when the whole group is.
                        return try autoreleasepool {
                            let resized = preparedForJPEG(image, maxDimension: maxDimension)
                            guard let data = resized.jpegData(compressionQuality: quality) else {
                                let pixels = "\(Int(resized.size.width * resized.scale))x\(Int(resized.size.height * resized.scale))"
                                SophonLog.error(
                                    category,
                                    "Image \(index + 1) of \(total) could not be JPEG-encoded (\(pixels) px, quality \(quality), has CGImage: \(resized.cgImage != nil))"
                                )
                                throw LLMImageEncodingError.jpegEncodingFailed
                            }
                            return (index, LLMPart.inlineData(mimeType: "image/jpeg", data: data.base64EncodedString()))
                        }
                    }
                    guard added else { throw CancellationError() }
                }
                for try await result in group {
                    results.append(result)
                }
                return results.sorted { $0.0 < $1.0 }.map(\.1)
            }
        }

        /// The image with its long edge at most `maxDimension` pixels, its
        /// orientation baked in, and no alpha channel. `UIImage.size` is in
        /// points, so the cap is compared with `size * scale`: a 1000 pt image
        /// at scale 3 is 3000 pixels wide. Package access for the encoder tests.
        package static func preparedForJPEG(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
            let pixelSize = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
            let longEdge = max(pixelSize.width, pixelSize.height)
            let pixelCap = max(1, maxDimension.rounded(.down))
            let needsResize = longEdge > pixelCap
            // An upright, opaque image within the cap is encoded as it is. A
            // rotated one is redrawn even then: the JPEG would otherwise carry the
            // rotation as an EXIF tag, which not every provider applies. So is one
            // whose bitmap carries alpha (an ImageIO thumbnail always does, even
            // of an opaque photo): the JPEG encoder would read a four-channel
            // buffer and drop the alpha (ImageIO logs `AlphaPremulLast`).
            guard needsResize || image.imageOrientation != .up || hasAlpha(image) else { return image }
            guard longEdge > 0 else { return image }

            let ratio = needsResize ? pixelCap / longEdge : 1
            // Even a one-pixel strip must obey the cap on its long edge.
            let newSize = CGSize(width: max(1, (pixelSize.width * ratio).rounded()), height: max(1, (pixelSize.height * ratio).rounded()))
            // Pin the renderer to scale 1 so its size means pixels: the default
            // format uses the device's screen scale, which would render a
            // "2048" cap as 6144 actual pixels on a 3x display. Opaque and
            // standard range, because the bitmap only feeds a JPEG: the default
            // premultiplied-alpha RGBA buffer reaches the JPEG encoder with an
            // alpha channel it drops, and the extended range a P3 screen picks
            // doubles the bitmap's memory.
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            format.preferredRange = .standard
            let renderer = UIGraphicsImageRenderer(size: newSize, format: format)
            return renderer.image { _ in
                image.draw(in: CGRect(origin: .zero, size: newSize))
            }
        }

        /// Whether the image's bitmap has an alpha channel. An image with no
        /// `CGImage` (CIImage-backed) is left to `jpegData` as it is.
        private static func hasAlpha(_ image: UIImage) -> Bool {
            guard let alphaInfo = image.cgImage?.alphaInfo else { return false }
            return ![CGImageAlphaInfo.none, .noneSkipFirst, .noneSkipLast].contains(alphaInfo)
        }
    }
#endif
