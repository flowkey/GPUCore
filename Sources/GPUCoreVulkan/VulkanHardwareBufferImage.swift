#if os(Android) || os(Linux)
import CVulkan

#if os(Android)
/// A hardware buffer imported as a sampled image, sharing its memory, so no pixel is copied.
///
/// The buffer must outlive it, and it is destroyed by `destroy` once nothing reading it is in flight. Its first use
/// acquires it from the foreign queue family (`acquireBarrier`).
public final class VulkanHardwareBufferImage: @unchecked Sendable {
    public let image: VkImage
    public let view: VkImageView
    public let width: Int
    public let height: Int

    private let memory: VkDeviceMemory
    private let context: VulkanContext

    /// Imports `buffer` for sampling with `sampler`.
    ///
    /// `buffer` is an `AHardwareBuffer *` of `width` x `height` pixels with `properties`. Nil when either size does not
    /// fit a `UInt32`, or Vulkan refuses the import.
    public init?(
        buffer: OpaquePointer,
        width: Int,
        height: Int,
        properties: VulkanHardwareBufferProperties,
        sampler: VulkanYcbcrSampler,
        context: VulkanContext
    ) {
        guard let imageWidth = UInt32(exactly: width), let imageHeight = UInt32(exactly: height) else {
            return nil
        }

        let functions = context.functions
        let device = context.device
        var externalFormat = VkExternalFormatANDROID()
        externalFormat.sType = VK_STRUCTURE_TYPE_EXTERNAL_FORMAT_ANDROID
        externalFormat.externalFormat = properties.format.externalFormat
        var externalMemory = VkExternalMemoryImageCreateInfo()
        externalMemory.sType = VK_STRUCTURE_TYPE_EXTERNAL_MEMORY_IMAGE_CREATE_INFO
        externalMemory.handleTypes = VkExternalMemoryHandleTypeFlags(
            VK_EXTERNAL_MEMORY_HANDLE_TYPE_ANDROID_HARDWARE_BUFFER_BIT_ANDROID.rawValue
        )

        var imageInfo = VkImageCreateInfo()
        imageInfo.sType = VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO
        imageInfo.imageType = VK_IMAGE_TYPE_2D
        imageInfo.format = properties.format.format
        imageInfo.extent = VkExtent3D(width: imageWidth, height: imageHeight, depth: 1)
        imageInfo.mipLevels = 1
        imageInfo.arrayLayers = 1
        imageInfo.samples = VK_SAMPLE_COUNT_1_BIT
        imageInfo.tiling = VK_IMAGE_TILING_OPTIMAL
        imageInfo.usage = VkImageUsageFlags(VK_IMAGE_USAGE_SAMPLED_BIT.rawValue)
        imageInfo.sharingMode = VK_SHARING_MODE_EXCLUSIVE
        imageInfo.initialLayout = VK_IMAGE_LAYOUT_UNDEFINED
        var image: VulkanNullable<VkImage> = VK_NULL_HANDLE
        let imageResult = CVulkanCreateExternalImage(
            functions.vkCreateImage,
            device,
            imageInfo,
            externalMemory,
            externalFormat,
            &image
        )

        guard imageResult == VK_SUCCESS, let image = nonNull(image) else {
            return nil
        }

        if properties.memoryTypeBits == 0 {
            functions.vkDestroyImage(device, image, nil)
            return nil
        }

        var dedicated = VkMemoryDedicatedAllocateInfo()
        dedicated.sType = VK_STRUCTURE_TYPE_MEMORY_DEDICATED_ALLOCATE_INFO
        dedicated.image = image
        var importInfo = VkImportAndroidHardwareBufferInfoANDROID()
        importInfo.sType = VK_STRUCTURE_TYPE_IMPORT_ANDROID_HARDWARE_BUFFER_INFO_ANDROID
        importInfo.buffer = buffer
        var allocateInfo = VkMemoryAllocateInfo()
        allocateInfo.sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO
        allocateInfo.allocationSize = properties.allocationSize
        allocateInfo.memoryTypeIndex = UInt32(properties.memoryTypeBits.trailingZeroBitCount)
        var memory: VulkanNullable<VkDeviceMemory> = VK_NULL_HANDLE
        let memoryResult = CVulkanImportHardwareBufferMemory(
            functions.vkAllocateMemory,
            device,
            allocateInfo,
            importInfo,
            dedicated,
            &memory
        )

        guard memoryResult == VK_SUCCESS, let memory = nonNull(memory) else {
            functions.vkDestroyImage(device, image, nil)
            return nil
        }

        guard functions.vkBindImageMemory(device, image, memory, 0) == VK_SUCCESS else {
            functions.vkDestroyImage(device, image, nil)
            functions.vkFreeMemory(device, memory, nil)
            return nil
        }

        var conversionUse = VkSamplerYcbcrConversionInfo()
        conversionUse.sType = VK_STRUCTURE_TYPE_SAMPLER_YCBCR_CONVERSION_INFO
        conversionUse.conversion = sampler.conversion
        var viewInfo = VkImageViewCreateInfo()
        viewInfo.sType = VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO
        viewInfo.image = image
        viewInfo.viewType = VK_IMAGE_VIEW_TYPE_2D
        viewInfo.format = properties.format.format
        viewInfo.components = VkComponentMapping(
            r: VK_COMPONENT_SWIZZLE_IDENTITY,
            g: VK_COMPONENT_SWIZZLE_IDENTITY,
            b: VK_COMPONENT_SWIZZLE_IDENTITY,
            a: VK_COMPONENT_SWIZZLE_IDENTITY
        )

        viewInfo.subresourceRange = VkImageSubresourceRange(
            aspectMask: VkImageAspectFlags(VK_IMAGE_ASPECT_COLOR_BIT.rawValue),
            baseMipLevel: 0,
            levelCount: 1,
            baseArrayLayer: 0,
            layerCount: 1
        )

        var view: VulkanNullable<VkImageView> = VK_NULL_HANDLE
        let viewResult = CVulkanCreateConvertingImageView(
            functions.vkCreateImageView,
            device,
            viewInfo,
            conversionUse,
            &view
        )

        guard viewResult == VK_SUCCESS, let view = nonNull(view) else {
            functions.vkDestroyImage(device, image, nil)
            functions.vkFreeMemory(device, memory, nil)
            return nil
        }

        self.image = image
        self.view = view
        self.memory = memory
        self.width = width
        self.height = height
        self.context = context
    }

