#if os(Android) || os(Linux)
import CVulkan

/// The device-level entry points.
///
/// They are looked up through `vkGetDeviceProcAddr`, so calls skip the loader's dispatch. The swapchain entry points
/// are nil when the context was made without surfaces.
public struct VulkanFunctions {
    public let vkDestroyDevice: PFN_vkDestroyDevice
    public let vkGetDeviceQueue: PFN_vkGetDeviceQueue
    public let vkDeviceWaitIdle: PFN_vkDeviceWaitIdle
    public let vkQueueSubmit: PFN_vkQueueSubmit
    public let vkQueueWaitIdle: PFN_vkQueueWaitIdle

    public let vkAllocateMemory: PFN_vkAllocateMemory
    public let vkFreeMemory: PFN_vkFreeMemory

    public let vkMapMemory: PFN_vkMapMemory
    public let vkUnmapMemory: PFN_vkUnmapMemory
    public let vkFlushMappedMemoryRanges: PFN_vkFlushMappedMemoryRanges
    public let vkInvalidateMappedMemoryRanges: PFN_vkInvalidateMappedMemoryRanges

    public let vkCreateBuffer: PFN_vkCreateBuffer
    public let vkDestroyBuffer: PFN_vkDestroyBuffer
    public let vkGetBufferMemoryRequirements: PFN_vkGetBufferMemoryRequirements
    public let vkBindBufferMemory: PFN_vkBindBufferMemory

    public let vkCreateImage: PFN_vkCreateImage
    public let vkDestroyImage: PFN_vkDestroyImage
    public let vkGetImageMemoryRequirements: PFN_vkGetImageMemoryRequirements
    public let vkBindImageMemory: PFN_vkBindImageMemory

    public let vkCreateImageView: PFN_vkCreateImageView
    public let vkDestroyImageView: PFN_vkDestroyImageView
    public let vkCreateSampler: PFN_vkCreateSampler
    public let vkDestroySampler: PFN_vkDestroySampler

    public let vkCreateShaderModule: PFN_vkCreateShaderModule
    public let vkDestroyShaderModule: PFN_vkDestroyShaderModule
    public let vkCreatePipelineCache: PFN_vkCreatePipelineCache
    public let vkDestroyPipelineCache: PFN_vkDestroyPipelineCache

    public let vkCreatePipelineLayout: PFN_vkCreatePipelineLayout
    public let vkDestroyPipelineLayout: PFN_vkDestroyPipelineLayout
    public let vkCreateGraphicsPipelines: PFN_vkCreateGraphicsPipelines
    public let vkDestroyPipeline: PFN_vkDestroyPipeline

    public let vkCreateDescriptorSetLayout: PFN_vkCreateDescriptorSetLayout
    public let vkDestroyDescriptorSetLayout: PFN_vkDestroyDescriptorSetLayout

    public let vkCreateDescriptorPool: PFN_vkCreateDescriptorPool
    public let vkDestroyDescriptorPool: PFN_vkDestroyDescriptorPool
    public let vkResetDescriptorPool: PFN_vkResetDescriptorPool
    public let vkAllocateDescriptorSets: PFN_vkAllocateDescriptorSets
    public let vkUpdateDescriptorSets: PFN_vkUpdateDescriptorSets

    public let vkCreateRenderPass: PFN_vkCreateRenderPass
    public let vkDestroyRenderPass: PFN_vkDestroyRenderPass
    public let vkCreateFramebuffer: PFN_vkCreateFramebuffer
    public let vkDestroyFramebuffer: PFN_vkDestroyFramebuffer

    public let vkCreateCommandPool: PFN_vkCreateCommandPool
    public let vkDestroyCommandPool: PFN_vkDestroyCommandPool
    public let vkResetCommandPool: PFN_vkResetCommandPool

    public let vkAllocateCommandBuffers: PFN_vkAllocateCommandBuffers
    public let vkFreeCommandBuffers: PFN_vkFreeCommandBuffers
    public let vkBeginCommandBuffer: PFN_vkBeginCommandBuffer
    public let vkEndCommandBuffer: PFN_vkEndCommandBuffer
    public let vkResetCommandBuffer: PFN_vkResetCommandBuffer

    public let vkCreateFence: PFN_vkCreateFence
    public let vkDestroyFence: PFN_vkDestroyFence
    public let vkWaitForFences: PFN_vkWaitForFences
    public let vkResetFences: PFN_vkResetFences
    public let vkGetFenceStatus: PFN_vkGetFenceStatus

    public let vkCreateSemaphore: PFN_vkCreateSemaphore
    public let vkDestroySemaphore: PFN_vkDestroySemaphore

    public let vkCmdBeginRenderPass: PFN_vkCmdBeginRenderPass
    public let vkCmdEndRenderPass: PFN_vkCmdEndRenderPass
    public let vkCmdPipelineBarrier: PFN_vkCmdPipelineBarrier

    public let vkCmdBindPipeline: PFN_vkCmdBindPipeline
    public let vkCmdBindDescriptorSets: PFN_vkCmdBindDescriptorSets
    public let vkCmdBindVertexBuffers: PFN_vkCmdBindVertexBuffers
    public let vkCmdPushConstants: PFN_vkCmdPushConstants

    public let vkCmdSetViewport: PFN_vkCmdSetViewport
    public let vkCmdSetScissor: PFN_vkCmdSetScissor
    public let vkCmdDraw: PFN_vkCmdDraw

    public let vkCmdCopyBuffer: PFN_vkCmdCopyBuffer
    public let vkCmdCopyBufferToImage: PFN_vkCmdCopyBufferToImage
    public let vkCmdCopyImageToBuffer: PFN_vkCmdCopyImageToBuffer
    public let vkCmdCopyImage: PFN_vkCmdCopyImage
    public let vkCmdBlitImage: PFN_vkCmdBlitImage

    public let vkCreateQueryPool: PFN_vkCreateQueryPool
    public let vkDestroyQueryPool: PFN_vkDestroyQueryPool
    public let vkGetQueryPoolResults: PFN_vkGetQueryPoolResults
    public let vkCmdResetQueryPool: PFN_vkCmdResetQueryPool
    public let vkCmdWriteTimestamp: PFN_vkCmdWriteTimestamp

    // VK_KHR_swapchain
    public let vkCreateSwapchainKHR: PFN_vkCreateSwapchainKHR?
    public let vkDestroySwapchainKHR: PFN_vkDestroySwapchainKHR?
    public let vkGetSwapchainImagesKHR: PFN_vkGetSwapchainImagesKHR?
    public let vkAcquireNextImageKHR: PFN_vkAcquireNextImageKHR?
    public let vkQueuePresentKHR: PFN_vkQueuePresentKHR?
}
#endif
