#if os(Android) || os(Linux)
import CVulkan

/// The views of swapchain images.
public enum VulkanImages {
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
