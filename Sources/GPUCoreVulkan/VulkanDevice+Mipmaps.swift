#if os(Android) || os(Linux)
import CVulkan
import GPUCore

extension VulkanDevice {
    /// Generates the other mip levels from level 0 and leaves every level ready for sampling.
    ///
    /// Every level starts in `TRANSFER_DST_OPTIMAL`. Each level is blitted from the one before at half its size.
    func finishLevels(of texture: VulkanTexture, in commandBuffer: VkCommandBuffer) {
        let transferSource = VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL
        let transferDestination = VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL
        let shaderRead = VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL
        var width = Int32(clamping: texture.width)
        var height = Int32(clamping: texture.height)

        for level in 1 ..< max(texture.mipLevelCount, 1) {
            let sourceLevel = level - 1 ..< level
            barrier(texture, levels: sourceLevel, from: transferDestination, to: transferSource, in: commandBuffer)

            let nextWidth = max(width / 2, 1)
            let nextHeight = max(height / 2, 1)

            var blit = VkImageBlit()
            blit.srcSubresource = Self.colorLayers(mipLevel: UInt32(clamping: level - 1))
            blit.srcOffsets = (VkOffset3D(x: 0, y: 0, z: 0), VkOffset3D(x: width, y: height, z: 1))
            blit.dstSubresource = Self.colorLayers(mipLevel: UInt32(clamping: level))
            blit.dstOffsets = (VkOffset3D(x: 0, y: 0, z: 0), VkOffset3D(x: nextWidth, y: nextHeight, z: 1))

            context.functions.vkCmdBlitImage(
                commandBuffer,
                texture.image,
                transferSource,
                texture.image,
                transferDestination,
                1,
                &blit,
                VK_FILTER_LINEAR
            )

            barrier(texture, levels: sourceLevel, from: transferSource, to: shaderRead, in: commandBuffer)
            width = nextWidth
            height = nextHeight
        }

        let lastLevel = texture.mipLevelCount - 1 ..< texture.mipLevelCount
        barrier(texture, levels: lastLevel, from: transferDestination, to: shaderRead, in: commandBuffer)
        texture.layout = shaderRead
    }
}
#endif
