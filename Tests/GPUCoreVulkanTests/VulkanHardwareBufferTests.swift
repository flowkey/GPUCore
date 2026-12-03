#if os(Android) || os(Linux)
import CVulkan
@testable import GPUCoreVulkan
import Testing

/// Hardware-buffer textures, without a decoder to make buffers.
@Suite(.serialized) struct VulkanHardwareBufferTests {
    /// A caller corrects a format the driver reports wrongly, so the texture's image must take the sampler's.
    @Test func aHardwareBufferImageHasTheFormatOfItsSampler() throws {
        #if os(Android)
        let test = try VulkanTestDevice(surfaces: false)
        if test.context.hardwareBuffers == nil {
            try Test.cancel("the device can't import hardware buffers")
        }

        let identity = VK_COMPONENT_SWIZZLE_IDENTITY.rawValue
        let correctedFormat = VulkanHardwareBufferFormat(
            format: VK_FORMAT_G8_B8R8_2PLANE_420_UNORM,
            externalFormat: 0,
            model: VK_SAMPLER_YCBCR_MODEL_CONVERSION_YCBCR_709,
            range: VK_SAMPLER_YCBCR_RANGE_ITU_NARROW,
            swizzle: [identity, identity, identity, identity],
            xChromaOffset: VK_CHROMA_LOCATION_MIDPOINT,
            yChromaOffset: VK_CHROMA_LOCATION_MIDPOINT,
            filtersChromaLinearly: false
        )

        let sampler = try #require(test.device.makeSampler(hardwareBufferFormat: correctedFormat))
        let samplerFormat = try #require(sampler.hardwareBufferFormat)
        let extent = VkExtent3D(width: 16, height: 16, depth: 1)
        let imageDescription = VulkanDevice.externalImageDescription(format: samplerFormat.format, extent: extent)

        #expect(samplerFormat == correctedFormat)
        #expect(imageDescription.format == correctedFormat.format)
        test.finish()
        #else
        try Test.cancel("AHardwareBuffer exists only on Android")
        #endif
    }
}
#endif
