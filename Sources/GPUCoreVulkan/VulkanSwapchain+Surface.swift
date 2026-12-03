#if os(Android) || os(Linux)
import CVulkan

extension VulkanSwapchain {
    /// The surface's extent, or the requested size clamped to the allowed range when the surface lets the swapchain
    /// decide.
    public static func extent(_ capabilities: VkSurfaceCapabilitiesKHR, width: UInt32, height: UInt32) -> VkExtent2D {
        guard capabilities.currentExtent.width == UInt32.max else {
            return capabilities.currentExtent
        }

        return VkExtent2D(
            width: min(max(width, capabilities.minImageExtent.width), capabilities.maxImageExtent.width),
            height: min(max(height, capabilities.minImageExtent.height), capabilities.maxImageExtent.height)
        )
    }

    /// The surface's current rotation when the caller `drawsRotated`, else identity when supported.
    ///
    /// A mirrored surface also gets identity when supported.
    public func transform(for capabilities: VkSurfaceCapabilitiesKHR) -> VkSurfaceTransformFlagBitsKHR {
        let rotations = [
            VK_SURFACE_TRANSFORM_ROTATE_90_BIT_KHR,
            VK_SURFACE_TRANSFORM_ROTATE_180_BIT_KHR,
            VK_SURFACE_TRANSFORM_ROTATE_270_BIT_KHR,
        ]

        let currentTransform = capabilities.currentTransform
        let supportsCurrentTransform = capabilities.supportedTransforms & currentTransform.rawValue != 0
        if drawsRotated, rotations.contains(currentTransform), supportsCurrentTransform {
            return currentTransform
        }

        let identity = VK_SURFACE_TRANSFORM_IDENTITY_BIT_KHR
        return capabilities.supportedTransforms & identity.rawValue != 0 ? identity : currentTransform
    }

    public static func isQuarterTurn(_ transform: VkSurfaceTransformFlagBitsKHR) -> Bool {
        transform == VK_SURFACE_TRANSFORM_ROTATE_90_BIT_KHR || transform == VK_SURFACE_TRANSFORM_ROTATE_270_BIT_KHR
    }

    public static func compositeAlpha(_ supported: VkCompositeAlphaFlagsKHR) -> VkCompositeAlphaFlagBitsKHR {
        let preferredModes = [VK_COMPOSITE_ALPHA_PRE_MULTIPLIED_BIT_KHR, VK_COMPOSITE_ALPHA_INHERIT_BIT_KHR]
        let supportedMode = preferredModes.first(where: { supported & $0.rawValue != 0 })
        return supportedMode ?? VK_COMPOSITE_ALPHA_OPAQUE_BIT_KHR
    }

    /// Whether the surface now reports a fixed extent, or a rotation, other than the swapchain's.
    public func surfaceDiffers() -> Bool {
        let context = surface.context
        var capabilities = VkSurfaceCapabilitiesKHR()
        guard
            let getCapabilities = context.instanceFunctions.vkGetPhysicalDeviceSurfaceCapabilitiesKHR,
            getCapabilities(context.physicalDevice, surface.surface, &capabilities) == VK_SUCCESS
        else {
            return false
        }

        guard transform(for: capabilities) == transform else {
            return true
        }

        if capabilities.currentExtent.width == UInt32.max {
            return false
        }

        return capabilities.currentExtent.width != extent.width || capabilities.currentExtent.height != extent.height
    }
}
#endif
