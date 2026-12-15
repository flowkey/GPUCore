#if os(Android) || os(Linux)
import CVulkan
import GPUCore

extension VulkanDevice {
    /// A staging buffer of `byteCount` bytes for an upload to `texture` that no unfinished upload reads.
    ///
    /// Every upload to one texture takes the same byte count. The texture keeps the buffers from its second upload on,
    /// so one that is uploaded to only once, as most images are, holds no second copy of its pixels.
    ///
    /// Pending commands and unfinished frames refer to the buffers they read, so one only the texture refers to is free.
    func stagingBuffer(for texture: VulkanTexture, byteCount: Int) -> VulkanBuffer? {
        for bufferIndex in texture.stagingBuffers.indices {
            if isKnownUniquelyReferenced(&texture.stagingBuffers[bufferIndex]) {
                return texture.stagingBuffers[bufferIndex]
            }
        }

        let usage = VkBufferUsageFlags(VK_BUFFER_USAGE_TRANSFER_SRC_BIT.rawValue)
        let buffer = VulkanBuffer(context: context, byteCount: byteCount, usage: usage, memoryUse: .staging)
        guard let buffer else {
            return nil
        }

        // One for each frame in flight and one being filled. Any beyond these go with the frame that reads them.
        if texture.hasUploads && texture.stagingBuffers.count <= Self.framesInFlight {
            texture.stagingBuffers.append(buffer)
        }

        texture.hasUploads = true
        return buffer
    }
}
#endif
