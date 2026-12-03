#if os(Android) || os(Linux)
import CVulkan
import GPUCore

extension VulkanContext {
    /// A texture for `descriptor`. Nil when the descriptor is invalid or the device refuses the image or its memory.
    ///
    /// Only sampled textures may have mips or a swizzled format, and only render targets may be multisampled.
    func makeTexture(_ descriptor: GPUTextureDescriptor, maximumSize: Int) -> VulkanTexture? {
        let sizeFits = descriptor.width <= maximumSize && descriptor.height <= maximumSize
        let isMultisampled = descriptor.sampleCount == 4
        let isStencil = descriptor.format == .stencil8
        let hasOneLevel = descriptor.mipLevelCount == 1
        let isUnswizzledColor = descriptor.format == .rgba8Unorm || descriptor.format == .bgra8Unorm

        let usageFits = if isStencil {
            descriptor.usage == .renderTarget && hasOneLevel
        } else if descriptor.usage == .renderTarget {
            hasOneLevel && isUnswizzledColor
        } else if descriptor.usage == [.sampled, .renderTarget] {
            hasOneLevel && isUnswizzledColor && descriptor.sampleCount == 1
        } else {
            descriptor.usage == .sampled && descriptor.sampleCount == 1
        }

        guard
            descriptor.width > 0,
            descriptor.height > 0,
            sizeFits,
            descriptor.sampleCount == 1 || isMultisampled,
            usageFits,
            let width = UInt32(exactly: descriptor.width),
            let height = UInt32(exactly: descriptor.height),
            let mipLevels = UInt32(exactly: descriptor.mipLevelCount)
        else {
            return nil
        }

        let vulkanFormat = isStencil ? stencilFormat : Self.vulkanFormat(descriptor.format)
        let aspect = isStencil ? stencilAspect : VkImageAspectFlags(VK_IMAGE_ASPECT_COLOR_BIT.rawValue)
        let usage = Self.imageUsage(descriptor.usage, isStencil: isStencil)

        var imageDescription = VkImageCreateInfo()
        imageDescription.sType = VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO
        imageDescription.imageType = VK_IMAGE_TYPE_2D
        imageDescription.format = vulkanFormat
        imageDescription.extent = VkExtent3D(width: width, height: height, depth: 1)
        imageDescription.mipLevels = mipLevels
        imageDescription.arrayLayers = 1
        imageDescription.samples = isMultisampled ? VK_SAMPLE_COUNT_4_BIT : VK_SAMPLE_COUNT_1_BIT
        imageDescription.tiling = VK_IMAGE_TILING_OPTIMAL
        imageDescription.usage = VkImageUsageFlags(usage)
        imageDescription.sharingMode = VK_SHARING_MODE_EXCLUSIVE
        imageDescription.initialLayout = VK_IMAGE_LAYOUT_UNDEFINED

        var image: VulkanNullable<VkImage> = VK_NULL_HANDLE
        let imageResult = functions.vkCreateImage(device, &imageDescription, nil, &image)
        guard imageResult == VK_SUCCESS, let image = nonNull(image) else {
            return nil
        }

        var requirements = VkMemoryRequirements()
        functions.vkGetImageMemoryRequirements(device, image, &requirements)

        let isSampled = descriptor.usage.contains(.sampled)
        let memoryUse: VulkanMemory.Use = isSampled ? .geometry : .transientAttachment
        let allocation = memory.allocate(requirements, for: memoryUse, device: device, functions: functions)
        guard let allocation, functions.vkBindImageMemory(device, image, allocation.memory, 0) == VK_SUCCESS else {
            functions.vkDestroyImage(device, image, nil)
            if let allocation {
                VulkanMemory.free(allocation, device: device, functions: functions)
            }

            return nil
        }

        var viewDescription = VkImageViewCreateInfo()
        viewDescription.sType = VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO
        viewDescription.image = image
        viewDescription.viewType = VK_IMAGE_VIEW_TYPE_2D
        viewDescription.format = vulkanFormat
        viewDescription.components = Self.swizzle(descriptor.format)
        viewDescription.subresourceRange = VkImageSubresourceRange(
            aspectMask: aspect,
            baseMipLevel: 0,
            levelCount: mipLevels,
            baseArrayLayer: 0,
            layerCount: 1
        )

        var view: VulkanNullable<VkImageView> = VK_NULL_HANDLE
        let viewResult = functions.vkCreateImageView(device, &viewDescription, nil, &view)
        guard viewResult == VK_SUCCESS, let view = nonNull(view) else {
            functions.vkDestroyImage(device, image, nil)
            VulkanMemory.free(allocation, device: device, functions: functions)
            return nil
        }

        return VulkanTexture(
            image: image,
            view: view,
            ownership: .owned(allocation.memory),
            descriptor: descriptor,
            vulkanFormat: vulkanFormat,
            aspect: aspect,
            context: self
        )
    }

