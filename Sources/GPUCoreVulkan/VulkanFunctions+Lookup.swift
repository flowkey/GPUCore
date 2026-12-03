#if os(Android) || os(Linux)
import CVulkan

extension VulkanFunctions {
    init(getDeviceProcAddr: PFN_vkGetDeviceProcAddr, device: VkDevice) throws(VulkanMissingFunction) {
        func optional<Function>(_ name: StaticString) -> Function? {
            VulkanLoader.deviceFunction(getDeviceProcAddr, device, name, as: Function.self)
        }

        func required<Function>(_ name: StaticString) throws(VulkanMissingFunction) -> Function {
            guard let function: Function = optional(name) else {
                throw VulkanMissingFunction(name: name)
            }

            return function
        }

        vkDestroyDevice = try required("vkDestroyDevice")
        vkGetDeviceQueue = try required("vkGetDeviceQueue")
        vkDeviceWaitIdle = try required("vkDeviceWaitIdle")
        vkQueueSubmit = try required("vkQueueSubmit")
        vkQueueWaitIdle = try required("vkQueueWaitIdle")

        vkAllocateMemory = try required("vkAllocateMemory")
        vkFreeMemory = try required("vkFreeMemory")

        vkMapMemory = try required("vkMapMemory")
        vkUnmapMemory = try required("vkUnmapMemory")
        vkFlushMappedMemoryRanges = try required("vkFlushMappedMemoryRanges")
        vkInvalidateMappedMemoryRanges = try required("vkInvalidateMappedMemoryRanges")

        vkCreateBuffer = try required("vkCreateBuffer")
        vkDestroyBuffer = try required("vkDestroyBuffer")
        vkGetBufferMemoryRequirements = try required("vkGetBufferMemoryRequirements")
        vkBindBufferMemory = try required("vkBindBufferMemory")

        vkCreateImage = try required("vkCreateImage")
        vkDestroyImage = try required("vkDestroyImage")
        vkGetImageMemoryRequirements = try required("vkGetImageMemoryRequirements")
        vkBindImageMemory = try required("vkBindImageMemory")

        vkCreateImageView = try required("vkCreateImageView")
        vkDestroyImageView = try required("vkDestroyImageView")
        vkCreateSampler = try required("vkCreateSampler")
        vkDestroySampler = try required("vkDestroySampler")

        vkCreateShaderModule = try required("vkCreateShaderModule")
        vkDestroyShaderModule = try required("vkDestroyShaderModule")
        vkCreatePipelineCache = try required("vkCreatePipelineCache")
        vkDestroyPipelineCache = try required("vkDestroyPipelineCache")

        vkCreatePipelineLayout = try required("vkCreatePipelineLayout")
        vkDestroyPipelineLayout = try required("vkDestroyPipelineLayout")
        vkCreateGraphicsPipelines = try required("vkCreateGraphicsPipelines")
        vkDestroyPipeline = try required("vkDestroyPipeline")

        vkCreateDescriptorSetLayout = try required("vkCreateDescriptorSetLayout")
        vkDestroyDescriptorSetLayout = try required("vkDestroyDescriptorSetLayout")

        vkCreateDescriptorPool = try required("vkCreateDescriptorPool")
        vkDestroyDescriptorPool = try required("vkDestroyDescriptorPool")
        vkResetDescriptorPool = try required("vkResetDescriptorPool")
        vkAllocateDescriptorSets = try required("vkAllocateDescriptorSets")
        vkUpdateDescriptorSets = try required("vkUpdateDescriptorSets")

        vkCreateRenderPass = try required("vkCreateRenderPass")
        vkDestroyRenderPass = try required("vkDestroyRenderPass")
        vkCreateFramebuffer = try required("vkCreateFramebuffer")
        vkDestroyFramebuffer = try required("vkDestroyFramebuffer")

        vkCreateCommandPool = try required("vkCreateCommandPool")
        vkDestroyCommandPool = try required("vkDestroyCommandPool")
        vkResetCommandPool = try required("vkResetCommandPool")

        vkAllocateCommandBuffers = try required("vkAllocateCommandBuffers")
        vkFreeCommandBuffers = try required("vkFreeCommandBuffers")
        vkBeginCommandBuffer = try required("vkBeginCommandBuffer")
        vkEndCommandBuffer = try required("vkEndCommandBuffer")
        vkResetCommandBuffer = try required("vkResetCommandBuffer")

        vkCreateFence = try required("vkCreateFence")
        vkDestroyFence = try required("vkDestroyFence")
        vkWaitForFences = try required("vkWaitForFences")
        vkResetFences = try required("vkResetFences")
        vkGetFenceStatus = try required("vkGetFenceStatus")

        vkCreateSemaphore = try required("vkCreateSemaphore")
        vkDestroySemaphore = try required("vkDestroySemaphore")

        vkCmdBeginRenderPass = try required("vkCmdBeginRenderPass")
        vkCmdEndRenderPass = try required("vkCmdEndRenderPass")
        vkCmdPipelineBarrier = try required("vkCmdPipelineBarrier")

        vkCmdBindPipeline = try required("vkCmdBindPipeline")
        vkCmdBindDescriptorSets = try required("vkCmdBindDescriptorSets")
        vkCmdBindVertexBuffers = try required("vkCmdBindVertexBuffers")
        vkCmdPushConstants = try required("vkCmdPushConstants")

        vkCmdSetViewport = try required("vkCmdSetViewport")
        vkCmdSetScissor = try required("vkCmdSetScissor")
        vkCmdDraw = try required("vkCmdDraw")

        vkCmdCopyBuffer = try required("vkCmdCopyBuffer")
        vkCmdCopyBufferToImage = try required("vkCmdCopyBufferToImage")
        vkCmdCopyImageToBuffer = try required("vkCmdCopyImageToBuffer")
        vkCmdCopyImage = try required("vkCmdCopyImage")
        vkCmdBlitImage = try required("vkCmdBlitImage")

        vkCreateQueryPool = try required("vkCreateQueryPool")
        vkDestroyQueryPool = try required("vkDestroyQueryPool")
        vkGetQueryPoolResults = try required("vkGetQueryPoolResults")
        vkCmdResetQueryPool = try required("vkCmdResetQueryPool")
        vkCmdWriteTimestamp = try required("vkCmdWriteTimestamp")

        vkCreateSwapchainKHR = optional("vkCreateSwapchainKHR")
        vkDestroySwapchainKHR = optional("vkDestroySwapchainKHR")
        vkGetSwapchainImagesKHR = optional("vkGetSwapchainImagesKHR")
        vkAcquireNextImageKHR = optional("vkAcquireNextImageKHR")
        vkQueuePresentKHR = optional("vkQueuePresentKHR")
    }
}
#endif
