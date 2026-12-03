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
    /// The size in the surface's orientation.
    ///
    /// The images are turned by `transform`, so their size is `imageExtent`.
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

    /// Set by `OUT_OF_DATE` or an abandoned frame, so the swapchain is recreated before the next acquire.
    public var isOutOfDate = false
    /// Set by `SUBOPTIMAL` with a changed surface extent, so the swapchain is recreated at the next attach.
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
    public func recreate(width: UInt32, height: UInt32) -> (result: VkResult, retired: VulkanSwapchainResources?) {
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
        var formats = [VkSurfaceFormatKHR](repeating: VkSurfaceFormatKHR(), count: Int(clamping: formatCount))
        _ = getFormats(context.physicalDevice, surface.surface, &formatCount, &formats)
        let reportedFormats = formats.prefix(Int(clamping: formatCount))
        let surfaceFormat = reportedFormats.first(where: {
            $0.format == VK_FORMAT_R8G8B8A8_UNORM || $0.format == VK_FORMAT_B8G8R8A8_UNORM
        })

        guard let surfaceFormat else {
            return (VK_ERROR_FORMAT_NOT_SUPPORTED, nil)
        }

        let extent = Self.extent(capabilities, width: width, height: height)
        let transform = self.transform(for: capabilities)
        let turnedExtent = VkExtent2D(width: extent.height, height: extent.width)
        let imageExtent = Self.isQuarterTurn(transform) ? turnedExtent : extent

        // The minimum is clamped so that one more than it cannot overflow.
        let wantedImageCount = max(min(capabilities.minImageCount, UInt32.max - 1) + 1, 3)
        // A maximum of 0 means the surface sets no maximum.
        let maximumImageCount = capabilities.maxImageCount == 0 ? UInt32.max : capabilities.maxImageCount
        let minimumImageCount = min(wantedImageCount, maximumImageCount)

        var swapchainDescription = VkSwapchainCreateInfoKHR()
        swapchainDescription.sType = VK_STRUCTURE_TYPE_SWAPCHAIN_CREATE_INFO_KHR
        swapchainDescription.surface = surface.surface
        swapchainDescription.minImageCount = minimumImageCount
        swapchainDescription.imageFormat = surfaceFormat.format
        swapchainDescription.imageColorSpace = surfaceFormat.colorSpace
        swapchainDescription.imageExtent = imageExtent
        swapchainDescription.imageArrayLayers = 1
        swapchainDescription.imageUsage = VkImageUsageFlags(VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT.rawValue)
        swapchainDescription.imageSharingMode = VK_SHARING_MODE_EXCLUSIVE
        swapchainDescription.preTransform = transform
        swapchainDescription.compositeAlpha = Self.compositeAlpha(capabilities.supportedCompositeAlpha)
        swapchainDescription.presentMode = VK_PRESENT_MODE_FIFO_KHR
        swapchainDescription.clipped = VkBool32(VK_TRUE)
        swapchainDescription.oldSwapchain = resources?.swapchain ?? VK_NULL_HANDLE

        var swapchain: VulkanNullable<VkSwapchainKHR> = VK_NULL_HANDLE
        let result = createSwapchain(context.device, &swapchainDescription, nil, &swapchain)

        // Even a failed creation retires the old swapchain.
        let retiredResources = resources
        resources = nil
        guard result == VK_SUCCESS, let swapchain = nonNull(swapchain) else {
            return (result, retiredResources)
        }

        var imageCount: UInt32 = 0
        _ = getImages(context.device, swapchain, &imageCount, nil)
        var images = [VulkanNullable<VkImage>](repeating: VK_NULL_HANDLE, count: Int(clamping: imageCount))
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

        for image in images.prefix(Int(clamping: imageCount)).compactMap(nonNull) {
            let view = VulkanImages.makeView(
                context: context,
                image: image,
                format: surfaceFormat.format,
                aspect: VkImageAspectFlags(VK_IMAGE_ASPECT_COLOR_BIT.rawValue)
            )

            guard let view else {
                resources.destroy(context: context)
                return (VK_ERROR_OUT_OF_HOST_MEMORY, retiredResources)
            }

            var semaphoreDescription = VkSemaphoreCreateInfo()
            semaphoreDescription.sType = VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO

            var semaphore: VulkanNullable<VkSemaphore> = VK_NULL_HANDLE
            let semaphoreResult = context.functions.vkCreateSemaphore(
                context.device,
                &semaphoreDescription,
                nil,
                &semaphore
            )

            guard semaphoreResult == VK_SUCCESS, let semaphore = nonNull(semaphore) else {
                context.functions.vkDestroyImageView(context.device, view, nil)
                resources.destroy(context: context)
                return (VK_ERROR_OUT_OF_HOST_MEMORY, retiredResources)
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
        recreations &+= 1
        return (VK_SUCCESS, retiredResources)
    }
}
#endif
