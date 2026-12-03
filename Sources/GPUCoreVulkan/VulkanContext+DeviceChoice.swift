#if os(Android) || os(Linux)
import CVulkan

extension VulkanContext {
    /// The stencil formats tried, in order.
    static let stencilFormats = [VK_FORMAT_S8_UINT, VK_FORMAT_D24_UNORM_S8_UINT, VK_FORMAT_D32_SFLOAT_S8_UINT]

    /// Every physical device of the instance with what it offers.
    ///
    /// A device is rejected when it lacks any of:
    /// - Vulkan 1.1
    /// - a graphics queue
    /// - 4x color and stencil
    /// - a stencil format
    /// - with `surfaces`, the swapchain extension
    static func evaluate(_ instance: Instance, surfaces: Bool) -> [VulkanDeviceCandidate] {
        let functions = instance.functions
        var deviceCount: UInt32 = 0
        guard
            functions.vkEnumeratePhysicalDevices(instance.handle, &deviceCount, nil) == VK_SUCCESS,
            deviceCount > 0
        else {
            return []
        }

        var deviceHandles = [VkPhysicalDevice?](repeating: nil, count: Int(clamping: deviceCount))
        guard
            functions.vkEnumeratePhysicalDevices(instance.handle, &deviceCount, &deviceHandles) == VK_SUCCESS
        else {
            return []
        }

        let physicalDevices = deviceHandles.prefix(Int(clamping: deviceCount)).compactMap { $0 }
        return physicalDevices.map { physicalDevice in
            VulkanDeviceCandidate(
                physicalDevice: physicalDevice,
                report: report(physicalDevice, functions: functions, surfaces: surfaces)
            )
        }
    }

    static func report(
        _ physicalDevice: VkPhysicalDevice,
        functions: VulkanInstanceFunctions,
        surfaces: Bool
    ) -> VulkanDeviceReport {
        var properties = VkPhysicalDeviceProperties()
        functions.vkGetPhysicalDeviceProperties(physicalDevice, &properties)

        let fourSamples = VkSampleCountFlags(VK_SAMPLE_COUNT_4_BIT.rawValue)
        func allowsFourSamples(_ format: VkFormat, usage: VkImageUsageFlags) -> Bool {
            var imageProperties = VkImageFormatProperties()
            let result = functions.vkGetPhysicalDeviceImageFormatProperties(
                physicalDevice,
                format,
                VK_IMAGE_TYPE_2D,
                VK_IMAGE_TILING_OPTIMAL,
                usage,
                0,
                &imageProperties
            )

            return result == VK_SUCCESS && imageProperties.sampleCounts & fourSamples != 0
        }

        let stencilUsage = VkImageUsageFlags(
            VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT.rawValue | VK_IMAGE_USAGE_TRANSIENT_ATTACHMENT_BIT.rawValue
        )

        let attachableStencilFormat = stencilFormats.first(where: { format in
            var formatProperties = VkFormatProperties()
            functions.vkGetPhysicalDeviceFormatProperties(physicalDevice, format, &formatProperties)
            let depthStencilAttachment = VkFormatFeatureFlags(VK_FORMAT_FEATURE_DEPTH_STENCIL_ATTACHMENT_BIT.rawValue)
            let attachable = formatProperties.optimalTilingFeatures & depthStencilAttachment != 0

            return attachable && allowsFourSamples(format, usage: stencilUsage)
        })

        let stencilFormat = attachableStencilFormat ?? VK_FORMAT_UNDEFINED

        let limits = properties.limits
        let colorFramebufferAllowsFourSamples = limits.framebufferColorSampleCounts & fourSamples != 0
        let stencilFramebufferAllowsFourSamples = limits.framebufferStencilSampleCounts & fourSamples != 0
        let framebuffersAllowFourSamples = colorFramebufferAllowsFourSamples && stencilFramebufferAllowsFourSamples

        let colorUsage = VkImageUsageFlags(
            VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT.rawValue | VK_IMAGE_USAGE_TRANSIENT_ATTACHMENT_BIT.rawValue
        )

        let rgbaAllowsFourSamples = allowsFourSamples(VK_FORMAT_R8G8B8A8_UNORM, usage: colorUsage)
        let bgraAllowsFourSamples = allowsFourSamples(VK_FORMAT_B8G8R8A8_UNORM, usage: colorUsage)
        let supportsFourSamples = framebuffersAllowFourSamples && rgbaAllowsFourSamples && bgraAllowsFourSamples

        let graphicsFamily = graphicsQueueFamily(physicalDevice, functions: functions)

        func offersSwapchain() -> Bool {
            deviceExtensionNames(physicalDevice, functions: functions).contains("VK_KHR_swapchain")
        }

        let rejection: String? = if properties.apiVersion < VulkanVersion.make(1, 1, 0) {
            "Vulkan \(VulkanVersion.describe(properties.apiVersion)) (1.1 needed)"
        } else if graphicsFamily == nil {
            "no graphics queue"
        } else if !supportsFourSamples {
            "no 4x MSAA for RGBA8/BGRA8 color or stencil"
        } else if stencilFormat == VK_FORMAT_UNDEFINED {
            "no 4x stencil attachment format"
        } else if surfaces && !offersSwapchain() {
            "no VK_KHR_swapchain"
        } else {
            nil
        }

        return VulkanDeviceReport(
            name: fixedString(properties.deviceName),
            kind: VulkanDeviceReport.Kind(properties.deviceType),
            apiVersion: properties.apiVersion,
            queueFamily: graphicsFamily?.index ?? 0,
            stencilFormat: stencilFormat,
            supportsFourSamples: supportsFourSamples,
            timestampValidBits: graphicsFamily?.timestampValidBits ?? 0,
            timestampPeriod: limits.timestampPeriod,
            rejection: rejection
        )
    }

