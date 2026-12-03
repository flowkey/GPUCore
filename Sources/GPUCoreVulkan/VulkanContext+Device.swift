#if os(Android) || os(Linux)
import CVulkan

extension VulkanContext {
    struct Device {
        var handle: VkDevice
        var functions: VulkanFunctions
        var queue: VkQueue
        var pipelineCache: VkPipelineCache
        var hardwareBuffers: VulkanHardwareBufferFunctions?
    }

    /// Every physical device the loader finds, with what it offers a renderer and why it would be rejected.
    ///
    /// The devices come from a short-lived instance made with `options`. With validation on, that instance's messages
    /// go to `validationLog`.
    public static func deviceReports(
        options: Options,
        validationLog: VulkanValidationLog
    ) throws(VulkanContextError) -> [VulkanDeviceReport] {
        guard let loader = VulkanLoader(libraryNames: options.loaderLibraryNames) else {
            throw .noLoader
        }

        guard loader.instanceVersion >= VulkanVersion.make(1, 1, 0) else {
            throw .loaderBelowVulkan11
        }

        let instance = try makeInstance(loader: loader, options: options, log: validationLog)
        var cleanup = InstanceCleanup(instance)
        defer { cleanup.run() }

        return evaluate(instance, surfaces: options.surfaces).map { $0.report }
    }

    /// One graphics queue, `VK_KHR_swapchain` with surfaces, and on Android the import of hardware buffers.
    ///
    /// Hardware buffers hold decoded video. Their import, with sampler YCbCr conversion, is enabled when the device has
    /// both.
    static func openDevice(
        _ instance: Instance,
        candidate: VulkanDeviceCandidate,
        surfaces: Bool
    ) throws(VulkanContextError) -> Device {
        #if os(Android)
        let hardwareBuffersAvailable = supportsHardwareBuffers(
            instance,
            physicalDevice: candidate.physicalDevice
        )

        let hardwareBufferExtensions: [StaticString] = if hardwareBuffersAvailable {
            ["VK_ANDROID_external_memory_android_hardware_buffer", "VK_EXT_queue_family_foreign"]
        } else {
            []
        }

        let ycbcrConversion = VkBool32(hardwareBuffersAvailable ? VK_TRUE : VK_FALSE)
        #else
        let hardwareBuffersAvailable = false
        let hardwareBufferExtensions: [StaticString] = []
        let ycbcrConversion = VkBool32(VK_FALSE)
        #endif

        let swapchainExtensions: [StaticString] = surfaces ? ["VK_KHR_swapchain"] : []
        let extensions = swapchainExtensions + hardwareBufferExtensions
        let extensionPointers: [UnsafePointer<CChar>?] = extensions.map { VulkanLoader.cString($0) }

        let ycbcrFeatures = VkPhysicalDeviceSamplerYcbcrConversionFeatures(
            sType: VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SAMPLER_YCBCR_CONVERSION_FEATURES,
            pNext: nil,
            samplerYcbcrConversion: ycbcrConversion
        )

        let priorities: [Float] = [1]
        var device: VkDevice?
        // Array.span needs macOS 26 and GPUCore deploys to macOS 13, so the arrays go with their counts.
        let result = CVulkanCreateDevice(
            instance.functions.vkCreateDevice,
            candidate.physicalDevice,
            candidate.report.queueFamily,
            UInt32(clamping: priorities.count),
            priorities,
            UInt32(clamping: extensionPointers.count),
            extensionPointers,
            hardwareBuffersAvailable,
            ycbcrFeatures,
            &device
        )

        guard result == VK_SUCCESS, let device else {
            throw .deviceFailed(result)
        }

        let getDeviceProcAddr = instance.functions.vkGetDeviceProcAddr
        let functions: VulkanFunctions
        do {
            functions = try VulkanFunctions(getDeviceProcAddr: getDeviceProcAddr, device: device)
        } catch {
            let destroyDevice = VulkanLoader.deviceFunction(
                getDeviceProcAddr,
                device,
                "vkDestroyDevice",
                as: PFN_vkDestroyDevice.self
            )

            destroyDevice?(device, nil)
            throw .missingFunction(error.name)
        }

        var queue: VkQueue?
        functions.vkGetDeviceQueue(device, candidate.report.queueFamily, 0, &queue)

        var pipelineCacheDescription = VkPipelineCacheCreateInfo()
        pipelineCacheDescription.sType = VK_STRUCTURE_TYPE_PIPELINE_CACHE_CREATE_INFO

        var pipelineCache: VulkanNullable<VkPipelineCache> = VK_NULL_HANDLE
        let cacheResult = functions.vkCreatePipelineCache(device, &pipelineCacheDescription, nil, &pipelineCache)
        guard let queue, cacheResult == VK_SUCCESS, let pipelineCache = nonNull(pipelineCache) else {
            functions.vkDestroyDevice(device, nil)
            throw .deviceFailed(cacheResult == VK_SUCCESS ? VK_ERROR_INITIALIZATION_FAILED : cacheResult)
        }

        let hardwareBuffers: VulkanHardwareBufferFunctions? = if hardwareBuffersAvailable {
            VulkanHardwareBufferFunctions(getDeviceProcAddr: getDeviceProcAddr, device: device)
        } else {
            nil
        }

        return Device(
            handle: device,
            functions: functions,
            queue: queue,
            pipelineCache: pipelineCache,
            hardwareBuffers: hardwareBuffers
        )
    }

    #if os(Android)
    /// Whether the device has the hardware-buffer extensions and the sampler YCbCr conversion feature.
    private static func supportsHardwareBuffers(_ instance: Instance, physicalDevice: VkPhysicalDevice) -> Bool {
        let availableExtensions = deviceExtensionNames(physicalDevice, functions: instance.functions)
        guard
            availableExtensions.contains("VK_ANDROID_external_memory_android_hardware_buffer"),
            availableExtensions.contains("VK_EXT_queue_family_foreign"),
            let getFeatures = instance.functions.vkGetPhysicalDeviceFeatures2
        else {
            return false
        }

        var ycbcrFeatures = VkPhysicalDeviceSamplerYcbcrConversionFeatures()
        CVulkanGetSamplerYcbcrConversionFeatures(getFeatures, physicalDevice, &ycbcrFeatures)
        return ycbcrFeatures.samplerYcbcrConversion == VkBool32(VK_TRUE)
    }
    #endif
}
#endif
