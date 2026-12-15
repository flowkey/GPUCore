#if os(Android)
import CVulkan
import GPUCore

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

extension VulkanDevice {
    /// A texture of YCbCr planes, which `replacePlanes(of:with:)` uploads, sampled only through `sampler`.
    ///
    /// `sampler` is from `makeSampler(hardwareBufferFormat:)` with a format from `init(uploadedPlanesOf:…)`, fixed
    /// into the pipeline's slot. The texture reads as RGBA, so its `format` is `rgba8Unorm`, and it has no usage,
    /// because it can only be uploaded to as planes and sampled.
    ///
    /// Nil when either size isn't positive and even, as 4:2:0 images need, or is too large, or Vulkan refuses the image
    /// or its memory.
    public func makeTexture(planesWidth width: Int, height: Int, sampler: VulkanSampler) -> VulkanTexture? {
        guard
            let hardwareBufferFormat = sampler.hardwareBufferFormat,
            hardwareBufferFormat.externalFormat == 0,
            let conversion = sampler.conversion,
            Self.planeCount(of: hardwareBufferFormat.format) != nil,
            width > 0,
            height > 0,
            width.isMultiple(of: 2),
            height.isMultiple(of: 2),
            width <= maximumTextureSize,
            height <= maximumTextureSize
        else {
            return nil
        }

        let format = hardwareBufferFormat.format
        let extent = VkExtent3D(width: UInt32(width), height: UInt32(height), depth: 1)
        var imageDescription = VulkanContext.externalImageDescription(format: format, extent: extent)
        imageDescription.usage |= VkImageUsageFlags(VK_IMAGE_USAGE_TRANSFER_DST_BIT.rawValue)

        let functions = context.functions
        let device = context.device
        var image: VulkanNullable<VkImage> = VK_NULL_HANDLE
        guard functions.vkCreateImage(device, &imageDescription, nil, &image) == VK_SUCCESS, let image = nonNull(image)
        else {
            return nil
        }

        var requirements = VkMemoryRequirements()
        functions.vkGetImageMemoryRequirements(device, image, &requirements)
        let allocation = context.memory.allocate(requirements, for: .geometry, device: device, functions: functions)
        guard
            let allocation,
            functions.vkBindImageMemory(device, image, allocation.memory, 0) == VK_SUCCESS,
            let view = context.makeConvertingView(of: image, format: format, conversion: conversion)
        else {
            functions.vkDestroyImage(device, image, nil)
            if let allocation {
                VulkanMemory.free(allocation, device: device, functions: functions)
            }

            return nil
        }

        let descriptor = GPUTextureDescriptor(
            width: width,
            height: height,
            format: .rgba8Unorm,
            isMipmapped: false,
            sampleCount: 1,
            usage: []
        )

        let texture = VulkanTexture(
            image: image,
            view: view,
            ownership: .uploadedPlanes(allocation.memory, sampler: sampler),
            descriptor: descriptor,
            vulkanFormat: format,
            aspect: VkImageAspectFlags(VK_IMAGE_ASPECT_COLOR_BIT.rawValue),
            context: context
        )

        let shaderRead = VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL
        pendingCommands.append(VulkanPendingCommand(record: { [unowned self] commandBuffer in
            barrier(texture, levels: 0 ..< 1, from: VK_IMAGE_LAYOUT_UNDEFINED, to: shaderRead, in: commandBuffer)
        }))

        texture.layout = shaderRead
        return texture
    }

    /// Replaces the planes of a texture from `makeTexture(planesWidth:height:sampler:)`.
    ///
    /// `planes` holds them packed back to back: the luma, then either the chroma pairs or Cb and then Cr, as the
    /// texture's format has two or three planes. Chroma planes are half the size.
    public func replacePlanes(of texture: VulkanTexture, with planes: UnsafeRawBufferPointer) {
        guard
            case .uploadedPlanes = texture.ownership,
            let planeCount = Self.planeCount(of: texture.vulkanFormat),
            let source = planes.baseAddress
        else {
            return
        }

        let chromaWidth = texture.width / 2
        let chromaHeight = texture.height / 2
        let chromaBytesPerPixel = planeCount == 2 ? 2 : 1
        let planeExtents = [(texture.width, texture.height)]
            + Array(repeating: (chromaWidth, chromaHeight), count: planeCount - 1)
        let planeByteCounts = [texture.width * texture.height]
            + Array(repeating: chromaWidth * chromaHeight * chromaBytesPerPixel, count: planeCount - 1)
        let byteCount = planeByteCounts.reduce(0, +)
        guard planes.count >= byteCount else {
            return
        }

        let usage = VkBufferUsageFlags(VK_BUFFER_USAGE_TRANSFER_SRC_BIT.rawValue)
        let uploadBuffer = VulkanBuffer(context: context, byteCount: byteCount, usage: usage, memoryUse: .staging)
        guard let uploadBuffer, let destination = uploadBuffer.hostAddress else {
            return
        }

        destination.copyMemory(from: source, byteCount: byteCount)

        let aspects = [VK_IMAGE_ASPECT_PLANE_0_BIT, VK_IMAGE_ASPECT_PLANE_1_BIT, VK_IMAGE_ASPECT_PLANE_2_BIT]
        var regions: [VkBufferImageCopy] = []
        var offset = 0
        for plane in 0 ..< planeCount {
            var region = VkBufferImageCopy()
            region.bufferOffset = VkDeviceSize(offset)
            region.imageSubresource = VkImageSubresourceLayers(
                aspectMask: VkImageAspectFlags(aspects[plane].rawValue),
                mipLevel: 0,
                baseArrayLayer: 0,
                layerCount: 1
            )

            let (width, height) = planeExtents[plane]
            region.imageExtent = VkExtent3D(width: UInt32(width), height: UInt32(height), depth: 1)
            regions.append(region)
            offset += planeByteCounts[plane]
        }

        pendingCommands.append(VulkanPendingCommand(record: { [unowned self] commandBuffer in
            transition(texture, to: VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, in: commandBuffer)
            context.functions.vkCmdCopyBufferToImage(
                commandBuffer,
                uploadBuffer.buffer,
                texture.image,
                VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
                UInt32(regions.count),
                regions
            )

            transition(texture, to: VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL, in: commandBuffer)
        }))
    }

    /// The planes of the 4:2:0 formats planes can be uploaded to, or nil for any other format.
    private static func planeCount(of format: VkFormat) -> Int? {
        switch format {
        case VK_FORMAT_G8_B8R8_2PLANE_420_UNORM: 2
        case VK_FORMAT_G8_B8_R8_3PLANE_420_UNORM: 3
        default: nil
        }
    }
}
#endif
