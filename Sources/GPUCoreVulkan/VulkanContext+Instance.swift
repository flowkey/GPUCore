#if os(Android) || os(Linux)
import CVulkan

extension VulkanContext {
    static let validationLayerName: StaticString = "VK_LAYER_KHRONOS_validation"

    /// An instance with its functions and debug messenger, before a device is chosen.
    ///
    /// It holds the log the messenger reports to, which must outlive the instance. The messenger's user data is an
    /// unretained pointer to it.
    struct Instance {
        var handle: VkInstance
        var log: VulkanValidationLog
        var functions: VulkanInstanceFunctions
        var messenger: VkDebugUtilsMessengerEXT?

        var validation: Bool
        var synchronizationValidation: Bool
    }

    /// Destroys an instance when the context's `init` throws after making it.
    struct InstanceCleanup {
        var instance: Instance?

        init(_ instance: Instance) {
            self.instance = instance
        }

        mutating func run() {
            guard let instance else {
                return
            }

            if let messenger = instance.messenger {
                instance.functions.vkDestroyDebugUtilsMessengerEXT?(instance.handle, messenger, nil)
            }

            instance.functions.vkDestroyInstance(instance.handle, nil)
            self.instance = nil
        }
    }

    /// Creates a Vulkan 1.1 instance with the extensions and validation `options` ask for.
    ///
    /// The surface extensions are enabled when asked for, and their absence throws. The validation layer, its
    /// messenger and synchronization validation are enabled when asked for and installed.
    static func makeInstance(
        loader: VulkanLoader,
        options: Options,
        log: VulkanValidationLog
    ) throws(VulkanContextError) -> Instance {
        let layers = instanceLayerNames(loader)
        let validation = options.validation && layers.contains(String(describing: validationLayerName))
        let validationLayerExtensions = validation ? instanceExtensionNames(loader, layer: validationLayerName) : []
        let availableExtensions = instanceExtensionNames(loader, layer: nil).union(validationLayerExtensions)

        #if os(Android)
        let platformSurface: StaticString = "VK_KHR_android_surface"
        #else
        let platformSurface: StaticString = "VK_EXT_headless_surface"
        #endif

        let surfaceExtensions: [StaticString] = options.surfaces ? ["VK_KHR_surface", platformSurface] : []
        for name in surfaceExtensions where !availableExtensions.contains(String(describing: name)) {
            throw .missingInstanceExtension(name)
        }

        let enablesDebugUtils = availableExtensions.contains("VK_EXT_debug_utils")
        let enablesLayerSettings = validation && availableExtensions.contains("VK_EXT_layer_settings")
        let optionalExtensions: [(name: StaticString, isEnabled: Bool)] = [
            ("VK_EXT_debug_utils", enablesDebugUtils),
            ("VK_EXT_layer_settings", enablesLayerSettings),
        ]

        let extensions = surfaceExtensions + optionalExtensions.filter { $0.isEnabled }.map { $0.name }

        var application = VkApplicationInfo()
        application.sType = VK_STRUCTURE_TYPE_APPLICATION_INFO
        application.apiVersion = VulkanVersion.make(1, 1, 0)

        let layerPointers: [UnsafePointer<CChar>?] = validation ? [VulkanLoader.cString(validationLayerName)] : []
        let extensionPointers: [UnsafePointer<CChar>?] = extensions.map { VulkanLoader.cString($0) }

        var messengerDescription = log.messengerDescription()
        let synchronizationValidation = validation && options.synchronizationValidation && enablesLayerSettings
        let synchronizationValidationLayer = synchronizationValidation ? VulkanLoader.cString(validationLayerName) : nil

        var instance: VkInstance?
        // Array.span needs macOS 26 and GPUCore deploys to macOS 13, so the arrays go with their counts.
        let result = CVulkanCreateInstance(
            loader.vkCreateInstance,
            application,
            UInt32(clamping: layerPointers.count),
            layerPointers,
            UInt32(clamping: extensionPointers.count),
            extensionPointers,
            enablesDebugUtils,
            messengerDescription,
            synchronizationValidationLayer,
            &instance
        )

        guard result == VK_SUCCESS, let instance else {
            throw .instanceFailed(result)
        }

        let functions: VulkanInstanceFunctions
        do {
            functions = try VulkanInstanceFunctions(loader: loader, instance: instance)
        } catch {
            withExtendedLifetime(log) {
                loader.instanceFunction(instance, "vkDestroyInstance", as: PFN_vkDestroyInstance.self)?(instance, nil)
            }

            throw .missingFunction(error.name)
        }

        let messenger: VkDebugUtilsMessengerEXT? = if enablesDebugUtils {
            makeMessenger(functions: functions, instance: instance, description: &messengerDescription)
        } else {
            nil
        }

        return Instance(
            handle: instance,
            log: log,
            functions: functions,
            messenger: messenger,
            validation: validation,
            synchronizationValidation: synchronizationValidation
        )
    }

    /// The debug messenger of `instance`, or nil when the instance lacks `vkCreateDebugUtilsMessengerEXT` or it fails.
    private static func makeMessenger(
        functions: VulkanInstanceFunctions,
        instance: VkInstance,
        description: inout VkDebugUtilsMessengerCreateInfoEXT
    ) -> VkDebugUtilsMessengerEXT? {
        guard let createMessenger = functions.vkCreateDebugUtilsMessengerEXT else {
            return nil
        }

        var messenger: VulkanNullable<VkDebugUtilsMessengerEXT> = VK_NULL_HANDLE
        guard createMessenger(instance, &description, nil, &messenger) == VK_SUCCESS else {
            return nil
        }

        return nonNull(messenger)
    }

    static func instanceLayerNames(_ loader: VulkanLoader) -> Set<String> {
        var layerCount: UInt32 = 0
        guard loader.vkEnumerateInstanceLayerProperties(&layerCount, nil) == VK_SUCCESS, layerCount > 0 else {
            return []
        }

        var properties = [VkLayerProperties](repeating: VkLayerProperties(), count: Int(clamping: layerCount))
        guard loader.vkEnumerateInstanceLayerProperties(&layerCount, &properties) == VK_SUCCESS else {
            return []
        }

        return Set(properties.prefix(Int(clamping: layerCount)).map { fixedString($0.layerName) })
    }

    static func instanceExtensionNames(_ loader: VulkanLoader, layer: StaticString?) -> Set<String> {
        let layerName = layer.map { VulkanLoader.cString($0) }

        var extensionCount: UInt32 = 0
        guard
            loader.vkEnumerateInstanceExtensionProperties(layerName, &extensionCount, nil) == VK_SUCCESS,
            extensionCount > 0
        else {
            return []
        }

        let extensionSlotCount = Int(clamping: extensionCount)
        var properties = [VkExtensionProperties](repeating: VkExtensionProperties(), count: extensionSlotCount)
        guard
            loader.vkEnumerateInstanceExtensionProperties(layerName, &extensionCount, &properties) == VK_SUCCESS
        else {
            return []
        }

        return Set(properties.prefix(Int(clamping: extensionCount)).map { fixedString($0.extensionName) })
    }

    /// A NUL-terminated name in one of Vulkan's fixed-size `char` arrays.
    static func fixedString<Characters>(_ characters: Characters) -> String {
        withUnsafeBytes(of: characters) { bytes in
            String(decoding: bytes.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
    }
}
#endif
