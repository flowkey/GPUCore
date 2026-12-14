#if os(Android) || os(Linux)
import CVulkan
import GPUCore

/// A sampler, and the YCbCr conversion it applies when it samples hardware-buffer textures.
///
/// The class is `@unchecked Sendable` because every stored property is set once in `init`, and Vulkan needs external
/// synchronization of a sampler and its conversion only to destroy them, which `deinit` does after the last reference.
public final class VulkanSampler: @unchecked Sendable {
    let sampler: VkSampler
    /// Images sampled with it need views made with the same conversion.
    let conversion: VkSamplerYcbcrConversion?
    #if os(Android)
    /// The format the conversion was made for, which images sampled with it are made with.
    let hardwareBufferFormat: VulkanHardwareBufferFormat?
    #endif
    private let context: VulkanContext

    init(sampler: VkSampler, context: VulkanContext) {
        self.sampler = sampler
        conversion = nil
        #if os(Android)
        hardwareBufferFormat = nil
        #endif
        self.context = context
    }

    #if os(Android)
    init(
        sampler: VkSampler,
        conversion: VkSamplerYcbcrConversion,
        hardwareBufferFormat: VulkanHardwareBufferFormat,
        context: VulkanContext
    ) {
        self.sampler = sampler
        self.conversion = conversion
        self.hardwareBufferFormat = hardwareBufferFormat
        self.context = context
    }
    #endif

    deinit {
        context.functions.vkDestroySampler(context.device, sampler, nil)
        if let conversion {
            context.hardwareBuffers?.vkDestroySamplerYcbcrConversion(context.device, conversion, nil)
        }
    }
}

extension VulkanDevice {
    public func makeSampler(_ descriptor: GPUSamplerDescriptor) -> VulkanSampler? {
        let filter = descriptor.filtersLinearly ? VK_FILTER_LINEAR : VK_FILTER_NEAREST
        let filtersMipmaps = descriptor.filtersMipmapsLinearly
        var samplerDescription = Self.clampedSamplerDescription(filter: filter)
        samplerDescription.mipmapMode = filtersMipmaps ? VK_SAMPLER_MIPMAP_MODE_LINEAR : VK_SAMPLER_MIPMAP_MODE_NEAREST
        // Without linear mip filtering only level 0 is sampled, as the descriptor promises.
        samplerDescription.maxLod = filtersMipmaps ? VK_LOD_CLAMP_NONE : 0

        var sampler: VulkanNullable<VkSampler> = VK_NULL_HANDLE
        let result = context.functions.vkCreateSampler(context.device, &samplerDescription, nil, &sampler)
        guard result == VK_SUCCESS, let sampler = nonNull(sampler) else {
            return nil
        }

        return VulkanSampler(sampler: sampler, context: context)
    }

    /// A sampler clamped to the edges that filters with `filter` and samples the nearest mip level.
    static func clampedSamplerDescription(filter: VkFilter) -> VkSamplerCreateInfo {
        var samplerDescription = VkSamplerCreateInfo()
        samplerDescription.sType = VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO
        samplerDescription.magFilter = filter
        samplerDescription.minFilter = filter
        samplerDescription.mipmapMode = VK_SAMPLER_MIPMAP_MODE_NEAREST
        samplerDescription.addressModeU = VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE
        samplerDescription.addressModeV = VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE
        samplerDescription.addressModeW = VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE
        return samplerDescription
    }

    #if os(Android)
    /// A sampler converting hardware-buffer images of `format` from YCbCr, for a pipeline's `fixedSampler`.
    ///
    /// Nil when the device cannot import hardware buffers, `format.swizzle` has fewer than four components, or Vulkan
    /// refuses the conversion or the sampler.
    public func makeSampler(hardwareBufferFormat format: VulkanHardwareBufferFormat) -> VulkanSampler? {
        guard format.swizzle.count >= 4, let functions = context.hardwareBuffers else {
            return nil
        }

        let filter = format.filtersChromaLinearly ? VK_FILTER_LINEAR : VK_FILTER_NEAREST

        var externalFormat = VkExternalFormatANDROID()
        externalFormat.sType = VK_STRUCTURE_TYPE_EXTERNAL_FORMAT_ANDROID
        externalFormat.externalFormat = format.externalFormat

        var conversionDescription = VkSamplerYcbcrConversionCreateInfo()
        conversionDescription.sType = VK_STRUCTURE_TYPE_SAMPLER_YCBCR_CONVERSION_CREATE_INFO
        conversionDescription.format = format.format
        conversionDescription.ycbcrModel = format.model
        conversionDescription.ycbcrRange = format.range
        conversionDescription.components = VkComponentMapping(
            r: VkComponentSwizzle(format.swizzle[0]),
            g: VkComponentSwizzle(format.swizzle[1]),
            b: VkComponentSwizzle(format.swizzle[2]),
            a: VkComponentSwizzle(format.swizzle[3])
        )

        conversionDescription.xChromaOffset = format.xChromaOffset
        conversionDescription.yChromaOffset = format.yChromaOffset
        conversionDescription.chromaFilter = filter

        var conversion: VulkanNullable<VkSamplerYcbcrConversion> = VK_NULL_HANDLE
        let conversionResult = CVulkanCreateExternalFormatConversion(
            functions.vkCreateSamplerYcbcrConversion,
            context.device,
            conversionDescription,
            externalFormat,
            &conversion
        )

        guard conversionResult == VK_SUCCESS, let conversion = nonNull(conversion) else {
            return nil
        }

        var conversionUse = VkSamplerYcbcrConversionInfo()
        conversionUse.sType = VK_STRUCTURE_TYPE_SAMPLER_YCBCR_CONVERSION_INFO
        conversionUse.conversion = conversion

        // Without separate reconstruction filtering, the sampler filters as the conversion does.
        let samplerDescription = Self.clampedSamplerDescription(filter: filter)
        var sampler: VulkanNullable<VkSampler> = VK_NULL_HANDLE
        let samplerResult = CVulkanCreateConvertingSampler(
            context.functions.vkCreateSampler,
            context.device,
            samplerDescription,
            conversionUse,
            &sampler
        )

        guard samplerResult == VK_SUCCESS, let sampler = nonNull(sampler) else {
            functions.vkDestroySamplerYcbcrConversion(context.device, conversion, nil)
            return nil
        }

        return VulkanSampler(
            sampler: sampler,
            conversion: conversion,
            hardwareBufferFormat: format,
            context: context
        )
    }
    #endif
}
#endif
