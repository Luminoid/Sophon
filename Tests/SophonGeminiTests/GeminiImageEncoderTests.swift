//
//  GeminiImageEncoderTests.swift
//  SophonGeminiTests
//
//  Unit tests for the UIKit-gated image encoder: part construction, input-order
//  preservation, the resize cap (in pixels, at any image scale), the smaller
//  retry variant, orientation, an opaque bitmap for the JPEG encoder,
//  cancellation, maxImages enforcement, and the 0.2 fallback-size names.
//

#if canImport(UIKit)
    import Foundation
    import SophonGemini
    import SophonTestSupport
    import Testing
    import UIKit

    @MainActor
    struct GeminiImageEncoderTests {
        private let client = GeminiAPIClient(configuration: GeminiTestSupport.makeConfiguration())

        /// A solid-color image, at scale 1 unless told otherwise, so point
        /// sizes equal pixel sizes.
        private static func makeImage(width: CGFloat, height: CGFloat, scale: CGFloat = 1) -> UIImage {
            let format = UIGraphicsImageRendererFormat()
            format.scale = scale
            let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
            return renderer.image { context in
                UIColor.systemRed.setFill()
                context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            }
        }

        private static func hasAlpha(_ image: UIImage) -> Bool {
            guard let alphaInfo = image.cgImage?.alphaInfo else { return false }
            return ![CGImageAlphaInfo.none, .noneSkipFirst, .noneSkipLast].contains(alphaInfo)
        }

        private func decodedImage(from part: GeminiPart) throws -> UIImage {
            guard case let .inlineData(mimeType, base64) = part,
                  mimeType == "image/jpeg",
                  let data = Data(base64Encoded: base64),
                  let image = UIImage(data: data) else {
                throw GeminiError.imageEncodingFailed
            }
            return image
        }

        @Test
        func `encodeImages returns one JPEG part per image, preserving input order`() async throws {
            let wide = Self.makeImage(width: 40, height: 20)
            let tall = Self.makeImage(width: 20, height: 40)

            let parts = try await client.encodeImages([wide, tall])

            try #require(parts.count == 2)
            let first = try decodedImage(from: parts[0])
            let second = try decodedImage(from: parts[1])
            #expect(first.size.width > first.size.height)
            #expect(second.size.height > second.size.width)
        }

        @Test
        func `encodeImages caps the long edge in pixels`() async throws {
            let big = Self.makeImage(width: 100, height: 50)

            let parts = try await client.encodeImages([big], maxDimension: 50)

            let resized = try decodedImage(from: parts[0])
            #expect(max(resized.size.width, resized.size.height) == 50)
            #expect(min(resized.size.width, resized.size.height) == 25)
        }

        @Test
        func `A strip one pixel wide still respects a fractional long edge cap`() {
            let strip = Self.makeImage(width: 1, height: 1000)
            let resized = LLMImageEncoder.preparedForJPEG(strip, maxDimension: 100.9)
            #expect(resized.size == CGSize(width: 1, height: 100))
        }

        @Test
        func `encodeImages leaves images within the cap untouched`() async throws {
            let small = Self.makeImage(width: 30, height: 20)

            let parts = try await client.encodeImages([small], maxDimension: 50)

            let unchanged = try decodedImage(from: parts[0])
            #expect(unchanged.size == CGSize(width: 30, height: 20))
        }

        @Test
        func `The cap counts pixels for an image above scale 1`() async throws {
            // 100 x 50 points at scale 3 is 300 x 150 pixels: over a 150 cap, though its point size is not.
            let retina = Self.makeImage(width: 100, height: 50, scale: 3)
            #expect(retina.size == CGSize(width: 100, height: 50))

            let parts = try await client.encodeImages([retina], maxDimension: 150)

            let resized = try decodedImage(from: parts[0])
            #expect(resized.size == CGSize(width: 150, height: 75))
        }

        @Test
        func `An image above scale 1 within the cap keeps its pixels`() async throws {
            let retina = Self.makeImage(width: 20, height: 10, scale: 3)

            let parts = try await client.encodeImages([retina], maxDimension: 150)

            let unchanged = try decodedImage(from: parts[0])
            #expect(unchanged.size == CGSize(width: 60, height: 30))
        }

        @Test
        func `A rotated image is encoded upright`() async throws {
            let landscape = Self.makeImage(width: 40, height: 20)
            let cgImage = try #require(landscape.cgImage)
            let rotated = UIImage(cgImage: cgImage, scale: 1, orientation: .right)
            #expect(rotated.size == CGSize(width: 20, height: 40), "UIKit reports the size after rotation")

            let parts = try await client.encodeImages([rotated], maxDimension: 50)

            let encoded = try decodedImage(from: parts[0])
            #expect(encoded.size == CGSize(width: 20, height: 40))
            #expect(encoded.imageOrientation == .up, "the rotation is in the pixels, not in a tag a provider may ignore")
        }

        @Test
        func `The JPEG encoder gets an opaque bitmap, redrawn only when it carried alpha`() {
            // The default renderer format is premultiplied RGBA, like an ImageIO thumbnail of an opaque photo.
            let translucent = Self.makeImage(width: 20, height: 10)
            #expect(Self.hasAlpha(translucent))

            let prepared = LLMImageEncoder.preparedForJPEG(translucent, maxDimension: 50)
            #expect(!Self.hasAlpha(prepared))
            #expect(prepared.size == CGSize(width: 20, height: 10), "within the cap, the redraw keeps the pixels")
            #expect(LLMImageEncoder.preparedForJPEG(prepared, maxDimension: 50) === prepared, "an upright, opaque image within the cap is encoded as it is")

            let resized = LLMImageEncoder.preparedForJPEG(Self.makeImage(width: 100, height: 50), maxDimension: 50)
            #expect(!Self.hasAlpha(resized))
            #expect(resized.size == CGSize(width: 50, height: 25))
        }

        @Test
        @available(*, deprecated, message: "Exercises the 0.2 spelling on purpose")
        func `The 0.2 fallback-size names still resolve`() {
            #expect(GeminiAPIClient.fallbackImageDimension == LLMImageEncoder.fallbackImageDimension)
            #expect(GeminiAPIClient.fallbackCompressionQuality == LLMImageEncoder.fallbackCompressionQuality)
        }

        @Test
        func `A compressed variant caps the long edge at the fallback size`() async throws {
            let big = Self.makeImage(width: 3000, height: 1500)
            let variant = GeminiRequestVariant(useCompressedImages: true, modelID: "gemini-3.8-flash")

            let compressed = try await decodedImage(from: client.encodeImages([big], variant: variant)[0])
            let full = try await decodedImage(from: client.encodeImages([big], variant: GeminiRequestVariant(useCompressedImages: false, modelID: "gemini-3.8-flash"))[0])

            #expect(compressed.size == CGSize(width: 1024, height: 512))
            #expect(full.size == CGSize(width: 2048, height: 1024))
        }

        @Test
        func `Six images keep their order`() async throws {
            // More images than are encoded at once, so the bounded branch runs.
            let widths: [CGFloat] = [10, 20, 30, 40, 50, 60]
            let images = widths.map { Self.makeImage(width: $0, height: 5) }

            let parts = try await client.encodeImages(images)

            #expect(parts.count == 6)
            let decoded = try parts.map { try decodedImage(from: $0).size.width }
            #expect(decoded == widths)
        }

        @Test
        func `A cancelled task stops encoding`() async {
            let images = (0 ..< 6).map { _ in Self.makeImage(width: 400, height: 400) }
            let client = client
            let task = Task {
                withUnsafeCurrentTask { $0?.cancel() }
                return try await client.encodeImages(images)
            }
            await #expect(throws: CancellationError.self) {
                _ = try await task.value
            }
        }

        @Test
        func `encodeImages drops images beyond the configured maxImages`() async throws {
            let capped = GeminiAPIClient(configuration: GeminiTestSupport.makeConfiguration(maxImages: 2))
            let image = Self.makeImage(width: 10, height: 10)

            let recorder = LLMLogRecorder()
            let parts = try await recorder.record { try await capped.encodeImages([image, image, image]) }

            #expect(parts.count == 2)
            #expect(recorder.messages(at: .warning) == ["encodeImages: dropping 1 image(s) over the configured maxImages of 2"])
            #expect(recorder.entries.first?.category == "Gemini")
        }

        @Test
        func `A negative maxImages counts as zero`() async throws {
            let none = GeminiAPIClient(configuration: GeminiTestSupport.makeConfiguration(maxImages: -1))
            let parts = try await none.encodeImages([Self.makeImage(width: 10, height: 10)])
            #expect(parts.isEmpty)
        }
    }
#endif
