#if os(Android) || os(Linux)
import CVulkan

#if os(Android)
/// The YCbCr conversion of one hardware-buffer format, and a sampler applying it.
///
/// Pipelines sampling such images take the sampler as an immutable sampler. It is destroyed by `destroy`, once
/// nothing using it is in flight.
public final class VulkanYcbcrSampler: @unchecked Sendable {
    public let format: VulkanHardwareBufferFormat
    public let conversion: VkSamplerYcbcrConversion
    public let sampler: VkSampler
    private let context: VulkanContext

    /// The conversion and sampler for `format`.
    ///
    /// Nil when the device cannot import hardware buffers, `format.swizzle` has fewer than four components, or Vulkan
    /// refuses the conversion or the sampler.
    public init?(format: VulkanHardwareBufferFormat, context: VulkanContext) {
        guard format.swizzle.count >= 4, let functions = context.hardwareBuffers else {
            return nil
        }

        let filter = format.filtersChromaLinearly ? VK_FILTER_LINEAR : VK_FILTER_NEAREST
        var externalFormat = VkExternalFormatANDROID()
        externalFormat.sType = VK_STRUCTURE_TYPE_EXTERNAL_FORMAT_ANDROID
        externalFormat.externalFormat = format.externalFormat
        var conversionInfo = VkSamplerYcbcrConversionCreateInfo()
        conversionInfo.sType = VK_STRUCTURE_TYPE_SAMPLER_YCBCR_CONVERSION_CREATE_INFO
        conversionInfo.format = format.format
        conversionInfo.ycbcrModel = format.model
        conversionInfo.ycbcrRange = format.range
        conversionInfo.components = VkComponentMapping(
            r: VkComponentSwizzle(format.swizzle[0]),
            g: VkComponentSwizzle(format.swizzle[1]),
            b: VkComponentSwizzle(format.swizzle[2]),
            a: VkComponentSwizzle(format.swizzle[3])
        )

        conversionInfo.xChromaOffset = format.xChromaOffset
        conversionInfo.yChromaOffset = format.yChromaOffset
        conversionInfo.chromaFilter = filter
        var conversion: VulkanNullable<VkSamplerYcbcrConversion> = VK_NULL_HANDLE
        let conversionResult = CVulkanCreateExternalFormatConversion(
            functions.vkCreateSamplerYcbcrConversion,
            context.device,
            conversionInfo,
            externalFormat,
            &conversion
        )

        guard conversionResult == VK_SUCCESS, let conversion = nonNull(conversion) else {
            return nil
        }

        var conversionUse = VkSamplerYcbcrConversionInfo()
        conversionUse.sType = VK_STRUCTURE_TYPE_SAMPLER_YCBCR_CONVERSION_INFO
        conversionUse.conversion = conversion
        var samplerInfo = VkSamplerCreateInfo()
        samplerInfo.sType = VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO
        // Without separate reconstruction filtering, the sampler filters as the conversion does.
        samplerInfo.magFilter = filter
        samplerInfo.minFilter = filter
        samplerInfo.mipmapMode = VK_SAMPLER_MIPMAP_MODE_NEAREST
        samplerInfo.addressModeU = VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE
        samplerInfo.addressModeV = VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE
        samplerInfo.addressModeW = VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE
        var sampler: VulkanNullable<VkSampler> = VK_NULL_HANDLE
        let samplerResult = CVulkanCreateConvertingSampler(
            context.functions.vkCreateSampler,
            context.device,
            samplerInfo,
            conversionUse,
            &sampler
        )

        guard samplerResult == VK_SUCCESS, let sampler = nonNull(sampler) else {
            functions.vkDestroySamplerYcbcrConversion(context.device, conversion, nil)
            return nil
        }

        self.format = format
        self.conversion = conversion
        self.sampler = sampler
        self.context = context
    }

    public func destroy() {
        context.functions.vkDestroySampler(context.device, sampler, nil)
        context.hardwareBuffers?.vkDestroySamplerYcbcrConversion(context.device, conversion, nil)
    }
}
#endif
#endif
