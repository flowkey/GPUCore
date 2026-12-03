#if os(Android) || os(Linux)
import CVulkan
import GPUCore

/// A swapchain image acquired for one frame, presented when the frame ends.
public final class VulkanDrawable: GPUDrawable {
    /// The size the client draws, before the turn of the swapchain's images.
    public let width: Int
    public let height: Int
    public let format: GPUTextureFormat
    public let quarterTurns: Int

    let swapchain: VulkanSwapchain
    let imageIndex: UInt32
    let image: VkImage
    let view: VkImageView
    let renderFinished: VkSemaphore
    /// The layout the last pass left the image in, so a later pass of the frame loads what it drew.
    var layout = VK_IMAGE_LAYOUT_UNDEFINED

    init?(swapchain: VulkanSwapchain, imageIndex: UInt32) {
        let index = Int(clamping: imageIndex)
        guard
            let resources = swapchain.resources,
            index < resources.images.count,
            index < resources.views.count,
            index < resources.renderFinished.count
        else {
            return nil
        }

        width = Int(clamping: swapchain.extent.width)
        height = Int(clamping: swapchain.extent.height)
        format = swapchain.format == VK_FORMAT_B8G8R8A8_UNORM ? .bgra8Unorm : .rgba8Unorm
        quarterTurns = Self.quarterTurns(swapchain.transform)

        self.swapchain = swapchain
        self.imageIndex = imageIndex
        image = resources.images[index]
        view = resources.views[index]
        renderFinished = resources.renderFinished[index]
    }

    private static func quarterTurns(_ transform: VkSurfaceTransformFlagBitsKHR) -> Int {
        switch transform {
        case VK_SURFACE_TRANSFORM_ROTATE_90_BIT_KHR: 1
        case VK_SURFACE_TRANSFORM_ROTATE_180_BIT_KHR: 2
        case VK_SURFACE_TRANSFORM_ROTATE_270_BIT_KHR: 3
        default: 0
        }
    }
}

/// What a pass draws into, a texture or the frame's drawable, in the terms the render pass needs.
struct VulkanPassTarget {
    let texture: VulkanTexture?
    let drawable: VulkanDrawable?

    let view: VkImageView
    let format: VkFormat

    /// The size the client draws, before any turn of a drawable.
    let width: Int
    let height: Int
    let quarterTurns: Int
    /// The size of the image itself, turned with the drawable.
    let imageExtent: VkExtent2D
    let finalLayout: VkImageLayout

    /// Nil for a texture that isn't a single-sample color render target.
    init?(_ target: GPURenderTarget<VulkanTexture, VulkanDrawable>) {
        switch target {
        case .texture(let texture):
            let isColorTarget = texture.usage.contains(.renderTarget) && texture.format != .stencil8
            guard isColorTarget, texture.sampleCount == 1 else {
                return nil
            }

            self.texture = texture
            drawable = nil
            view = texture.view
            format = texture.vulkanFormat

            width = texture.width
            height = texture.height
            quarterTurns = 0
            imageExtent = VkExtent2D(width: UInt32(clamping: width), height: UInt32(clamping: height))

            // A texture that isn't sampled is only ever drawn into again.
            let attachmentLayout = VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL
            let isSampled = texture.usage.contains(.sampled)
            finalLayout = isSampled ? VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL : attachmentLayout

        case .drawable(let drawable):
            texture = nil
            self.drawable = drawable
            view = drawable.view
            format = drawable.swapchain.format

            width = drawable.width
            height = drawable.height
            quarterTurns = drawable.quarterTurns
            imageExtent = drawable.swapchain.imageExtent
            finalLayout = VK_IMAGE_LAYOUT_PRESENT_SRC_KHR
        }
    }

    /// The layout the image is in before the pass.
    var layout: VkImageLayout {
        texture?.layout ?? drawable?.layout ?? VK_IMAGE_LAYOUT_UNDEFINED
    }

    /// Records that the pass leaves the image in `finalLayout`.
    func finishPass() {
        texture?.layout = finalLayout
        drawable?.layout = finalLayout
    }
}
#endif
