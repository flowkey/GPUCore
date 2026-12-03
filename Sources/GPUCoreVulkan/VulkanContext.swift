#if os(Android) || os(Linux)
import CVulkan

/// One Vulkan instance, physical device, device and queue, which the host owns and every renderer on it shares.
///
/// A device is chosen only when it has:
/// - Vulkan 1.1, where the negative-viewport flip is core
/// - 4x MSAA color and stencil
/// - a stencil format
///
/// With no such device there is no context.
///
/// The class is `@unchecked Sendable` because every stored property is set once in `init`. The queue is used only
/// inside `withQueue`, which holds `queueLock`. The Vulkan objects here need external synchronization only for their
/// destruction in `deinit`.
public final class VulkanContext: @unchecked Sendable {
    public let loader: VulkanLoader
    public let instance: VkInstance
    public let instanceFunctions: VulkanInstanceFunctions
    public let physicalDevice: VkPhysicalDevice

    public let device: VkDevice
    public let functions: VulkanFunctions
    public let queue: VkQueue
    public let queueFamily: UInt32
    public let pipelineCache: VkPipelineCache

    public let memory: VulkanMemory
    /// `S8_UINT`, or the depth-stencil fallback `D24_UNORM_S8_UINT` or `D32_SFLOAT_S8_UINT`, whose depth is never used.
    public let stencilFormat: VkFormat
    /// The aspect of stencil image views, with depth for the depth-stencil fallbacks.
    public let stencilAspect: VkImageAspectFlags
    /// Imports Android hardware buffers as sampled images with YCbCr conversion, or nil where the device cannot.
    public let hardwareBuffers: VulkanHardwareBufferFunctions?

    /// The chosen device as `deviceReports` reports it.
    public let deviceReport: VulkanDeviceReport
    /// Whether the swapchain extension and the platform's surface extension are enabled.
    public let surfacesEnabled: Bool
    /// Whether `VK_LAYER_KHRONOS_validation` is on.
    public let validationEnabled: Bool
    /// Whether the validation layer also validates synchronization.
    public let synchronizationValidationEnabled: Bool
    public let validationLog: VulkanValidationLog

    let messenger: VkDebugUtilsMessengerEXT?
    let queueLock = MutexGuarded(())

    public convenience init(options: Options) throws(VulkanContextError) {
        try self.init(options: options, replacingFunctions: { _ in })
    }

    /// A context whose device functions `replacingFunctions` may replace.
    ///
    /// Production code makes contexts with `init(options:)`, which replaces nothing. Only tests replace functions, to
    /// inject a driver's failures or see what the device records.
    init(
        options: Options,
        replacingFunctions: (inout VulkanFunctions) -> Void
    ) throws(VulkanContextError) {
        guard let loader = VulkanLoader(libraryNames: options.loaderLibraryNames) else {
            throw .noLoader
        }

        guard loader.instanceVersion >= VulkanVersion.make(1, 1, 0) else {
            throw .loaderBelowVulkan11
        }

        let validationLog = VulkanValidationLog()
        let instance = try Self.makeInstance(loader: loader, options: options, log: validationLog)
        var cleanup = InstanceCleanup(instance)
        defer { cleanup.run() }

        let candidates = Self.evaluate(instance, surfaces: options.surfaces)
        guard let candidate = Self.choose(candidates, nameFilter: options.deviceNameFilter) else {
            throw .noSuitableDevice(candidates.map { $0.report })
        }

        let device = try Self.openDevice(instance, candidate: candidate, surfaces: options.surfaces)
        cleanup.instance = nil

        self.loader = loader
        self.instance = instance.handle
        instanceFunctions = instance.functions
        messenger = instance.messenger

        surfacesEnabled = options.surfaces
        validationEnabled = instance.validation
        synchronizationValidationEnabled = instance.synchronizationValidation
        self.validationLog = validationLog

        physicalDevice = candidate.physicalDevice
        deviceReport = candidate.report
        self.device = device.handle

        var functions = device.functions
        replacingFunctions(&functions)
        self.functions = functions

        queue = device.queue
        queueFamily = candidate.report.queueFamily
        pipelineCache = device.pipelineCache
        hardwareBuffers = device.hardwareBuffers

        let stencilBit = VK_IMAGE_ASPECT_STENCIL_BIT.rawValue
        let depthBit = VK_IMAGE_ASPECT_DEPTH_BIT.rawValue
        let aspectBits = candidate.report.stencilFormat == VK_FORMAT_S8_UINT ? stencilBit : depthBit | stencilBit
        stencilFormat = candidate.report.stencilFormat
        stencilAspect = VkImageAspectFlags(aspectBits)

        var memoryProperties = VkPhysicalDeviceMemoryProperties()
        instance.functions.vkGetPhysicalDeviceMemoryProperties(candidate.physicalDevice, &memoryProperties)
        memory = VulkanMemory(memoryProperties)
    }

    deinit {
        _ = withQueue { _ in functions.vkDeviceWaitIdle(device) }
        functions.vkDestroyPipelineCache(device, pipelineCache, nil)
        functions.vkDestroyDevice(device, nil)
        if let messenger { instanceFunctions.vkDestroyDebugUtilsMessengerEXT?(instance, messenger, nil) }
        instanceFunctions.vkDestroyInstance(instance, nil)
    }

    /// Runs `body` with the queue while holding the queue lock.
    ///
    /// Every `vkQueueSubmit`, `vkQueuePresentKHR` and `vkQueueWaitIdle` on this context goes through here, so renderers
    /// on several threads can share it.
    public func withQueue(_ body: (VkQueue) -> VkResult) -> VkResult {
        queueLock.withLock { _ in body(queue) }
    }
}

/// Why no context could be made.
public enum VulkanContextError: Error {
    /// No Vulkan loader library on this system.
    case noLoader
    /// The loader supports only Vulkan 1.0.
    case loaderBelowVulkan11

    case instanceFailed(VkResult)
    case missingFunction(StaticString)
    /// A requested surface instance extension is not available.
    case missingInstanceExtension(StaticString)

    /// Every device was rejected or filtered out, and each report says why.
    case noSuitableDevice([VulkanDeviceReport])
    case deviceFailed(VkResult)
}
#endif