    /// The image usage of a texture's usage.
    ///
    /// A render target that isn't sampled is transient, so tilers can keep it in tile memory.
    private static func imageUsage(_ usage: GPUTextureUsage, isStencil: Bool) -> UInt32 {
        let transfers = VK_IMAGE_USAGE_TRANSFER_SRC_BIT.rawValue | VK_IMAGE_USAGE_TRANSFER_DST_BIT.rawValue
        let sampledBits = VK_IMAGE_USAGE_SAMPLED_BIT.rawValue | transfers

        let stencilBit = VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT.rawValue
        let attachmentBit = isStencil ? stencilBit : VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT.rawValue
        let isSampled = usage.contains(.sampled)
        let transientBit = isSampled ? 0 : VK_IMAGE_USAGE_TRANSIENT_ATTACHMENT_BIT.rawValue
        let renderTargetBits = usage.contains(.renderTarget) ? attachmentBit | transientBit : 0
        return (isSampled ? sampledBits : 0) | renderTargetBits
    }

    /// The Vulkan format of a color format. A stencil's format depends on the device, so it is `stencilFormat`.
    static func vulkanFormat(_ format: GPUTextureFormat) -> VkFormat {
        switch format {
        case .rgba8Unorm: VK_FORMAT_R8G8B8A8_UNORM
        case .bgra8Unorm: VK_FORMAT_B8G8R8A8_UNORM
        case .luminanceAlpha8Unorm: VK_FORMAT_R8G8_UNORM
        case .alpha8Unorm: VK_FORMAT_R8_UNORM
        case .stencil8: VK_FORMAT_S8_UINT
        }
    }

    /// Samples luminance-alpha as (l, l, l, a) and alpha as (0, 0, 0, a), as `GL_LUMINANCE_ALPHA` and `GL_ALPHA` did.
    static func swizzle(_ format: GPUTextureFormat) -> VkComponentMapping {
        switch format {
        case .luminanceAlpha8Unorm:
            VkComponentMapping(
                r: VK_COMPONENT_SWIZZLE_R,
                g: VK_COMPONENT_SWIZZLE_R,
                b: VK_COMPONENT_SWIZZLE_R,
                a: VK_COMPONENT_SWIZZLE_G
            )

        case .alpha8Unorm:
            VkComponentMapping(
                r: VK_COMPONENT_SWIZZLE_ZERO,
                g: VK_COMPONENT_SWIZZLE_ZERO,
                b: VK_COMPONENT_SWIZZLE_ZERO,
                a: VK_COMPONENT_SWIZZLE_R
            )

        case .rgba8Unorm, .bgra8Unorm, .stencil8:
            VkComponentMapping(
                r: VK_COMPONENT_SWIZZLE_IDENTITY,
                g: VK_COMPONENT_SWIZZLE_IDENTITY,
                b: VK_COMPONENT_SWIZZLE_IDENTITY,
                a: VK_COMPONENT_SWIZZLE_IDENTITY
            )
        }
    }
}
#endif
