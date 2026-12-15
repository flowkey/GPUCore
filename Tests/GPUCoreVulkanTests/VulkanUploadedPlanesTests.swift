#if os(Android) || os(Linux)
import CVulkan
import GPUCore
@testable import GPUCoreVulkan
import Testing

/// Textures of YCbCr planes uploaded from memory, as copied video frames are.
@Suite(.serialized) struct VulkanUploadedPlanesTests {
    /// Full-range planes of strong Cr and weak Cb read as red, from two or three planes, and from Cr, Cb pairs whose
    /// swizzle swaps them back.
    @Test(arguments: [
        (VK_FORMAT_G8_B8R8_2PLANE_420_UNORM, false),
        (VK_FORMAT_G8_B8R8_2PLANE_420_UNORM, true),
        (VK_FORMAT_G8_B8_R8_3PLANE_420_UNORM, false),
    ])
    func uploadedPlanesAreSampledThroughTheirConversion(format: VkFormat, crIsFirst: Bool) throws {
        #if os(Android)
        let test = try VulkanTestDevice(surfaces: false)
        let identity = VK_COMPONENT_SWIZZLE_IDENTITY.rawValue
        let swizzle = crIsFirst
            ? [VK_COMPONENT_SWIZZLE_B.rawValue, identity, VK_COMPONENT_SWIZZLE_R.rawValue, identity]
            : [identity, identity, identity, identity]

        let planesFormat = VulkanHardwareBufferFormat(
            uploadedPlanesOf: format,
            model: VK_SAMPLER_YCBCR_MODEL_CONVERSION_YCBCR_709,
            range: VK_SAMPLER_YCBCR_RANGE_ITU_FULL,
            swizzle: swizzle,
            context: test.context
        )

        guard let planesFormat else {
            try Test.cancel("the device can't sample \(format) through a conversion")
        }

        let sampler = try #require(test.device.makeSampler(hardwareBufferFormat: planesFormat))
        let texture = try #require(test.device.makeTexture(planesWidth: 16, height: 16, sampler: sampler))
        let (cb, cr): (UInt8, UInt8) = (90, 240)
        let luma = [UInt8](repeating: 54, count: 16 * 16)
        let chromaCount = 8 * 8
        let chroma: [UInt8] = if format == VK_FORMAT_G8_B8_R8_3PLANE_420_UNORM {
            [UInt8](repeating: cb, count: chromaCount) + [UInt8](repeating: cr, count: chromaCount)
        } else {
            Array([[UInt8]](repeating: crIsFirst ? [cr, cb] : [cb, cr], count: chromaCount).joined())
        }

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

        // BT.709 full range: Y 54, Cb 90, Cr 240 is about (230, 9, 0).
        let pixels = try #require(test.device.readPixels(of: target))
        #expect(Self.isClose(pixels[...], to: [230, 9, 0, 255]), "\(pixels.prefix(4))")
        test.finish()
        #else
        try Test.cancel("Converting samplers exist only on Android")
        #endif
    }

    /// Uploads wait in staging buffers of their own, and reuse them once the frames reading them have finished.
    @Test func stagingBuffersAreReusedOnceTheirFramesFinish() throws {
        #if os(Android)
        let test = try VulkanTestDevice(surfaces: false)
        let planesFormat = VulkanHardwareBufferFormat(
            uploadedPlanesOf: VK_FORMAT_G8_B8R8_2PLANE_420_UNORM,
            model: VK_SAMPLER_YCBCR_MODEL_CONVERSION_YCBCR_709,
            range: VK_SAMPLER_YCBCR_RANGE_ITU_FULL,
            swizzle: [UInt32](repeating: VK_COMPONENT_SWIZZLE_IDENTITY.rawValue, count: 4),
            context: test.context
        )

        guard let planesFormat else {
            try Test.cancel("the device can't sample two-plane images through a conversion")
        }

        let sampler = try #require(test.device.makeSampler(hardwareBufferFormat: planesFormat))
        let texture = try #require(test.device.makeTexture(planesWidth: 16, height: 16, sampler: sampler))
        let planes = [UInt8](repeating: 128, count: 16 * 16 * 3 / 2)
        for _ in 0 ..< 3 {
            for _ in 0 ..< 2 {
                planes.withUnsafeBytes { test.device.replacePlanes(of: texture, with: $0) }
            }

            #expect(texture.planeStagingBuffers.count == 2)
            try test.device.beginFrame()
            try test.device.endFrame()
            test.device.waitUntilIdle()
        }

        // Uploads no frame has run yet can outnumber the buffers that are kept.
        for _ in 0 ..< 5 {
            planes.withUnsafeBytes { test.device.replacePlanes(of: texture, with: $0) }
        }

        #expect(texture.planeStagingBuffers.count == VulkanDevice.framesInFlight + 1)
        try test.device.beginFrame()
        try test.device.endFrame()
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
