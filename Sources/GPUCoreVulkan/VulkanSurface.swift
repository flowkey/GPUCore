#if os(Android) || os(Linux)
import CVulkan

/// A presentable surface the host made.
///
/// The host makes it with one of:
/// - `makeAndroid`, for an `ANativeWindow`, with `VK_KHR_android_surface`
/// - `makeHeadless`, for host tests, with `VK_EXT_headless_surface`
///
/// A renderer keeps it alive as long as it keeps a `VulkanSwapchain` on it.
public final class VulkanSurface {
    public let context: VulkanContext
    public let surface: VkSurfaceKHR
    /// The window the surface was made for, an `ANativeWindow*`, or nil for a headless surface.
    public let window: UnsafeMutableRawPointer?

    public init(context: VulkanContext, surface: VkSurfaceKHR, window: UnsafeMutableRawPointer?) {
        self.context = context
        self.surface = surface
        self.window = window
    }

    /// A headless surface.
    ///
    /// Nil when the context was made without surfaces or the driver lacks `VK_EXT_headless_surface`.
    public static func makeHeadless(context: VulkanContext) -> VulkanSurface? {
        guard
            context.surfacesEnabled,
            let createSurface = context.instanceFunctions.vkCreateHeadlessSurfaceEXT
        else {
            return nil
        }

        var surfaceDescription = VkHeadlessSurfaceCreateInfoEXT()
        surfaceDescription.sType = VK_STRUCTURE_TYPE_HEADLESS_SURFACE_CREATE_INFO_EXT

        var surface: VulkanNullable<VkSurfaceKHR> = VK_NULL_HANDLE
        let result = createSurface(context.instance, &surfaceDescription, nil, &surface)
        guard result == VK_SUCCESS, let surface = nonNull(surface) else {
            return nil
        }

        return VulkanSurface(context: context, surface: surface, window: nil)
    }

    #if os(Android)
    /// A surface on an `ANativeWindow*`, which comes from `ANativeWindow_fromSurface` or a NativeActivity.
    ///
    /// Nil when the context was made without surfaces or the driver refuses the window. The host holds its own
    /// reference to the window with `ANativeWindow_acquire` until the renderer has released the surface.
    public static func makeAndroid(context: VulkanContext, window: UnsafeMutableRawPointer) -> VulkanSurface? {
        guard
            context.surfacesEnabled,
            let createSurface = context.instanceFunctions.vkCreateAndroidSurfaceKHR
        else {
            return nil
        }

        var surfaceDescription = VkAndroidSurfaceCreateInfoKHR()
        surfaceDescription.sType = VK_STRUCTURE_TYPE_ANDROID_SURFACE_CREATE_INFO_KHR
        surfaceDescription.window = OpaquePointer(window)

        var surface: VulkanNullable<VkSurfaceKHR> = VK_NULL_HANDLE
        let result = createSurface(context.instance, &surfaceDescription, nil, &surface)
        guard result == VK_SUCCESS, let surface = nonNull(surface) else {
            return nil
        }

        return VulkanSurface(context: context, surface: surface, window: window)
    }
    #endif

    deinit {
        context.instanceFunctions.vkDestroySurfaceKHR?(context.instance, surface, nil)
    }
}
#endif
