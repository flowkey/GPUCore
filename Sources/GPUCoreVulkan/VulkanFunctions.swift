#if os(Android) || os(Linux)
import CVulkan

/// The device-level entry points.
///
/// They are looked up through `vkGetDeviceProcAddr`, so calls skip the loader's dispatch. The swapchain entry points
/// are nil when the context was made without surfaces.
///
/// Only tests replace an entry point, before the context stores its copy, to inject a driver's failures.
public struct VulkanFunctions {
    public internal(set) var vkDestroyDevice: PFN_vkDestroyDevice
    public internal(set) var vkGetDeviceQueue: PFN_vkGetDeviceQueue
    public internal(set) var vkDeviceWaitIdle: PFN_vkDeviceWaitIdle
    public internal(set) var vkQueueSubmit: PFN_vkQueueSubmit
    public internal(set) var vkQueueWaitIdle: PFN_vkQueueWaitIdle

    public internal(set) var vkAllocateMemory: PFN_vkAllocateMemory
    public internal(set) var vkFreeMemory: PFN_vkFreeMemory

    public internal(set) var vkMapMemory: PFN_vkMapMemory
    public internal(set) var vkUnmapMemory: PFN_vkUnmapMemory
    public internal(set) var vkFlushMappedMemoryRanges: PFN_vkFlushMappedMemoryRanges
    public internal(set) var vkInvalidateMappedMemoryRanges: PFN_vkInvalidateMappedMemoryRanges

    public internal(set) var vkCreateBuffer: PFN_vkCreateBuffer
    public internal(set) var vkDestroyBuffer: PFN_vkDestroyBuffer
    public internal(set) var vkGetBufferMemoryRequirements: PFN_vkGetBufferMemoryRequirements
    public internal(set) var vkBindBufferMemory: PFN_vkBindBufferMemory

    public internal(set) var vkCreateImage: PFN_vkCreateImage
    public internal(set) var vkDestroyImage: PFN_vkDestroyImage
    public internal(set) var vkGetImageMemoryRequirements: PFN_vkGetImageMemoryRequirements
    public internal(set) var vkBindImageMemory: PFN_vkBindImageMemory

    public internal(set) var vkCreateImageView: PFN_vkCreateImageView
    public internal(set) var vkDestroyImageView: PFN_vkDestroyImageView
    public internal(set) var vkCreateSampler: PFN_vkCreateSampler
    public internal(set) var vkDestroySampler: PFN_vkDestroySampler

    public internal(set) var vkCreateShaderModule: PFN_vkCreateShaderModule
    public internal(set) var vkDestroyShaderModule: PFN_vkDestroyShaderModule
    public internal(set) var vkCreatePipelineCache: PFN_vkCreatePipelineCache
    public internal(set) var vkDestroyPipelineCache: PFN_vkDestroyPipelineCache

    public internal(set) var vkCreatePipelineLayout: PFN_vkCreatePipelineLayout
    public internal(set) var vkDestroyPipelineLayout: PFN_vkDestroyPipelineLayout
    public internal(set) var vkCreateGraphicsPipelines: PFN_vkCreateGraphicsPipelines
    public internal(set) var vkDestroyPipeline: PFN_vkDestroyPipeline

    public internal(set) var vkCreateDescriptorSetLayout: PFN_vkCreateDescriptorSetLayout
    public internal(set) var vkDestroyDescriptorSetLayout: PFN_vkDestroyDescriptorSetLayout

    public internal(set) var vkCreateDescriptorPool: PFN_vkCreateDescriptorPool
    public internal(set) var vkDestroyDescriptorPool: PFN_vkDestroyDescriptorPool
    public internal(set) var vkResetDescriptorPool: PFN_vkResetDescriptorPool
    public internal(set) var vkAllocateDescriptorSets: PFN_vkAllocateDescriptorSets
    public internal(set) var vkUpdateDescriptorSets: PFN_vkUpdateDescriptorSets