    /// Takes the image from the producer into `SHADER_READ_ONLY_OPTIMAL` on the context's queue, for fragment shaders
    /// after it.
    ///
    /// The producer is the decoder, on the foreign queue family.
    public func acquireBarrier(in commandBuffer: VkCommandBuffer) {
        var barrier = VkImageMemoryBarrier()
        barrier.sType = VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER
        barrier.srcAccessMask = 0
        barrier.dstAccessMask = VkAccessFlags(VK_ACCESS_SHADER_READ_BIT.rawValue)
        barrier.oldLayout = VK_IMAGE_LAYOUT_UNDEFINED
        barrier.newLayout = VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL
        barrier.srcQueueFamilyIndex = VK_QUEUE_FAMILY_FOREIGN_EXT
        barrier.dstQueueFamilyIndex = context.queueFamily
        barrier.image = image
        barrier.subresourceRange = VkImageSubresourceRange(
            aspectMask: VkImageAspectFlags(VK_IMAGE_ASPECT_COLOR_BIT.rawValue),
            baseMipLevel: 0,
            levelCount: 1,
            baseArrayLayer: 0,
            layerCount: 1
        )

        context.functions.vkCmdPipelineBarrier(
            commandBuffer,
            VkPipelineStageFlags(VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT.rawValue),
            VkPipelineStageFlags(VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT.rawValue),
            0,
            0,
            nil,
            0,
            nil,
            1,
            &barrier
        )
    }

    public func destroy() {
        context.functions.vkDestroyImageView(context.device, view, nil)
        context.functions.vkDestroyImage(context.device, image, nil)
        context.functions.vkFreeMemory(context.device, memory, nil)
    }
}
#endif
#endif
