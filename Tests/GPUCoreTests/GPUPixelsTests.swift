import GPUCore
import Testing

@Suite struct GPUPixelsTests {
    @Test func everyFormatReadsAsTheShaderSamplesIt() {
        let bytes: [UInt8] = [10, 20, 30, 40]
        let expectations: [(GPUTextureFormat, [UInt8])] = [
            (.rgba8Unorm, [10, 20, 30, 40]),
            (.bgra8Unorm, [30, 20, 10, 40]),
            (.luminanceAlpha8Unorm, [10, 10, 10, 20, 30, 30, 30, 40]),
            (.alpha8Unorm, [0, 0, 0, 10, 0, 0, 0, 20, 0, 0, 0, 30, 0, 0, 0, 40]),
        ]

        for (format, rgba) in expectations {
            #expect(bytes.withUnsafeBytes { format.rgbaPixels($0) } == rgba)
        }
    }

    @Test func rowsMustFitTheBufferWithoutOverflowing() {
        let bytes = [UInt8](repeating: 0, count: 64)
        bytes.withUnsafeBytes { buffer in
            #expect(buffer.holdsRows(4, bytesPerRow: 16, packedBytesPerRow: 16))
            #expect(!buffer.holdsRows(5, bytesPerRow: 16, packedBytesPerRow: 16))
            #expect(!buffer.holdsRows(2, bytesPerRow: 8, packedBytesPerRow: 16))
            #expect(!buffer.holdsRows(2, bytesPerRow: Int.max, packedBytesPerRow: 16))
        }
    }

    @Test func aMipmappedTextureHasLevelsDownToOnePixel() {
        let descriptor = GPUTextureDescriptor(
            width: 300,
            height: 20,
            format: .rgba8Unorm,
            isMipmapped: true,
            sampleCount: 1,
            usage: .sampled
        )

        #expect(descriptor.mipLevelCount == 9)
    }
}
