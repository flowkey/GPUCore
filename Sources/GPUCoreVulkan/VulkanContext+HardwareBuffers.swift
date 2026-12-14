#if os(Android)
import CVulkan
import GPUCore

extension VulkanContext {
    /// A texture sharing the memory of `hardwareBuffer`, an `AHardwareBuffer *`, so no pixel is copied.
    ///
    /// It samples only through `sampler`, from `makeSampler(hardwareBufferFormat:)`, fixed into the pipeline's slot.
    /// The image is made with the sampler's format, which callers may have corrected from what the driver reports. It
    /// reads as RGBA, so its `format` is `rgba8Unorm`. It has no usage, because it can't be uploaded to, copied, read
    /// back or drawn into. The buffer must outlive it.
    ///
    /// `properties` are the buffer's, which the caller has already read to choose the sampler. It needs no device, so
    /// any thread may import, and the texture is destroyed on the thread that lets go of it last.
    ///
    /// Nil when either size isn't positive or doesn't fit 32 bits, or Vulkan refuses the import.
    public func makeTexture(
        hardwareBuffer: OpaquePointer,
        properties: VulkanHardwareBufferProperties,
        width: Int,
        height: Int,
        sampler: VulkanSampler
    ) -> VulkanTexture? {
        guard
            let conversion = sampler.conversion,
            let hardwareBufferFormat = sampler.hardwareBufferFormat,
            properties.memoryTypeBits != 0,
            width > 0,
            height > 0,
            let imageWidth = UInt32(exactly: width),
            let imageHeight = UInt32(exactly: height)
        else {
            return nil
        }

        let format = hardwareBufferFormat.format
        let imageExtent = VkExtent3D(width: imageWidth, height: imageHeight, depth: 1)
        guard let image = makeExternalImage(format: hardwareBufferFormat, extent: imageExtent) else {
            return nil
        }

        guard let memory = importMemory(of: hardwareBuffer, properties: properties, image: image) else {
            functions.vkDestroyImage(device, image, nil)
            return nil
        }

        guard
            functions.vkBindImageMemory(device, image, memory, 0) == VK_SUCCESS,
            let view = makeConvertingView(of: image, format: format, conversion: conversion)
        else {
            functions.vkDestroyImage(device, image, nil)
            functions.vkFreeMemory(device, memory, nil)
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

        return VulkanTexture(
            image: image,
            view: view,
            ownership: .imported(memory, sampler: sampler),
            descriptor: descriptor,
            vulkanFormat: format,
            aspect: VkImageAspectFlags(VK_IMAGE_ASPECT_COLOR_BIT.rawValue),
            context: self
        )
    }

    private func makeExternalImage(format: VulkanHardwareBufferFormat, extent: VkExtent3D) -> VkImage? {
        var externalFormat = VkExternalFormatANDROID()
        externalFormat.sType = VK_STRUCTURE_TYPE_EXTERNAL_FORMAT_ANDROID
        externalFormat.externalFormat = format.externalFormat

        var externalMemory = VkExternalMemoryImageCreateInfo()
        externalMemory.sType = VK_STRUCTURE_TYPE_EXTERNAL_MEMORY_IMAGE_CREATE_INFO
        let handleType = VK_EXTERNAL_MEMORY_HANDLE_TYPE_ANDROID_HARDWARE_BUFFER_BIT_ANDROID
        externalMemory.handleTypes = VkExternalMemoryHandleTypeFlags(handleType.rawValue)

        let imageDescription = Self.externalImageDescription(format: format.format, extent: extent)
        var image: VulkanNullable<VkImage> = VK_NULL_HANDLE
        let result = CVulkanCreateExternalImage(
            functions.vkCreateImage,
            device,
            imageDescription,
            externalMemory,
            externalFormat,
            &image
        )

        return result == VK_SUCCESS ? nonNull(image) : nil
    }

    /// A sampled 2D image of one level and layer, of `format`, which is `UNDEFINED` for an external format.
    static func externalImageDescription(format: VkFormat, extent: VkExtent3D) -> VkImageCreateInfo {
        var imageDescription = VkImageCreateInfo()
        imageDescription.sType = VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO
        imageDescription.imageType = VK_IMAGE_TYPE_2D
        imageDescription.format = format
        imageDescription.extent = extent
        imageDescription.mipLevels = 1
        imageDescription.arrayLayers = 1
        imageDescription.samples = VK_SAMPLE_COUNT_1_BIT
        imageDescription.tiling = VK_IMAGE_TILING_OPTIMAL
        imageDescription.usage = VkImageUsageFlags(VK_IMAGE_USAGE_SAMPLED_BIT.rawValue)
        imageDescription.sharingMode = VK_SHARING_MODE_EXCLUSIVE
        imageDescription.initialLayout = VK_IMAGE_LAYOUT_UNDEFINED
        return imageDescription
    }

    /// The buffer's memory as a dedicated allocation of `image`, in the first memory type the buffer allows.
    private func importMemory(
        of hardwareBuffer: OpaquePointer,
        properties: VulkanHardwareBufferProperties,
        image: VkImage
    ) -> VkDeviceMemory? {
        var dedicated = VkMemoryDedicatedAllocateInfo()
        dedicated.sType = VK_STRUCTURE_TYPE_MEMORY_DEDICATED_ALLOCATE_INFO
        dedicated.image = image

        var bufferImport = VkImportAndroidHardwareBufferInfoANDROID()
        bufferImport.sType = VK_STRUCTURE_TYPE_IMPORT_ANDROID_HARDWARE_BUFFER_INFO_ANDROID
        bufferImport.buffer = hardwareBuffer

        var allocation = VkMemoryAllocateInfo()
        allocation.sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO
        allocation.allocationSize = properties.allocationSize
        allocation.memoryTypeIndex = UInt32(clamping: properties.memoryTypeBits.trailingZeroBitCount)

        var memory: VulkanNullable<VkDeviceMemory> = VK_NULL_HANDLE
        let result = CVulkanImportHardwareBufferMemory(
            functions.vkAllocateMemory,
            device,
            allocation,
            bufferImport,
            dedicated,
            &memory
        )

        return result == VK_SUCCESS ? nonNull(memory) : nil
    }

    private func makeConvertingView(
        of image: VkImage,
        format: VkFormat,
        conversion: VkSamplerYcbcrConversion
    ) -> VkImageView? {
        var conversionUse = VkSamplerYcbcrConversionInfo()
        conversionUse.sType = VK_STRUCTURE_TYPE_SAMPLER_YCBCR_CONVERSION_INFO
        conversionUse.conversion = conversion

        var viewDescription = VkImageViewCreateInfo()
        viewDescription.sType = VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO
        viewDescription.image = image
        viewDescription.viewType = VK_IMAGE_VIEW_TYPE_2D
        viewDescription.format = format
        viewDescription.components = VulkanContext.swizzle(.rgba8Unorm)
        viewDescription.subresourceRange = VkImageSubresourceRange(
            aspectMask: VkImageAspectFlags(VK_IMAGE_ASPECT_COLOR_BIT.rawValue),
            baseMipLevel: 0,
            levelCount: 1,
            baseArrayLayer: 0,
            layerCount: 1
        )

        var view: VulkanNullable<VkImageView> = VK_NULL_HANDLE
        let result = CVulkanCreateConvertingImageView(
            functions.vkCreateImageView,
            device,
            viewDescription,
            conversionUse,
            &view
        )

        return result == VK_SUCCESS ? nonNull(view) : nil
    }
}
#endif
