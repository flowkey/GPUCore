#if os(Android) || os(Linux)
import CVulkan
import GPUCore

extension VulkanDevice {
    /// Submits the frame, or only signals its fence when its commands failed, and moves to the next slot.
    ///
    /// The submission waits for the drawable's acquire, and signals its `renderFinished` when it `presents`. The fence
    /// is reset right before and always signaled, by the frame or by an empty submission, so the slot never waits
    /// forever.
    func submit(_ inProgress: VulkanFrame, hasCommands: Bool, presents: Bool) -> VkResult {
        let slot = inProgress.slot
        let drawable = inProgress.drawable
        let waitSemaphores: [VulkanNullable<VkSemaphore>] = drawable == nil ? [] : [slot.acquired]
        let waitStages = waitSemaphores.map { _ in
            VkPipelineStageFlags(VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT.rawValue)
        }

        let signalSemaphores: [VulkanNullable<VkSemaphore>] = drawable.map { [$0.renderFinished] } ?? []
        let commandBuffers: [VkCommandBuffer?] = hasCommands ? [slot.uploadCommandBuffer, slot.commandBuffer] : []

        var fences: VulkanNullable<VkFence> = slot.fence
        _ = context.functions.vkResetFences(context.device, 1, &fences)

        let result = context.withQueue { queue in
            CVulkanQueueSubmit(
                context.functions.vkQueueSubmit,
                queue,
                UInt32(clamping: waitSemaphores.count),
                waitSemaphores,
                waitStages,
                UInt32(clamping: commandBuffers.count),
                commandBuffers,
                UInt32(clamping: presents ? signalSemaphores.count : 0),
                signalSemaphores,
                slot.fence
            )
        }

        if result != VK_SUCCESS || !presents {
            // A drawable acquired but never presented leaves its swapchain unusable until it is made again.
            drawable?.swapchain.isOutOfDate = true
        }

        // The fallback still waits for the acquire, so its semaphore is unsignaled before the next acquire signals it.
        if result != VK_SUCCESS {
            let noSemaphores: [VulkanNullable<VkSemaphore>] = []
            let waitSemaphoreCount = UInt32(clamping: waitSemaphores.count)
            _ = context.withQueue { queue in
                CVulkanQueueSubmit(
                    context.functions.vkQueueSubmit,
                    queue,
                    waitSemaphoreCount,
                    waitSemaphores,
                    waitStages,
                    0,
                    [],
                    0,
                    noSemaphores,
                    slot.fence
                )
            }
        }

        submittedSerial &+= 1
        slot.serial = submittedSerial
        slot.timestampsPending = result == VK_SUCCESS && hasCommands && timer != nil

        slotIndex = (slotIndex + 1) % slots.count
        frame = nil
        return result
    }
}
#endif
