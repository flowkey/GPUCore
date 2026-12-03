#if os(Android) || os(Linux)
import CVulkan

/// One surface's swapchain in a renderer's cache.
///
/// The swapchain has:
/// - FIFO presentation and color attachment usage
/// - RGBA8 or BGRA8, the first the surface offers
/// - premultiplied alpha when offered, else inherited alpha, else opaque
/// - the surface's current rotation, or identity when not `drawsRotated`
/// - at least three images
public final class VulkanSwapchain {
    public let surface: VulkanSurface
    public var resources: VulkanSwapchainResources?

    public var format = VK_FORMAT_UNDEFINED
    /// In the surface's orientation; the images are turned by `transform`, so their size is `imageExtent`.
    public var extent = VkExtent2D(width: 0, height: 0)
    /// The rotation the images are drawn with, so the compositor shows them as they are instead of turning them itself.
    public var transform = VK_SURFACE_TRANSFORM_IDENTITY_BIT_KHR
    /// Whether the caller draws turned by `transform`, so the swapchain can take the surface's rotation.
    ///
    /// A compositor that can't rotate, as on many Android phones, would otherwise apply the rotation by drawing every
    /// frame again on the GPU.
    public var drawsRotated = true

    public var imageExtent: VkExtent2D {
        Self.isQuarterTurn(transform) ? VkExtent2D(width: extent.height, height: extent.width) : extent
    }

    /// The width the host asked for at the last attach.
    public var requestedWidth: UInt32 = 0
    /// The height the host asked for at the last attach.
    public var requestedHeight: UInt32 = 0

    /// Set by `OUT_OF_DATE` or an abandoned frame; the swapchain is recreated before the next acquire.
    public var isOutOfDate = false
    /// Set by `SUBOPTIMAL` with a changed surface extent; the swapchain is recreated at the next attach.
    public var extentChanged = false

    /// Results the next acquires return instead of calling the driver, so tests can inject failures.
    public var injectedAcquireResults: [VkResult] = []
    public var recreations = 0

    public init(surface: VulkanSurface) {
        self.surface = surface
    }

