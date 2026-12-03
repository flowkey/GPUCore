#if os(Android) || os(Linux)
import CVulkan

/// The Vulkan objects of a swapchain.
///
/// They are the swapchain, its images' views, and one `renderFinished` semaphore per image. A present waits on its
/// image's semaphore, and a semaphore is signaled again only after its image is acquired again.
public struct VulkanSwapchainResources {
    /// Kept alive until the swapchain is destroyed.
    public var surface: VulkanSurface
    public var swapchain: VkSwapchainKHR

    public var images: [VkImage]
    public var views: [VkImageView]
    /// Unique on the context, one per view, for the framebuffer cache.
    public var identities: [UInt64]
    public var renderFinished: [VkSemaphore]

    public func destroy(context: VulkanContext) {
        for semaphore in renderFinished { context.functions.vkDestroySemaphore(context.device, semaphore, nil) }
        for view in views { context.functions.vkDestroyImageView(context.device, view, nil) }
        context.functions.vkDestroySwapchainKHR?(context.device, swapchain, nil)
    }
}
#endif
