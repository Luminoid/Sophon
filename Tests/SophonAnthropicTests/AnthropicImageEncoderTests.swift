//
//  AnthropicImageEncoderTests.swift
//  SophonAnthropicTests
//
//  The client's image wrapper: the count cap with its warning and the retry
//  variant's size.
//

#if canImport(UIKit)
    import Foundation
    import SophonAnthropic
    import SophonCore
    import SophonTestSupport
    import Testing
    import UIKit

    @MainActor
    struct AnthropicImageEncoderTests {
        private func makeClient(maxImages: Int = 6) -> AnthropicAPIClient {
            AnthropicAPIClient(configuration: AnthropicClientConfiguration(
                keychainAccount: "com.sophon.tests.anthropic", defaults: LLMTestSupport.makeDefaults(), maxImages: maxImages
            ))
        }

        private static func makeImage(width: CGFloat, height: CGFloat) -> UIImage {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
                UIColor.systemBlue.setFill()
                context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            }
        }

        private func size(of part: LLMPart) throws -> CGSize {
            guard case let .inlineData(mimeType, base64) = part else { throw AnthropicError.imageEncodingFailed }
            #expect(mimeType == "image/jpeg")
            let data = try #require(Data(base64Encoded: base64))
            return try #require(UIImage(data: data)).size
        }

        @Test
        func `Images past the cap are dropped with a warning`() async throws {
            let recorder = LLMLogRecorder()
            let image = Self.makeImage(width: 10, height: 10)

            let parts = try await recorder.record { try await makeClient(maxImages: 1).encodeImages([image, image, image]) }

            #expect(parts.count == 1)
            #expect(recorder.messages(at: .warning) == ["encodeImages: dropping 2 image(s) over the configured maxImages of 1"])
        }

        @Test
        func `The retry variant decides the size`() async throws {
            let big = Self.makeImage(width: 1500, height: 3000)
            let client = makeClient()

            let full = try await client.encodeImages([big], variant: LLMRequestVariant(useCompressedImages: false, modelID: "m"))
            let compressed = try await client.encodeImages([big], variant: LLMRequestVariant(useCompressedImages: true, modelID: "m"))

            #expect(try size(of: #require(full.first)) == CGSize(width: 1024, height: 2048))
            #expect(try size(of: #require(compressed.first)) == CGSize(width: 512, height: 1024))
        }
    }
#endif
