#if os(Android) || os(Linux)
import CVulkan
import GPUCore

extension VulkanDevice {
    /// Takes a texture a producer outside Vulkan wrote, such as a video decoder, for the next frame that ends.
    ///
    /// The frame's passes may sample it, and the frame hands it back to the producer after them. Call it before every
    /// frame that samples the texture, once the producer has written it. The producer may write it again after
    /// `afterSubmittedFrames` runs. Only hardware-buffer textures have a producer, and each is acquired once a frame.
    public func acquireFromProducer(_ texture: VulkanTexture) {
        guard texture.hardwareBufferSampler != nil, pendingForeignReleases.allSatisfy({ $0 !== texture }) else {
            return
        }

        pendingCommands.append(VulkanPendingCommand(record: { [unowned self] commandBuffer in
            transferOwnership(of: texture, toProducer: false, in: commandBuffer)
        }))

        pendingForeignReleases.append(texture)
    }

    /// Hands every texture acquired for the frame back to its producer, after the frame's passes.
    func recordForeignReleases(into slot: VulkanFrameSlot) {
        for texture in pendingForeignReleases {
            transferOwnership(of: texture, toProducer: true, in: slot.commandBuffer)
        }

        slot.retained.append(contentsOf: pendingForeignReleases)
        pendingForeignReleases.removeAll()
    }

    /// A queue family ownership transfer between the producer and this context's queue.
    ///
    /// Acquiring discards nothing the producer wrote, even though the layout starts undefined, because the image's
    /// memory belongs to the external buffer. Releasing keeps the image ready for sampling.
    private func transferOwnership(of texture: VulkanTexture, toProducer: Bool, in commandBuffer: VkCommandBuffer) {
        let shaderRead = VkAccessFlags(VK_ACCESS_SHADER_READ_BIT.rawValue)
        let producer = VK_QUEUE_FAMILY_FOREIGN_EXT

        var barrier = VkImageMemoryBarrier()
        barrier.sType = VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER
        barrier.srcAccessMask = toProducer ? shaderRead : 0
        barrier.dstAccessMask = toProducer ? 0 : shaderRead
        barrier.oldLayout = toProducer ? VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL : VK_IMAGE_LAYOUT_UNDEFINED
        barrier.newLayout = VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL
        barrier.srcQueueFamilyIndex = toProducer ? context.queueFamily : producer
        barrier.dstQueueFamilyIndex = toProducer ? producer : context.queueFamily
        barrier.image = texture.image
        barrier.subresourceRange = VkImageSubresourceRange(
            aspectMask: texture.aspect,
            baseMipLevel: 0,
            levelCount: 1,
            baseArrayLayer: 0,
            layerCount: 1
        )

        let fragmentShader = VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT.rawValue
        let outsideStage = toProducer ? VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT : VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT
        let sourceStage = VkPipelineStageFlags(toProducer ? fragmentShader : outsideStage.rawValue)
        let destinationStage = VkPipelineStageFlags(toProducer ? outsideStage.rawValue : fragmentShader)
        context.functions.vkCmdPipelineBarrier(
            commandBuffer,
            sourceStage,
            destinationStage,
            0,
            0,
            nil,
            0,
            nil,
            1,
            &barrier
        )

        texture.layout = VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL
    }
}
#endif
