#if os(Android) || os(Linux)
import CVulkan
#if canImport(Glibc)
import Glibc
#elseif canImport(Android)
import Android
#endif

/// The system Vulkan loader, opened at run time.
///
/// Nothing links libvulkan, so an Android library has no `DT_NEEDED` on it, and a host without a loader runs and skips
/// its Vulkan tests instead of failing to load.
///
/// Every entry point comes from `vkGetInstanceProcAddr` and `vkGetDeviceProcAddr`. `function(_:as:)` here is the one
/// place that turns their untyped pointers into the `PFN_vk*` types.
public final class VulkanLoader {
    #if os(Android)
    public static let defaultLibraryNames = ["libvulkan.so"]
    #else
    public static let defaultLibraryNames = ["libvulkan.so.1", "libvulkan.so"]
    #endif

    private let library: UnsafeMutableRawPointer

    public let vkGetInstanceProcAddr: PFN_vkGetInstanceProcAddr
    public let vkCreateInstance: PFN_vkCreateInstance
    public let vkEnumerateInstanceLayerProperties: PFN_vkEnumerateInstanceLayerProperties
    public let vkEnumerateInstanceExtensionProperties: PFN_vkEnumerateInstanceExtensionProperties
    /// Absent from a Vulkan 1.0 loader.
    public let vkEnumerateInstanceVersion: PFN_vkEnumerateInstanceVersion?

    /// Opens the first library of `libraryNames` that loads.
    ///
    /// Nil when none loads, or when the library lacks the global entry points.
    public init?(libraryNames: [String]) {
        let libraries = libraryNames.lazy.compactMap { dlopen($0, RTLD_NOW | RTLD_LOCAL) }
        guard let library = libraries.first else {
            return nil
        }

        guard let symbol = dlsym(library, "vkGetInstanceProcAddr") else {
            dlclose(library)
            return nil
        }

        let getInstanceProcAddr = unsafeBitCast(symbol, to: PFN_vkGetInstanceProcAddr.self)
        func global<Function>(_ name: StaticString, as type: Function.Type) -> Function? {
            Self.function(getInstanceProcAddr(nil, Self.cString(name)), as: type)
        }

        guard
            let createInstance = global("vkCreateInstance", as: PFN_vkCreateInstance.self),
            let enumerateLayers = global(
                "vkEnumerateInstanceLayerProperties",
                as: PFN_vkEnumerateInstanceLayerProperties.self
            ),
            let enumerateExtensions = global(
                "vkEnumerateInstanceExtensionProperties",
                as: PFN_vkEnumerateInstanceExtensionProperties.self
            )
        else {
            dlclose(library)
            return nil
        }

        self.library = library
        vkGetInstanceProcAddr = getInstanceProcAddr
        vkCreateInstance = createInstance
        vkEnumerateInstanceLayerProperties = enumerateLayers
        vkEnumerateInstanceExtensionProperties = enumerateExtensions
        vkEnumerateInstanceVersion = global("vkEnumerateInstanceVersion", as: PFN_vkEnumerateInstanceVersion.self)
    }

    deinit { dlclose(library) }

    /// The loader's instance version, 1.0 when it predates `vkEnumerateInstanceVersion`.
    public var instanceVersion: UInt32 {
        let baseVersion = VulkanVersion.make(1, 0, 0)
        guard let vkEnumerateInstanceVersion else {
            return baseVersion
        }

        var version = baseVersion
        guard vkEnumerateInstanceVersion(&version) == VK_SUCCESS else {
            return baseVersion
        }

        return version
    }

    /// An instance-level entry point of `instance`; nil when the loader or driver lacks it.
    public func instanceFunction<Function>(
        _ instance: VkInstance?,
        _ name: StaticString,
        as type: Function.Type
    ) -> Function? {
        Self.function(vkGetInstanceProcAddr(instance, Self.cString(name)), as: type)
    }

    /// A device-level entry point through `vkGetDeviceProcAddr`.
    public static func deviceFunction<Function>(
        _ getDeviceProcAddr: PFN_vkGetDeviceProcAddr,
        _ device: VkDevice?,
        _ name: StaticString,
        as type: Function.Type
    ) -> Function? {
        function(getDeviceProcAddr(device, cString(name)), as: type)
    }

    /// `pointer` as the function pointer type `Function` (a `PFN_vk*` type), which must be the entry point's real type.
    ///
    /// Nil when `pointer` is nil, or when `Function` is not the size of a function pointer.
    public static func function<Function>(_ pointer: PFN_vkVoidFunction?, as type: Function.Type) -> Function? {
        guard let pointer, MemoryLayout<Function>.size == MemoryLayout<PFN_vkVoidFunction>.size else {
            return nil
        }

        return unsafeBitCast(pointer, to: type)
    }

    public static func cString(_ name: StaticString) -> UnsafePointer<CChar> {
        UnsafeRawPointer(name.utf8Start).assumingMemoryBound(to: CChar.self)
    }
}

/// `VK_MAKE_API_VERSION` and its parts, which the C macros do not import.
public enum VulkanVersion {
    public static func make(_ major: UInt32, _ minor: UInt32, _ patch: UInt32) -> UInt32 {
        (major << 22) | (minor << 12) | patch
    }

    public static func describe(_ version: UInt32) -> String {
        "\(version >> 22 & 0x7F).\(version >> 12 & 0x3FF).\(version & 0xFFF)"
    }
}
#endif
