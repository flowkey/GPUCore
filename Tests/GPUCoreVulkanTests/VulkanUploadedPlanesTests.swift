#if os(Android) || os(Linux)
import CVulkan
import GPUCore
@testable import GPUCoreVulkan
import Testing

/// Textures of YCbCr planes uploaded from memory, as copied video frames are.
@Suite(.serialized) struct VulkanUploadedPlanesTests {
    /// Narrow-range luma 235 over 16, with neutral chroma, reads as white over black from two or three planes.
    @Test(arguments: [VK_FORMAT_G8_B8R8_2PLANE_420_UNORM, VK_FORMAT_G8_B8_R8_3PLANE_420_UNORM])
    func uploadedPlanesAreSampledThroughTheirConversion(format: VkFormat) throws {
        #if os(Android)
        let test = try VulkanTestDevice(surfaces: false)
        let identity = VK_COMPONENT_SWIZZLE_IDENTITY.rawValue
        let planesFormat = VulkanHardwareBufferFormat(
            uploadedPlanesOf: format,
            model: VK_SAMPLER_YCBCR_MODEL_CONVERSION_YCBCR_709,
            range: VK_SAMPLER_YCBCR_RANGE_ITU_NARROW,
            swizzle: [identity, identity, identity, identity],
            context: test.context
        )

        guard let planesFormat else {
            try Test.cancel("the device can't sample \(format) through a conversion")
        }

        let sampler = try #require(test.device.makeSampler(hardwareBufferFormat: planesFormat))
        let texture = try #require(test.device.makeTexture(planesWidth: 16, height: 16, sampler: sampler))
        let luma = [UInt8](repeating: 235, count: 16 * 8) + [UInt8](repeating: 16, count: 16 * 8)
        let chroma = [UInt8](repeating: 128, count: 8 * 8 * 2)
        (luma + chroma).withUnsafeBytes { test.device.replacePlanes(of: texture, with: $0) }

        let pipeline = try test.makeCopyPipeline(on: test.device, fixedSampler: sampler)
        let target = try test.makeColorTarget(width: 16, height: 16)
        try test.device.beginFrame()
        try test.device.beginPass(VulkanTestDevice.pass(into: target, clearColor: nil, area: nil))
        test.device.setPipeline(pipeline)
        test.device.setTextures([GPUTextureBinding(texture: texture, sampler: nil)])
        test.drawTriangle()
        test.device.endPass()
        try test.device.endFrame()

        let pixels = try #require(test.device.readPixels(of: target))
        let rowByteCount = 16 * 4
        #expect(Self.isClose(pixels.prefix(rowByteCount), to: [255, 255, 255, 255]), "\(pixels.prefix(rowByteCount))")
        #expect(Self.isClose(pixels.suffix(rowByteCount), to: [0, 0, 0, 255]), "\(pixels.suffix(rowByteCount))")
        test.finish()
        #else
        try Test.cancel("Converting samplers exist only on Android")
        #endif
    }

    /// Whether every pixel of `pixels` is within 8 of `color` in each channel.
    private static func isClose(_ pixels: ArraySlice<UInt8>, to color: [UInt8]) -> Bool {
        pixels.indices.allSatisfy { abs(Int(pixels[$0]) - Int(color[($0 - pixels.startIndex) % 4])) <= 8 }
    }
}
#endif
