#if os(Android)
import CVulkan

extension VulkanHardwareBufferFormat {
    /// How YCbCr planes uploaded to a texture of `format` are sampled, `format` being a multi-planar 4:2:0 format.
    ///
    /// Nil when the device can't import hardware buffers, which enables the conversion, or can't upload to and sample
    /// `format` with a chroma location it supports.
    public init?(
        uploadedPlanesOf format: VkFormat,
        model: VkSamplerYcbcrModelConversion,
        range: VkSamplerYcbcrRange,
        swizzle: [UInt32],
        context: VulkanContext
    ) {
        var properties = VkFormatProperties()
        context.instanceFunctions.vkGetPhysicalDeviceFormatProperties(context.physicalDevice, format, &properties)
        let features = properties.optimalTilingFeatures
        func supports(_ feature: VkFormatFeatureFlagBits) -> Bool {
            features & VkFormatFeatureFlags(feature.rawValue) != 0
        }

        let supportsMidpoint = supports(VK_FORMAT_FEATURE_MIDPOINT_CHROMA_SAMPLES_BIT)
        let supportsCosited = supports(VK_FORMAT_FEATURE_COSITED_CHROMA_SAMPLES_BIT)
        guard
            context.hardwareBuffers != nil,
            supports(VK_FORMAT_FEATURE_SAMPLED_IMAGE_BIT),
            supports(VK_FORMAT_FEATURE_TRANSFER_DST_BIT),
            supportsMidpoint || supportsCosited
        else {
            return nil
        }

        // Video sites 4:2:0 chroma with the left luma sample and between the rows, as H.264 and HEVC default to.
        let cosited = VK_CHROMA_LOCATION_COSITED_EVEN
        let midpoint = VK_CHROMA_LOCATION_MIDPOINT

        self.init(
            format: format,
            externalFormat: 0,
            model: model,
            range: range,
            swizzle: swizzle,
            xChromaOffset: supportsCosited ? cosited : midpoint,
            yChromaOffset: supportsMidpoint ? midpoint : cosited,
            filtersChromaLinearly: supports(VK_FORMAT_FEATURE_SAMPLED_IMAGE_YCBCR_CONVERSION_LINEAR_FILTER_BIT)
        )
    }
}
#endif
