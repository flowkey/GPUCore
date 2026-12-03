#if os(Android) || os(Linux)
import CVulkan
import GPUCore

/// Buffers live in device-local memory. Writes go through staging chunks and are copied in before the next frame's
/// passes.
extension VulkanDevice {
    public func makeBuffer(byteCount: Int) -> VulkanBuffer? {
        let transfers = VK_BUFFER_USAGE_TRANSFER_SRC_BIT.rawValue | VK_BUFFER_USAGE_TRANSFER_DST_BIT.rawValue
        let usage = VkBufferUsageFlags(VK_BUFFER_USAGE_VERTEX_BUFFER_BIT.rawValue | transfers)
        return VulkanBuffer(context: context, byteCount: byteCount, usage: usage, memoryUse: .geometry)
    }

    public func write(_ bytes: UnsafeRawBufferPointer, to buffer: VulkanBuffer, at byteOffset: Int) {
        let (endOffset, overflowed) = byteOffset.addingReportingOverflow(bytes.count)
        let isAligned = byteOffset.isMultiple(of: 4) && bytes.count.isMultiple(of: 4)
        if byteOffset < 0 || overflowed || endOffset > buffer.byteCount || !isAligned {
            return
        }

        _ = uploads.write(buffer, byteOffset: byteOffset, bytes: bytes, makeChunk: { makeStagingChunk(byteCount: $0) })
    }

    public func copy(_ source: VulkanBuffer, to destination: VulkanBuffer, byteCount: Int) {
        guard byteCount >= 0, byteCount <= min(source.byteCount, destination.byteCount), source !== destination else {
            return
        }

        uploads.copy(source, to: destination, byteCount: byteCount)
    }

    private func makeStagingChunk(byteCount: Int) -> UploadQueue<VulkanBuffer, VulkanBuffer>.MappedChunk? {
        let usage = VkBufferUsageFlags(VK_BUFFER_USAGE_TRANSFER_SRC_BIT.rawValue)
        let chunk = VulkanBuffer(context: context, byteCount: byteCount, usage: usage, memoryUse: .staging)
        guard let chunk, let bytes = chunk.hostAddress else {
            return nil
        }

        return UploadQueue.MappedChunk(chunk: chunk, bytes: bytes, capacity: byteCount)
    }

    /// Records the pending buffer copies, and returns their buffers, which must stay alive until they have run.
    ///
    /// A barrier first orders them after earlier frames' vertex reads and copies of the same buffers. One at each of
    /// the queue's barriers separates dependent copies, and a last one makes the copies visible to vertex input.
    func recordBufferUploads(into commandBuffer: VkCommandBuffer) -> [VulkanBuffer] {
        if !uploads.hasPendingOperations {
            return []
        }

        let transfer = VK_PIPELINE_STAGE_TRANSFER_BIT.rawValue
        let transferWrite = VK_ACCESS_TRANSFER_WRITE_BIT.rawValue
        let transferAccess = VK_ACCESS_TRANSFER_READ_BIT.rawValue | transferWrite
        let vertexInput = VK_PIPELINE_STAGE_VERTEX_INPUT_BIT.rawValue
        memoryBarrier(commandBuffer, from: (vertexInput | transfer, transferWrite), to: (transfer, transferAccess))

        // The flush hands its operations to a closure, so the buffers they use are gathered as they come.
        var usedBuffers: [VulkanBuffer] = []
        uploads.flush(frameSerial: submittedSerial &+ 1) { operation in
            switch operation {
            case .copyFromStaging(let chunk, let sourceOffset, let destination, let destinationOffset, let byteCount):
                var region = VkBufferCopy(
                    srcOffset: VkDeviceSize(clamping: sourceOffset),
                    dstOffset: VkDeviceSize(clamping: destinationOffset),
                    size: VkDeviceSize(clamping: byteCount)
                )

                context.functions.vkCmdCopyBuffer(commandBuffer, chunk.buffer, destination.buffer, 1, &region)
                usedBuffers.append(destination)

            case .copyBuffer(let source, let destination, let byteCount):
                var region = VkBufferCopy(srcOffset: 0, dstOffset: 0, size: VkDeviceSize(clamping: byteCount))
                context.functions.vkCmdCopyBuffer(commandBuffer, source.buffer, destination.buffer, 1, &region)
                usedBuffers.append(contentsOf: [source, destination])

            case .barrier:
                memoryBarrier(commandBuffer, from: (transfer, transferWrite), to: (transfer, transferAccess))
            }
        }

        let vertexRead = VK_ACCESS_VERTEX_ATTRIBUTE_READ_BIT.rawValue
        memoryBarrier(commandBuffer, from: (transfer, transferWrite), to: (vertexInput, vertexRead))
        return usedBuffers
    }

    /// A barrier between every access of `source` in its stages and every access of `destination` in its stages.
    func memoryBarrier(
        _ commandBuffer: VkCommandBuffer,
        from source: (stages: UInt32, access: UInt32),
        to destination: (stages: UInt32, access: UInt32)
    ) {
        var barrier = VkMemoryBarrier()
        barrier.sType = VK_STRUCTURE_TYPE_MEMORY_BARRIER
        barrier.srcAccessMask = VkAccessFlags(source.access)
        barrier.dstAccessMask = VkAccessFlags(destination.access)

        context.functions.vkCmdPipelineBarrier(
            commandBuffer,
            VkPipelineStageFlags(source.stages),
            VkPipelineStageFlags(destination.stages),
            0,
            1,
            &barrier,
            0,
            nil,
            0,
            nil
        )
    }
}
#endif
