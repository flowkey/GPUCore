#if os(Android) || os(Linux)
import CVulkan

/// Image creation shared by the attachments and the offscreen targets.
public enum VulkanImages {
    /// A 2D optimal-tiling image with one view, bound to its own memory of `memoryUse`.
    public static func make(
        context: VulkanContext,
        width: UInt32,
        height: UInt32,
        format: VkFormat,
        samples: VkSampleCountFlagBits,
        usage: VkImageUsageFlags,
        aspect: VkImageAspectFlags,
        memoryUse: VulkanMemory.Use
    ) -> (image: VkImage, view: VkImageView, memory: VkDeviceMemory)? {
        let functions = context.functions
        let device = context.device

        var imageDescription = VkImageCreateInfo()
        imageDescription.sType = VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO
        imageDescription.imageType = VK_IMAGE_TYPE_2D
        imageDescription.format = format
        imageDescription.extent = VkExtent3D(width: width, height: height, depth: 1)
        imageDescription.mipLevels = 1
        imageDescription.arrayLayers = 1
        imageDescription.samples = samples
        imageDescription.tiling = VK_IMAGE_TILING_OPTIMAL
        imageDescription.usage = usage
        imageDescription.sharingMode = VK_SHARING_MODE_EXCLUSIVE
        imageDescription.initialLayout = VK_IMAGE_LAYOUT_UNDEFINED

        var image: VulkanNullable<VkImage> = VK_NULL_HANDLE
        let imageResult = functions.vkCreateImage(device, &imageDescription, nil, &image)
        guard imageResult == VK_SUCCESS, let image = nonNull(image) else {
            return nil
        }

        var requirements = VkMemoryRequirements()
        functions.vkGetImageMemoryRequirements(device, image, &requirements)
        let allocation = context.memory.allocate(requirements, for: memoryUse, device: device, functions: functions)
        guard let allocation else {
            functions.vkDestroyImage(device, image, nil)
            return nil
        }

        guard
            functions.vkBindImageMemory(device, image, allocation.memory, 0) == VK_SUCCESS,
            let view = makeView(context: context, image: image, format: format, aspect: aspect)
        else {
            functions.vkDestroyImage(device, image, nil)
            VulkanMemory.free(allocation, device: device, functions: functions)
            return nil
        }

        return (image, view, allocation.memory)
    }

    public static func makeView(
        context: VulkanContext,
        image: VkImage,
        format: VkFormat,
        aspect: VkImageAspectFlags
    ) -> VkImageView? {
        var viewDescription = VkImageViewCreateInfo()
        viewDescription.sType = VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO
        viewDescription.image = image
        viewDescription.viewType = VK_IMAGE_VIEW_TYPE_2D
        viewDescription.format = format
        viewDescription.subresourceRange = VkImageSubresourceRange(
            aspectMask: aspect,
            baseMipLevel: 0,
            levelCount: 1,
            baseArrayLayer: 0,
            layerCount: 1
        )

        var view: VulkanNullable<VkImageView> = VK_NULL_HANDLE
        let result = context.functions.vkCreateImageView(context.device, &viewDescription, nil, &view)
        guard result == VK_SUCCESS else {
            return nil
        }

        return nonNull(view)
    }
}
#endif