    /// Makes the swapchain for `width` x `height`, replacing the old one's resources.
    ///
    /// It returns the old resources, which the caller retires.
    public func recreate(width: UInt32, height: UInt32) -> (result: VkResult, old: VulkanSwapchainResources?) {
        let context = surface.context
        let instanceFunctions = context.instanceFunctions
        guard
            let getCapabilities = instanceFunctions.vkGetPhysicalDeviceSurfaceCapabilitiesKHR,
            let getFormats = instanceFunctions.vkGetPhysicalDeviceSurfaceFormatsKHR,
            let createSwapchain = context.functions.vkCreateSwapchainKHR,
            let getImages = context.functions.vkGetSwapchainImagesKHR
        else {
            return (VK_ERROR_EXTENSION_NOT_PRESENT, nil)
        }

        var capabilities = VkSurfaceCapabilitiesKHR()
        let capabilityResult = getCapabilities(context.physicalDevice, surface.surface, &capabilities)
        guard capabilityResult == VK_SUCCESS else {
            return (capabilityResult, nil)
        }

        var formatCount: UInt32 = 0
        _ = getFormats(context.physicalDevice, surface.surface, &formatCount, nil)
        var formats = [VkSurfaceFormatKHR](repeating: VkSurfaceFormatKHR(), count: Int(formatCount))
        _ = getFormats(context.physicalDevice, surface.surface, &formatCount, &formats)
        let surfaceFormat = formats.prefix(Int(formatCount)).first {
            $0.format == VK_FORMAT_R8G8B8A8_UNORM || $0.format == VK_FORMAT_B8G8R8A8_UNORM
        }

        guard let surfaceFormat else {
            return (VK_ERROR_FORMAT_NOT_SUPPORTED, nil)
        }

        let extent = Self.extent(capabilities, width: width, height: height)
        let transform = self.transform(for: capabilities)
        // The minimum is clamped so that one more than it cannot overflow.
        let wantedImageCount = max(min(capabilities.minImageCount, UInt32.max - 1) + 1, 3)
        // A maximum of 0 means the surface sets no maximum.
        let maximumImageCount = capabilities.maxImageCount == 0 ? UInt32.max : capabilities.maxImageCount
        let minimumImageCount = min(wantedImageCount, maximumImageCount)

        var swapchainInfo = VkSwapchainCreateInfoKHR()
        swapchainInfo.sType = VK_STRUCTURE_TYPE_SWAPCHAIN_CREATE_INFO_KHR
        swapchainInfo.surface = surface.surface
        swapchainInfo.minImageCount = minimumImageCount
        swapchainInfo.imageFormat = surfaceFormat.format
        swapchainInfo.imageColorSpace = surfaceFormat.colorSpace
        swapchainInfo.imageExtent = Self.isQuarterTurn(transform)
            ? VkExtent2D(width: extent.height, height: extent.width)
            : extent

        swapchainInfo.imageArrayLayers = 1
        swapchainInfo.imageUsage = VkImageUsageFlags(VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT.rawValue)
        swapchainInfo.imageSharingMode = VK_SHARING_MODE_EXCLUSIVE
        swapchainInfo.preTransform = transform
        swapchainInfo.compositeAlpha = Self.compositeAlpha(capabilities.supportedCompositeAlpha)
        swapchainInfo.presentMode = VK_PRESENT_MODE_FIFO_KHR
        swapchainInfo.clipped = VkBool32(VK_TRUE)
        swapchainInfo.oldSwapchain = resources?.swapchain ?? VK_NULL_HANDLE
        var swapchain: VulkanNullable<VkSwapchainKHR> = VK_NULL_HANDLE
        let result = createSwapchain(context.device, &swapchainInfo, nil, &swapchain)

        // Even a failed creation retires the old swapchain.
        let oldResources = resources
        resources = nil
        guard result == VK_SUCCESS, let swapchain = nonNull(swapchain) else {
            return (result, oldResources)
        }

        var imageCount: UInt32 = 0
        _ = getImages(context.device, swapchain, &imageCount, nil)
        var images = [VulkanNullable<VkImage>](repeating: VK_NULL_HANDLE, count: Int(imageCount))
        _ = getImages(context.device, swapchain, &imageCount, &images)

        // Built up image by image, so a failure part-way can destroy what was made so far.
        var resources = VulkanSwapchainResources(
            surface: surface,
            swapchain: swapchain,
            images: [],
            views: [],
            identities: [],
            renderFinished: []
        )

        for image in images.prefix(Int(imageCount)).compactMap(nonNull) {
            let view = VulkanImages.makeView(
                context: context,
                image: image,
                format: surfaceFormat.format,
                aspect: VkImageAspectFlags(VK_IMAGE_ASPECT_COLOR_BIT.rawValue)
            )

            guard let view else {
                resources.destroy(context: context)
                return (VK_ERROR_OUT_OF_HOST_MEMORY, oldResources)
            }

            var semaphoreInfo = VkSemaphoreCreateInfo()
            semaphoreInfo.sType = VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO
            var semaphore: VulkanNullable<VkSemaphore> = VK_NULL_HANDLE
            guard
                context.functions.vkCreateSemaphore(context.device, &semaphoreInfo, nil, &semaphore) == VK_SUCCESS,
                let semaphore = nonNull(semaphore)
            else {
                context.functions.vkDestroyImageView(context.device, view, nil)
                resources.destroy(context: context)
                return (VK_ERROR_OUT_OF_HOST_MEMORY, oldResources)
            }

            resources.images.append(image)
            resources.views.append(view)
            resources.identities.append(context.makeIdentity())
            resources.renderFinished.append(semaphore)
        }

        self.resources = resources
        self.format = surfaceFormat.format
        self.extent = extent
        self.transform = transform
        requestedWidth = width
        requestedHeight = height
        isOutOfDate = false
        extentChanged = false
        recreations += 1
        return (VK_SUCCESS, oldResources)
    }
}
#endif
