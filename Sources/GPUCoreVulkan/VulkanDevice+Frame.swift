#if os(Android) || os(Linux)
import CVulkan
import GPUCore

/// The frame being recorded, between `beginFrame` and `endFrame`.
struct VulkanFrame {
    let slot: VulkanFrameSlot
    /// The drawable the frame presents, once `nextDrawable` acquired it.
    var drawable: VulkanDrawable?
    var pass: VulkanPassState?
}

extension VulkanDevice {
    /// Starts a frame, first submitting a frame that was begun and never ended, without presenting it.
    public func beginFrame() throws(GPUError) {
        submitAbandonedFrame()

        // An action may draw whole frames of its own, so the actions run before this frame takes its slot.
        finishFrames(upTo: newestFinishedSerial)
        runActionsAfterFinishedFrames()

        let slot = slots[slotIndex]
        let waitResult = slot.waitUntilFinished()
        if waitResult == VK_ERROR_DEVICE_LOST {
            throw .deviceLost
        }

        if waitResult != VK_SUCCESS {
            throw .outOfMemory
        }

        finishFrames(upTo: max(slot.serial, newestFinishedSerial))

        var beginning = VkCommandBufferBeginInfo()
        beginning.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO
        beginning.flags = VkCommandBufferUsageFlags(VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT.rawValue)

        guard
            context.functions.vkResetCommandPool(context.device, slot.commandPool, 0) == VK_SUCCESS,
            context.functions.vkBeginCommandBuffer(slot.commandBuffer, &beginning) == VK_SUCCESS
        else {
            throw .outOfMemory
        }

        frame = VulkanFrame(slot: slot, drawable: nil, pass: nil)
    }

    public func endFrame() throws(GPUError) {
        guard let inProgress = frame else {
            throw .invalidUse
        }

        if inProgress.pass != nil {
            endPass()
        }

        recordForeignReleases(into: inProgress.slot)
        if let drawable = inProgress.drawable {
            prepareForPresentation(drawable, in: inProgress.slot.commandBuffer)
        }

        writeFrameEnd(inProgress.slot.commandBuffer, slotIndex: slotIndex)

        let commandsEnded = endCommandBuffers(of: inProgress.slot)
        let result = submit(inProgress, hasCommands: commandsEnded, presents: commandsEnded)
        if result == VK_ERROR_DEVICE_LOST {
            throw .deviceLost
        }

        guard commandsEnded, result == VK_SUCCESS else {
            throw .outOfMemory
        }

        if let drawable = inProgress.drawable {
            try present(drawable)
        }
    }

    /// Submits a frame that was begun and never ended, without presenting it.
    ///
    /// Its uploads run all the same, so nothing written before it is lost.
    func submitAbandonedFrame() {
        guard let abandoned = frame else {
            return
        }

        if abandoned.pass != nil {
            endPass()
        }

        recordForeignReleases(into: abandoned.slot)
        let commandsEnded = endCommandBuffers(of: abandoned.slot)
        _ = submit(abandoned, hasCommands: commandsEnded, presents: false)
    }

    /// The serial of the newest frame whose slot has finished, without waiting.
    private var newestFinishedSerial: UInt64 {
        slots.lazy.filter { $0.hasFinished }.map { $0.serial }.max() ?? 0
    }

    /// Moves a drawable no pass drew into from `UNDEFINED` to `PRESENT_SRC_KHR`, since only that layout presents.
    private func prepareForPresentation(_ drawable: VulkanDrawable, in commandBuffer: VkCommandBuffer) {
        if drawable.layout == VK_IMAGE_LAYOUT_PRESENT_SRC_KHR {
            return
        }

        var barrier = VkImageMemoryBarrier()
        barrier.sType = VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER
        barrier.oldLayout = VK_IMAGE_LAYOUT_UNDEFINED
        barrier.newLayout = VK_IMAGE_LAYOUT_PRESENT_SRC_KHR
        barrier.srcQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED
        barrier.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED
        barrier.image = drawable.image
        barrier.subresourceRange = VkImageSubresourceRange(
            aspectMask: VkImageAspectFlags(VK_IMAGE_ASPECT_COLOR_BIT.rawValue),
            baseMipLevel: 0,
            levelCount: 1,
            baseArrayLayer: 0,
            layerCount: 1
        )

        // The acquire's semaphore is waited for at color output, so the barrier starts there.
        let colorOutput = VkPipelineStageFlags(VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT.rawValue)
        let bottom = VkPipelineStageFlags(VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT.rawValue)
        context.functions.vkCmdPipelineBarrier(commandBuffer, colorOutput, bottom, 0, 0, nil, 0, nil, 1, &barrier)
        drawable.layout = VK_IMAGE_LAYOUT_PRESENT_SRC_KHR
    }

    /// Records the pending buffer writes and texture commands into the slot's upload command buffer, then ends both
    /// command buffers. False when either fails.
    private func endCommandBuffers(of slot: VulkanFrameSlot) -> Bool {
        let functions = context.functions
        var beginning = VkCommandBufferBeginInfo()
        beginning.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO
        beginning.flags = VkCommandBufferUsageFlags(VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT.rawValue)

        if functions.vkBeginCommandBuffer(slot.uploadCommandBuffer, &beginning) != VK_SUCCESS {
            return false
        }

        writeFrameStart(slot.uploadCommandBuffer, slotIndex: slotIndex)
        slot.retained.append(contentsOf: recordUploads(into: slot.uploadCommandBuffer))

        let uploadsEnded = functions.vkEndCommandBuffer(slot.uploadCommandBuffer) == VK_SUCCESS
        return functions.vkEndCommandBuffer(slot.commandBuffer) == VK_SUCCESS && uploadsEnded
    }

    /// Records the pending buffer writes, then the pending texture commands.
    ///
    /// Returns what they use, which must stay alive until the command buffer has finished.
    func recordUploads(into commandBuffer: VkCommandBuffer) -> [AnyObject] {
        let buffers = recordBufferUploads(into: commandBuffer)
        for command in pendingCommands {
            command.record(commandBuffer)
        }

        defer { pendingCommands.removeAll() }
        return buffers + pendingCommands
    }
}
#endif
