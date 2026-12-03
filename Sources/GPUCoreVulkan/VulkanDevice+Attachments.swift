#if os(Android) || os(Linux)
import CVulkan
import GPUCore

/// The images a pass's framebuffer holds besides its target.
struct VulkanPassAttachments {
    let multisampledColor: VulkanTexture?
    let stencil: VulkanTexture?
}

extension VulkanDevice {
    /// The pass's multisampled color and stencil, each the size of the target's image.
    ///
    /// The client makes them the size it draws. A drawable turned a quarter has its image's width and height swapped,
    /// so a turned twin of the same format stands in. Each pass clears and discards both, so nothing the client could
    /// see differs.
    func attachments(
        of pass: GPURenderPass<VulkanTexture, VulkanDrawable>,
        target: VulkanPassTarget
    ) throws(GPUError) -> VulkanPassAttachments {
        let multisampledColor = try pass.multisampledColor.map { texture throws(GPUError) in
            let matchesTarget = texture.sampleCount == 4 && texture.vulkanFormat == target.format
            guard matchesTarget, texture.usage.contains(.renderTarget) else {
                throw .invalidUse
            }

            return try attachment(texture, extent: target.imageExtent)
        }

        let sampleCount = multisampledColor == nil ? 1 : 4
        let stencil = try pass.stencil.map { texture throws(GPUError) in
            guard texture.format == .stencil8, texture.sampleCount == sampleCount else {
                throw .invalidUse
            }

            return try attachment(texture, extent: target.imageExtent)
        }

        return VulkanPassAttachments(multisampledColor: multisampledColor, stencil: stencil)
    }

    private func attachment(_ texture: VulkanTexture, extent: VkExtent2D) throws(GPUError) -> VulkanTexture {
        let width = Int(clamping: extent.width)
        let height = Int(clamping: extent.height)
        if texture.width == width && texture.height == height {
            return texture
        }

        guard texture.width == height, texture.height == width else {
            throw .invalidUse
        }

        if let turnedTwin = texture.turnedTwin {
            return turnedTwin
        }

        let descriptor = GPUTextureDescriptor(
            width: width,
            height: height,
            format: texture.format,
            isMipmapped: false,
            sampleCount: texture.sampleCount,
            usage: texture.usage
        )

        guard let turnedTwin = context.makeTexture(descriptor, maximumSize: maximumTextureSize) else {
            throw .outOfMemory
        }

        texture.turnedTwin = turnedTwin
        return turnedTwin
    }
}
#endif
