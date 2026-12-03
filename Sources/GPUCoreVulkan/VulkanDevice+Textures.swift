#if os(Android) || os(Linux)
import CVulkan
import GPUCore

extension VulkanDevice {
    /// A texture whose sampled layout is readied before the next frame's passes.
    ///
    /// Layouts are tracked in recording order, but uploads run before passes recorded earlier in the frame. So a
    /// sampled texture is in `SHADER_READ_ONLY_OPTIMAL` from the start, and every upload, copy and pass leaves it
    /// there.
    public func makeTexture(_ descriptor: GPUTextureDescriptor) -> VulkanTexture? {
        guard let texture = context.makeTexture(descriptor, maximumSize: maximumTextureSize) else {
            return nil
        }

        if texture.usage.contains(.sampled) {
            let shaderRead = VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL
            let allLevels = 0 ..< texture.mipLevelCount
            pendingCommands.append(VulkanPendingCommand(record: { [unowned self] commandBuffer in
                barrier(texture, levels: allLevels, from: VK_IMAGE_LAYOUT_UNDEFINED, to: shaderRead, in: commandBuffer)
            }))

            texture.layout = shaderRead
        }

        return texture
    }

    public func replacePixels(of texture: VulkanTexture, with pixels: UnsafeRawBufferPointer, bytesPerRow: Int) {
        let rowCount = texture.height
        let bytesPerPixel = texture.format.bytesPerPixel
        let (packedBytesPerRow, rowOverflowed) = texture.width.multipliedReportingOverflow(by: bytesPerPixel)
        let (byteCount, overflowed) = packedBytesPerRow.multipliedReportingOverflow(by: rowCount)
        if rowOverflowed || overflowed {
            return
        }

        guard
            texture.usage.contains(.sampled),
            pixels.holdsRows(rowCount, bytesPerRow: bytesPerRow, packedBytesPerRow: packedBytesPerRow),
            let source = pixels.baseAddress
        else {
            return
        }

        let usage = VkBufferUsageFlags(VK_BUFFER_USAGE_TRANSFER_SRC_BIT.rawValue)
        let uploadBuffer = VulkanBuffer(context: context, byteCount: byteCount, usage: usage, memoryUse: .staging)
        guard let uploadBuffer, let destination = uploadBuffer.hostAddress else {
            return
        }

        for row in 0 ..< rowCount {
            let rowDestination = destination + row * packedBytesPerRow
            rowDestination.copyMemory(from: source + row * bytesPerRow, byteCount: packedBytesPerRow)
        }

        pendingCommands.append(VulkanPendingCommand(record: { [unowned self] commandBuffer in
            transition(texture, to: VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, in: commandBuffer)

            var region = VkBufferImageCopy()
            region.imageSubresource = Self.colorLayers(mipLevel: 0)
            region.imageExtent = texture.extent
            context.functions.vkCmdCopyBufferToImage(
                commandBuffer,
                uploadBuffer.buffer,
                texture.image,
                VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
                1,
                &region
            )

            finishLevels(of: texture, in: commandBuffer)
        }))
    }

    public func copy(_ source: VulkanTexture, to destination: VulkanTexture) {
        let sameSize = source.width == destination.width && source.height == destination.height
        let bothSampled = source.usage.contains(.sampled) && destination.usage.contains(.sampled)
        guard sameSize, bothSampled, source.format == destination.format, source !== destination else {
            return
        }

        pendingCommands.append(VulkanPendingCommand(record: { [unowned self] commandBuffer in
            transition(source, to: VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, in: commandBuffer)
            transition(destination, to: VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, in: commandBuffer)

            var region = VkImageCopy()
            region.srcSubresource = Self.colorLayers(mipLevel: 0)
            region.dstSubresource = Self.colorLayers(mipLevel: 0)
            region.extent = source.extent
            context.functions.vkCmdCopyImage(
                commandBuffer,
                source.image,
                VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
                destination.image,
                VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
                1,
                &region
            )

            transition(source, to: VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL, in: commandBuffer)
            finishLevels(of: destination, in: commandBuffer)
        }))
    }

    public func generateMipmaps(of texture: VulkanTexture) {
        if !texture.usage.contains(.sampled) {
            return
        }

        pendingCommands.append(VulkanPendingCommand(record: { [unowned self] commandBuffer in
            transition(texture, to: VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, in: commandBuffer)
            finishLevels(of: texture, in: commandBuffer)
        }))
    }

    /// The color aspect of one mip level of a single-layer image.
    static func colorLayers(mipLevel: UInt32) -> VkImageSubresourceLayers {
        VkImageSubresourceLayers(
            aspectMask: VkImageAspectFlags(VK_IMAGE_ASPECT_COLOR_BIT.rawValue),
            mipLevel: mipLevel,
            baseArrayLayer: 0,
            layerCount: 1
        )
    }

    /// Moves every level of `texture` to `layout`, after everything recorded before on the queue.
    func transition(_ texture: VulkanTexture, to layout: VkImageLayout, in commandBuffer: VkCommandBuffer) {
        if texture.layout == layout {
            return
        }

        let levels = 0 ..< texture.mipLevelCount
        barrier(texture, levels: levels, from: texture.layout, to: layout, in: commandBuffer)
        texture.layout = layout
    }

    /// A barrier between all commands before and after it.
    ///
    /// These run a few times a frame at most, outside passes, so a narrower barrier buys nothing.
    func barrier(
        _ texture: VulkanTexture,
        levels: Range<Int>,
        from oldLayout: VkImageLayout,
        to newLayout: VkImageLayout,
        in commandBuffer: VkCommandBuffer
    ) {
        var barrier = VkImageMemoryBarrier()
        barrier.sType = VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER
        barrier.srcAccessMask = VkAccessFlags(VK_ACCESS_MEMORY_WRITE_BIT.rawValue)
        barrier.dstAccessMask = VkAccessFlags(VK_ACCESS_MEMORY_READ_BIT.rawValue | VK_ACCESS_MEMORY_WRITE_BIT.rawValue)
        barrier.oldLayout = oldLayout
        barrier.newLayout = newLayout
        barrier.srcQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED
        barrier.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED
        barrier.image = texture.image
        barrier.subresourceRange = VkImageSubresourceRange(
            aspectMask: texture.aspect,
            baseMipLevel: UInt32(clamping: levels.lowerBound),
            levelCount: UInt32(clamping: levels.count),
            baseArrayLayer: 0,
            layerCount: 1
        )

        let allCommands = VkPipelineStageFlags(VK_PIPELINE_STAGE_ALL_COMMANDS_BIT.rawValue)
        context.functions.vkCmdPipelineBarrier(commandBuffer, allCommands, allCommands, 0, 0, nil, 0, nil, 1, &barrier)
    }
}
#endif