    public internal(set) var vkCreateRenderPass: PFN_vkCreateRenderPass
    public internal(set) var vkDestroyRenderPass: PFN_vkDestroyRenderPass
    public internal(set) var vkCreateFramebuffer: PFN_vkCreateFramebuffer
    public internal(set) var vkDestroyFramebuffer: PFN_vkDestroyFramebuffer

    public internal(set) var vkCreateCommandPool: PFN_vkCreateCommandPool
    public internal(set) var vkDestroyCommandPool: PFN_vkDestroyCommandPool
    public internal(set) var vkResetCommandPool: PFN_vkResetCommandPool

    public internal(set) var vkAllocateCommandBuffers: PFN_vkAllocateCommandBuffers
    public internal(set) var vkFreeCommandBuffers: PFN_vkFreeCommandBuffers
    public internal(set) var vkBeginCommandBuffer: PFN_vkBeginCommandBuffer
    public internal(set) var vkEndCommandBuffer: PFN_vkEndCommandBuffer
    public internal(set) var vkResetCommandBuffer: PFN_vkResetCommandBuffer

    public internal(set) var vkCreateFence: PFN_vkCreateFence
    public internal(set) var vkDestroyFence: PFN_vkDestroyFence
    public internal(set) var vkWaitForFences: PFN_vkWaitForFences
    public internal(set) var vkResetFences: PFN_vkResetFences
    public internal(set) var vkGetFenceStatus: PFN_vkGetFenceStatus

    public internal(set) var vkCreateSemaphore: PFN_vkCreateSemaphore
    public internal(set) var vkDestroySemaphore: PFN_vkDestroySemaphore

    public internal(set) var vkCmdBeginRenderPass: PFN_vkCmdBeginRenderPass
    public internal(set) var vkCmdEndRenderPass: PFN_vkCmdEndRenderPass
    public internal(set) var vkCmdPipelineBarrier: PFN_vkCmdPipelineBarrier

    public internal(set) var vkCmdBindPipeline: PFN_vkCmdBindPipeline
    public internal(set) var vkCmdBindDescriptorSets: PFN_vkCmdBindDescriptorSets
    public internal(set) var vkCmdBindVertexBuffers: PFN_vkCmdBindVertexBuffers
    public internal(set) var vkCmdPushConstants: PFN_vkCmdPushConstants

    public internal(set) var vkCmdSetViewport: PFN_vkCmdSetViewport
    public internal(set) var vkCmdSetScissor: PFN_vkCmdSetScissor
    public internal(set) var vkCmdDraw: PFN_vkCmdDraw

    public internal(set) var vkCmdCopyBuffer: PFN_vkCmdCopyBuffer
    public internal(set) var vkCmdCopyBufferToImage: PFN_vkCmdCopyBufferToImage
    public internal(set) var vkCmdCopyImageToBuffer: PFN_vkCmdCopyImageToBuffer
    public internal(set) var vkCmdCopyImage: PFN_vkCmdCopyImage
    public internal(set) var vkCmdBlitImage: PFN_vkCmdBlitImage

    public internal(set) var vkCreateQueryPool: PFN_vkCreateQueryPool
    public internal(set) var vkDestroyQueryPool: PFN_vkDestroyQueryPool
    public internal(set) var vkGetQueryPoolResults: PFN_vkGetQueryPoolResults
    public internal(set) var vkCmdResetQueryPool: PFN_vkCmdResetQueryPool
    public internal(set) var vkCmdWriteTimestamp: PFN_vkCmdWriteTimestamp

    // VK_KHR_swapchain
    public internal(set) var vkCreateSwapchainKHR: PFN_vkCreateSwapchainKHR?
    public internal(set) var vkDestroySwapchainKHR: PFN_vkDestroySwapchainKHR?
    public internal(set) var vkGetSwapchainImagesKHR: PFN_vkGetSwapchainImagesKHR?
    public internal(set) var vkAcquireNextImageKHR: PFN_vkAcquireNextImageKHR?
    public internal(set) var vkQueuePresentKHR: PFN_vkQueuePresentKHR?
}
#endif
