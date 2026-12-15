#if os(Android) || os(Linux)
import CVulkan
import GPUCore

/// An image with one view of every level, and the memory it owns, if any.
///
/// It is destroyed with its last reference. Frames keep the textures they use until they have finished, so a texture
/// drawn by one device on a context and sampled by another stays alive for both.
///
/// A sampled texture rests in `SHADER_READ_ONLY_OPTIMAL` between commands. Every pass, upload, copy and mipmap
/// generation leaves it there, behind a barrier that makes its writes visible to later fragment shaders on the queue.
/// Another device on the same context may therefore sample it in any frame it submits after the frame that drew it.
public final class VulkanTexture: GPUTexture {
    /// What the texture destroys with itself.
    enum Ownership {
        /// The image, its view and its memory.
        case owned(VkDeviceMemory)
        /// The image, its view and the memory imported from a hardware buffer.
        ///
        /// The view was made with the sampler's conversion, so the texture keeps the sampler alive.
        case imported(VkDeviceMemory, sampler: VulkanSampler)
        /// The image, its view and its memory, for YCbCr planes uploaded to it.
        ///
        /// The view was made with the sampler's conversion, so the texture keeps the sampler alive.
        case uploadedPlanes(VkDeviceMemory, sampler: VulkanSampler)
        /// Nothing, because an imported texture owns the image and view, and destroys them.
        case borrowedImport(sampler: VulkanSampler)
        /// Nothing, because the image belongs to whoever lent it.
        case borrowed
    }

    public let image: VkImage
    public let view: VkImageView

    public let width: Int
    public let height: Int
    public let format: GPUTextureFormat
    public let mipLevelCount: Int
    public let sampleCount: Int
    public let usage: GPUTextureUsage
    public let vulkanFormat: VkFormat

    /// The layout the last recorded command leaves the image in.
    ///
    /// Every device on the context shares it, so it must be used from one thread at a time, as devices are. Whoever
    /// else records commands on a borrowed image sets it to the layout they leave it in.
    public var layout = VK_IMAGE_LAYOUT_UNDEFINED

    /// The same attachment with width and height swapped, for passes into drawables turned a quarter.
    var turnedTwin: VulkanTexture?
    /// Whether anything was uploaded to it. Later uploads keep their staging buffers.
    var hasUploads = false
    /// The staging buffers its uploads reuse.
    var stagingBuffers: [VulkanBuffer] = []
    let aspect: VkImageAspectFlags
    let ownership: Ownership
    private let context: VulkanContext

    init(
        image: VkImage,
        view: VkImageView,
        ownership: Ownership,
        descriptor: GPUTextureDescriptor,
        vulkanFormat: VkFormat,
        aspect: VkImageAspectFlags,
        context: VulkanContext
    ) {
        self.image = image
        self.view = view
        self.ownership = ownership

        width = descriptor.width
        height = descriptor.height
        format = descriptor.format
        mipLevelCount = descriptor.mipLevelCount
        sampleCount = descriptor.sampleCount
        usage = descriptor.usage

        self.vulkanFormat = vulkanFormat
        self.aspect = aspect
        self.context = context
    }

    /// A texture of an image and view someone else made and destroys, in `layout`.
    ///
    /// The image has a single sample and level. It needs `SAMPLED` and both `TRANSFER` usages to be `sampled`, and
    /// `COLOR_ATTACHMENT` usage to be a `renderTarget`.
    public convenience init(
        borrowing image: VkImage,
        view: VkImageView,
        format: GPUTextureFormat,
        width: Int,
        height: Int,
        usage: GPUTextureUsage,
        layout: VkImageLayout,
        context: VulkanContext
    ) {
        let descriptor = GPUTextureDescriptor(
            width: width,
            height: height,
            format: format,
            isMipmapped: false,
            sampleCount: 1,
            usage: usage
        )

        self.init(
            image: image,
            view: view,
            ownership: .borrowed,
            descriptor: descriptor,
            vulkanFormat: VulkanContext.vulkanFormat(format),
            aspect: VkImageAspectFlags(VK_IMAGE_ASPECT_COLOR_BIT.rawValue),
            context: context
        )

        self.layout = layout
    }

    /// A texture of the same image and view that destroys nothing, for frames to sample while this one owns them.
    ///
    /// Frames may keep it after they have finished, so this texture can stay with whoever imported it and be destroyed
    /// there, once the frames that sampled the borrowed one have finished. A frame acquires the borrowed texture from
    /// the producer as it would this one. Nil unless this texture was imported from a hardware buffer.
    ///
    /// The borrowed texture shares no state with this one, so it can be sent to another isolation domain while this one
    /// stays.
    public func borrowed() -> sending VulkanTexture? {
        guard case .imported(_, let sampler) = ownership else {
            return nil
        }

        let descriptor = GPUTextureDescriptor(
            width: width,
            height: height,
            format: format,
            isMipmapped: false,
            sampleCount: sampleCount,
            usage: usage
        )

        return VulkanTexture(
            image: image,
            view: view,
            ownership: .borrowedImport(sampler: sampler),
            descriptor: descriptor,
            vulkanFormat: vulkanFormat,
            aspect: aspect,
            context: context
        )
    }

    /// The sampler a hardware-buffer texture's view was made for, or nil for any other texture.
    var hardwareBufferSampler: VulkanSampler? {
        switch ownership {
        case .imported(_, let sampler), .borrowedImport(let sampler): sampler
        case .uploadedPlanes, .owned, .borrowed: nil
        }
    }

    /// The sampler whose conversion its view was made with, or nil for a view without one.
    var conversionSampler: VulkanSampler? {
        switch ownership {
        case .imported(_, let sampler), .borrowedImport(let sampler), .uploadedPlanes(_, let sampler): sampler
        case .owned, .borrowed: nil
        }
    }

    /// Whether shaders can sample it, as sampled textures and textures with a converting view can.
    var isSampleable: Bool {
        conversionSampler != nil || usage.contains(.sampled)
    }

    /// The YCbCr conversion its view was made with, or nil for a view without one.
    var conversion: VkSamplerYcbcrConversion? {
        conversionSampler?.conversion
    }

    /// The size of level 0, for copies.
    var extent: VkExtent3D {
        VkExtent3D(width: UInt32(clamping: width), height: UInt32(clamping: height), depth: 1)
    }

    deinit {
        let memory: VkDeviceMemory
        switch ownership {
        case .owned(let ownedMemory): memory = ownedMemory
        case .imported(let importedMemory, _): memory = importedMemory
        case .uploadedPlanes(let uploadedMemory, _): memory = uploadedMemory
        case .borrowedImport, .borrowed: return
        }

        context.functions.vkDestroyImageView(context.device, view, nil)
        context.functions.vkDestroyImage(context.device, image, nil)
        context.functions.vkFreeMemory(context.device, memory, nil)
    }
}
#endif
