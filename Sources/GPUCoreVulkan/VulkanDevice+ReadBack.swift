#if os(Android) || os(Linux)
import CVulkan
import GPUCore

extension VulkanDevice {
    public func readPixels(of texture: VulkanTexture) -> [UInt8]? {
        if !texture.usage.contains(.sampled) {
            return nil
        }

        let (pixelCount, pixelsOverflowed) = texture.width.multipliedReportingOverflow(by: texture.height)
        let (byteCount, overflowed) = pixelCount.multipliedReportingOverflow(by: texture.format.bytesPerPixel)
        if pixelsOverflowed || overflowed {
            return nil
        }

        let usage = VkBufferUsageFlags(VK_BUFFER_USAGE_TRANSFER_DST_BIT.rawValue)
        let readBackBuffer = VulkanBuffer(context: context, byteCount: byteCount, usage: usage, memoryUse: .readBack)
        guard let readBackBuffer, let readBackBytes = readBackBuffer.hostAddress else {
            return nil
        }

        let finished = submitAndWait { commandBuffer in
            transition(texture, to: VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, in: commandBuffer)

            var region = VkBufferImageCopy()
            region.imageSubresource = Self.colorLayers(mipLevel: 0)
            region.imageExtent = texture.extent
            context.functions.vkCmdCopyImageToBuffer(
                commandBuffer,
                texture.image,
                VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
                readBackBuffer.buffer,
                1,
                &region
            )

            transition(texture, to: VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL, in: commandBuffer)

            // Waiting for the queue makes the copy visible to the device only, so the host's read needs a barrier.
            let transfer = VK_PIPELINE_STAGE_TRANSFER_BIT.rawValue
            let host = VK_PIPELINE_STAGE_HOST_BIT.rawValue
            let transferWrite = VK_ACCESS_TRANSFER_WRITE_BIT.rawValue
            let hostRead = VK_ACCESS_HOST_READ_BIT.rawValue
            memoryBarrier(commandBuffer, from: (transfer, transferWrite), to: (host, hostRead))
        }

        guard finished else {
            return nil
        }

        readBackBuffer.invalidateMappedBytes()
        return texture.format.rgbaPixels(UnsafeRawBufferPointer(start: readBackBytes, count: byteCount))
    }

    /// Runs the pending uploads and then `record` in a command buffer of their own, and waits for the queue.
    func submitAndWait(_ record: (VkCommandBuffer) -> Void) -> Bool {
        let functions = context.functions
        let device = context.device

        var poolDescription = VkCommandPoolCreateInfo()
        poolDescription.sType = VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO
        poolDescription.flags = VkCommandPoolCreateFlags(VK_COMMAND_POOL_CREATE_TRANSIENT_BIT.rawValue)
        poolDescription.queueFamilyIndex = context.queueFamily

        var pool: VulkanNullable<VkCommandPool> = VK_NULL_HANDLE
        let poolResult = functions.vkCreateCommandPool(device, &poolDescription, nil, &pool)
        guard poolResult == VK_SUCCESS, let pool = nonNull(pool) else {
            return false
        }

        defer { functions.vkDestroyCommandPool(device, pool, nil) }

        var allocation = VkCommandBufferAllocateInfo()
        allocation.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO
        allocation.commandPool = pool
        allocation.level = VK_COMMAND_BUFFER_LEVEL_PRIMARY
        allocation.commandBufferCount = 1

        var beginning = VkCommandBufferBeginInfo()
        beginning.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO
        beginning.flags = VkCommandBufferUsageFlags(VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT.rawValue)

        var commandBuffer: VkCommandBuffer?
        guard
            functions.vkAllocateCommandBuffers(device, &allocation, &commandBuffer) == VK_SUCCESS,
            let commandBuffer,
            functions.vkBeginCommandBuffer(commandBuffer, &beginning) == VK_SUCCESS
        else {
            return false
        }

        let usedObjects = recordUploads(into: commandBuffer)
        record(commandBuffer)
        guard functions.vkEndCommandBuffer(commandBuffer) == VK_SUCCESS else {
            return false
        }

        let commandBuffers: [VkCommandBuffer?] = [commandBuffer]
        let noSemaphores: [VulkanNullable<VkSemaphore>] = []
        let result = context.withQueue { queue in
            let submitResult = CVulkanQueueSubmit(
                functions.vkQueueSubmit,
                queue,
                0,
                noSemaphores,
                [],
                1,
                commandBuffers,
                0,
                noSemaphores,
                VK_NULL_HANDLE
            )

            return submitResult == VK_SUCCESS ? functions.vkQueueWaitIdle(queue) : submitResult
        }

        withExtendedLifetime(usedObjects) {}
        if result != VK_SUCCESS {
            return false
        }

        // The uploads were flushed for the next frame's serial, and the queue has now run them.
        uploads.reclaim(finishedSerial: submittedSerial &+ 1, release: { _ in })
        return true
    }
}
#endif
