#if os(Android) || os(Linux)
import CVulkan

/// The instance-level entry points the context and the backend use, looked up once per instance.
///
/// Extension entry points are nil when their extension is not enabled.
public struct VulkanInstanceFunctions {
    public let vkDestroyInstance: PFN_vkDestroyInstance
    public let vkEnumeratePhysicalDevices: PFN_vkEnumeratePhysicalDevices
    public let vkEnumerateDeviceExtensionProperties: PFN_vkEnumerateDeviceExtensionProperties
    public let vkCreateDevice: PFN_vkCreateDevice
    public let vkGetDeviceProcAddr: PFN_vkGetDeviceProcAddr

    public let vkGetPhysicalDeviceProperties: PFN_vkGetPhysicalDeviceProperties
    public let vkGetPhysicalDeviceFeatures2: PFN_vkGetPhysicalDeviceFeatures2?
    public let vkGetPhysicalDeviceQueueFamilyProperties: PFN_vkGetPhysicalDeviceQueueFamilyProperties
    public let vkGetPhysicalDeviceMemoryProperties: PFN_vkGetPhysicalDeviceMemoryProperties

    public let vkGetPhysicalDeviceFormatProperties: PFN_vkGetPhysicalDeviceFormatProperties
    public let vkGetPhysicalDeviceImageFormatProperties: PFN_vkGetPhysicalDeviceImageFormatProperties

    // VK_EXT_debug_utils
    public let vkCreateDebugUtilsMessengerEXT: PFN_vkCreateDebugUtilsMessengerEXT?
    public let vkDestroyDebugUtilsMessengerEXT: PFN_vkDestroyDebugUtilsMessengerEXT?

    // VK_KHR_surface
    public let vkDestroySurfaceKHR: PFN_vkDestroySurfaceKHR?
    public let vkGetPhysicalDeviceSurfaceSupportKHR: PFN_vkGetPhysicalDeviceSurfaceSupportKHR?
    public let vkGetPhysicalDeviceSurfaceCapabilitiesKHR: PFN_vkGetPhysicalDeviceSurfaceCapabilitiesKHR?
    public let vkGetPhysicalDeviceSurfaceFormatsKHR: PFN_vkGetPhysicalDeviceSurfaceFormatsKHR?
    public let vkGetPhysicalDeviceSurfacePresentModesKHR: PFN_vkGetPhysicalDeviceSurfacePresentModesKHR?

    // VK_EXT_headless_surface
    public let vkCreateHeadlessSurfaceEXT: PFN_vkCreateHeadlessSurfaceEXT?

    #if os(Android)
    // VK_KHR_android_surface
    public let vkCreateAndroidSurfaceKHR: PFN_vkCreateAndroidSurfaceKHR?
    #endif

    init(loader: VulkanLoader, instance: VkInstance) throws(VulkanMissingFunction) {
        func optional<Function>(_ name: StaticString) -> Function? {
            loader.instanceFunction(instance, name, as: Function.self)
        }

        func required<Function>(_ name: StaticString) throws(VulkanMissingFunction) -> Function {
            guard let function: Function = optional(name) else {
                throw VulkanMissingFunction(name: name)
            }

            return function
        }

        vkDestroyInstance = try required("vkDestroyInstance")
        vkEnumeratePhysicalDevices = try required("vkEnumeratePhysicalDevices")
        vkEnumerateDeviceExtensionProperties = try required("vkEnumerateDeviceExtensionProperties")
        vkCreateDevice = try required("vkCreateDevice")
        vkGetDeviceProcAddr = try required("vkGetDeviceProcAddr")

        vkGetPhysicalDeviceProperties = try required("vkGetPhysicalDeviceProperties")
        vkGetPhysicalDeviceFeatures2 = optional("vkGetPhysicalDeviceFeatures2")
        vkGetPhysicalDeviceQueueFamilyProperties = try required("vkGetPhysicalDeviceQueueFamilyProperties")
        vkGetPhysicalDeviceMemoryProperties = try required("vkGetPhysicalDeviceMemoryProperties")

        vkGetPhysicalDeviceFormatProperties = try required("vkGetPhysicalDeviceFormatProperties")
        vkGetPhysicalDeviceImageFormatProperties = try required("vkGetPhysicalDeviceImageFormatProperties")

        vkCreateDebugUtilsMessengerEXT = optional("vkCreateDebugUtilsMessengerEXT")
        vkDestroyDebugUtilsMessengerEXT = optional("vkDestroyDebugUtilsMessengerEXT")

        vkDestroySurfaceKHR = optional("vkDestroySurfaceKHR")
        vkGetPhysicalDeviceSurfaceSupportKHR = optional("vkGetPhysicalDeviceSurfaceSupportKHR")
        vkGetPhysicalDeviceSurfaceCapabilitiesKHR = optional("vkGetPhysicalDeviceSurfaceCapabilitiesKHR")
        vkGetPhysicalDeviceSurfaceFormatsKHR = optional("vkGetPhysicalDeviceSurfaceFormatsKHR")
        vkGetPhysicalDeviceSurfacePresentModesKHR = optional("vkGetPhysicalDeviceSurfacePresentModesKHR")

        vkCreateHeadlessSurfaceEXT = optional("vkCreateHeadlessSurfaceEXT")
        #if os(Android)
        vkCreateAndroidSurfaceKHR = optional("vkCreateAndroidSurfaceKHR")
        #endif
    }
}

/// A core entry point the loader or driver does not provide.
public struct VulkanMissingFunction: Error {
    public let name: StaticString
}
#endif
