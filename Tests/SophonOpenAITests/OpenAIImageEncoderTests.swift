//
//  OpenAIImageEncoderTests.swift
//  SophonOpenAITests
//
//  The client's image wrapper: the count cap with its warning, the retry
//  variant's size, and the client's own error type.
//

#if canImport(UIKit)
    import Foundation
    import SophonCore
    import SophonOpenAI
    import SophonTestSupport
    import Testing
    import UIKit

    @MainActor
    struct OpenAIImageEncoderTests {
        private func makeClient(maxImages: Int = 6) -> GroqAPIClient {
            GroqAPIClient(configuration: GroqClientConfiguration(
                keychainAccount: "com.sophon.tests.groq", defaults: LLMTestSupport.makeDefaults(), maxImages: maxImages
            ))
        }

        private static func makeImage(width: CGFloat, height: CGFloat) -> UIImage {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
                UIColor.systemGreen.setFill()
                context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            }
        }

        private func size(of part: LLMPart) throws -> CGSize {
            guard case let .inlineData(mimeType, base64) = part else { throw OpenAIError.imageEncodingFailed }
            #expect(mimeType == "image/jpeg")
            let data = try #require(Data(base64Encoded: base64))
            return try #require(UIImage(data: data)).size
        }

        @Test
        func `Images past the cap are dropped with a warning`() async throws {
            let recorder = LLMLogRecorder()
            let image = Self.makeImage(width: 10, height: 10)

            let parts = try await recorder.record { try await makeClient(maxImages: 2).encodeImages([image, image, image]) }

            #expect(parts.count == 2)
            #expect(recorder.messages(at: .warning) == ["encodeImages: dropping 1 image(s) over the configured maxImages of 2"])
        }

        @Test
        func `The retry variant decides the size`() async throws {
            let big = Self.makeImage(width: 3000, height: 1500)
            let client = makeClient()

            let full = try await client.encodeImages([big], variant: LLMRequestVariant(useCompressedImages: false, modelID: "m"))
            let compressed = try await client.encodeImages([big], variant: LLMRequestVariant(useCompressedImages: true, modelID: "m"))
            let custom = try await client.encodeImages([big], maxDimension: 300)

            #expect(try size(of: #require(full.first)) == CGSize(width: 2048, height: 1024))
            #expect(try size(of: #require(compressed.first)) == CGSize(width: 1024, height: 512))
            #expect(try size(of: #require(custom.first)) == CGSize(width: 300, height: 150))
        }
    }
#endif
