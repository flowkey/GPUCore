#if os(Android) || os(Linux)
#if canImport(Glibc)
import Glibc
#elseif canImport(Android)
import Android
#endif

extension VulkanContext {
    /// What a context enables, and which device and loader it may take.
    public struct Options: Sendable {
        /// Enables `VK_KHR_surface`, the platform's surface extension and `VK_KHR_swapchain`.
        ///
        /// The platform's surface extension is `VK_KHR_android_surface` on Android and `VK_EXT_headless_surface`
        /// elsewhere. Offscreen-only hosts leave it off.
        public var surfaces: Bool

        /// Turns on `VK_LAYER_KHRONOS_validation` when it is installed.
        public var validation: Bool
        /// Synchronization validation, when validation is on.
        public var synchronizationValidation: Bool
        /// Only devices whose name contains this, ignoring case.
        public var deviceNameFilter: String?
        /// The loader libraries tried in order.
        public var loaderLibraryNames: [String]

        public init(
            surfaces: Bool,
            validation: Bool,
            synchronizationValidation: Bool,
            deviceNameFilter: String?,
            loaderLibraryNames: [String]
        ) {
            self.surfaces = surfaces
            self.validation = validation
            self.synchronizationValidation = synchronizationValidation
            self.deviceNameFilter = deviceNameFilter
            self.loaderLibraryNames = loaderLibraryNames
        }

        /// The options the environment asks for, with `surfaces` as given.
        ///
        /// - `GPUCORE_VULKAN_VALIDATION=1` turns validation on.
        /// - `GPUCORE_VULKAN_SYNCHRONIZATION_VALIDATION=0` turns synchronization validation off.
        /// - `GPUCORE_VULKAN_DEVICE` filters devices by name.
        /// - `GPUCORE_VULKAN_LOADER` names the loader library, instead of the platform's.
        public static func fromEnvironment(surfaces: Bool) -> Options {
            let loaderLibraryNames = environment(.loaderLibrary).map { [$0] } ?? VulkanLoader.defaultLibraryNames
            return Options(
                surfaces: surfaces,
                validation: environment(.validation) == "1",
                synchronizationValidation: environment(.synchronizationValidation) != "0",
                deviceNameFilter: environment(.deviceNameFilter),
                loaderLibraryNames: loaderLibraryNames
            )
        }

        static func environment(_ variable: EnvironmentVariable) -> String? {
            getenv(variable.rawValue).map { String(cString: $0) }
        }
    }

    /// The environment variables `Options.fromEnvironment` reads.
    enum EnvironmentVariable: String {
        case validation = "GPUCORE_VULKAN_VALIDATION"
        case synchronizationValidation = "GPUCORE_VULKAN_SYNCHRONIZATION_VALIDATION"
        case deviceNameFilter = "GPUCORE_VULKAN_DEVICE"
        case loaderLibrary = "GPUCORE_VULKAN_LOADER"
    }
}
#endif