    /// The first queue family with graphics, and the valid bits of its timestamps.
    static func graphicsQueueFamily(
        _ physicalDevice: VkPhysicalDevice,
        functions: VulkanInstanceFunctions
    ) -> (index: UInt32, timestampValidBits: UInt32)? {
        var familyCount: UInt32 = 0
        functions.vkGetPhysicalDeviceQueueFamilyProperties(physicalDevice, &familyCount, nil)
        let familySlotCount = Int(clamping: familyCount)
        var families = [VkQueueFamilyProperties](repeating: VkQueueFamilyProperties(), count: familySlotCount)
        functions.vkGetPhysicalDeviceQueueFamilyProperties(physicalDevice, &familyCount, &families)

        let graphicsBit = VkQueueFlags(VK_QUEUE_GRAPHICS_BIT.rawValue)
        let reportedFamilies = families.prefix(Int(clamping: familyCount))
        let graphicsFamilyIndex = reportedFamilies.firstIndex(where: {
            $0.queueFlags & graphicsBit != 0 && $0.queueCount > 0
        })

        guard let graphicsFamilyIndex, let queueFamily = UInt32(exactly: graphicsFamilyIndex) else {
            return nil
        }

        return (queueFamily, families[graphicsFamilyIndex].timestampValidBits)
    }

    static func deviceExtensionNames(
        _ physicalDevice: VkPhysicalDevice,
        functions: VulkanInstanceFunctions
    ) -> Set<String> {
        var extensionCount: UInt32 = 0
        guard
            functions.vkEnumerateDeviceExtensionProperties(physicalDevice, nil, &extensionCount, nil) == VK_SUCCESS
        else {
            return []
        }

        let extensionSlotCount = Int(clamping: extensionCount)
        var properties = [VkExtensionProperties](repeating: VkExtensionProperties(), count: extensionSlotCount)
        let result = functions.vkEnumerateDeviceExtensionProperties(physicalDevice, nil, &extensionCount, &properties)
        guard result == VK_SUCCESS else {
            return []
        }

        return Set(properties.prefix(Int(clamping: extensionCount)).map { fixedString($0.extensionName) })
    }

    /// The best usable device whose name contains `nameFilter`, ignoring case.
    ///
    /// Discrete devices are preferred, then integrated, virtual and CPU ones.
    static func choose(_ candidates: [VulkanDeviceCandidate], nameFilter: String?) -> VulkanDeviceCandidate? {
        let lowercasedFilter = nameFilter.flatMap { $0.isEmpty ? nil : $0.lowercased() }
        func matchesFilter(_ candidate: VulkanDeviceCandidate) -> Bool {
            guard let lowercasedFilter else {
                return true
            }

            return candidate.report.name.lowercased().contains(lowercasedFilter)
        }

        return candidates.lazy
            .filter { $0.report.rejection == nil && matchesFilter($0) }
            .min(by: { $0.report.kind < $1.report.kind })
    }
}
#endif
