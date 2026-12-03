#if os(Android) || os(Linux)
import CVulkan
import GPUCoreVulkan
import Testing
#if canImport(Glibc)
import Glibc
#elseif canImport(Android)
import Android
#endif

/// The Vulkan context on every device the loader offers.
///
/// A host without a Vulkan loader passes without running anything, unless `GPUCORE_VULKAN_EXPECT_DEVICES` names
/// devices that must be usable. `GPUCORE_VULKAN_VALIDATION=1` turns validation on, and every test then requires zero
/// messages.
@Suite(.serialized) struct VulkanContextTests {
    static func environment(_ name: String) -> String? { getenv(name).map { String(cString: $0) } }

    /// The comma-separated device names in `GPUCORE_VULKAN_EXPECT_DEVICES`, which must be usable.
    static var expectedDevices: [Substring] {
        (environment("GPUCORE_VULKAN_EXPECT_DEVICES") ?? "").split(separator: ",")
    }

    @Test func aContextOpensOnEveryUsableDeviceWithoutValidationMessages() throws {
        let reportLog = VulkanValidationLog()
        let reports: [VulkanDeviceReport]
        do {
            let options = VulkanContext.Options.fromEnvironment(surfaces: false)
            reports = try VulkanContext.deviceReports(options: options, validationLog: reportLog)
        } catch .noLoader {
            #expect(Self.expectedDevices.isEmpty, "no Vulkan loader on this host")
            return
        }

        for report in reports {
            print("vulkan device: \(report)")
        }

        #expect(reportLog.messageCount == 0, "device reports: \(reportLog.messages)")

        let usable = reports.filter { $0.rejection == nil }
        for expected in Self.expectedDevices {
            #expect(usable.contains { $0.name.lowercased().contains(expected.lowercased()) }, "no usable \(expected)")
        }

        for report in usable {
            var options = VulkanContext.Options.fromEnvironment(surfaces: false)
            options.deviceNameFilter = report.name

            let log = try Self.openAndExercise(options: options)
            #expect(log.messageCount == 0, "\(report.name): \(log.messages)")
        }
    }

    /// Opens a context, checks what it chose, and makes, binds and frees a device-local buffer.
    static func openAndExercise(options: VulkanContext.Options) throws -> VulkanValidationLog {
        let context = try VulkanContext(options: options)
        let report = context.deviceReport
        print("vulkan context: \(report), validation \(context.validationEnabled)")
        #expect(report.supportsFourSamples)
        #expect(context.stencilFormat != VK_FORMAT_UNDEFINED)

        if options.validation {
            #expect(context.validationEnabled, "VK_LAYER_KHRONOS_validation did not enumerate (VK_LAYER_PATH?)")
            #expect(context.synchronizationValidationEnabled)
        }

        var bufferInfo = VkBufferCreateInfo()
        bufferInfo.sType = VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO
        bufferInfo.size = 65536
        bufferInfo.usage = VkBufferUsageFlags(
            VK_BUFFER_USAGE_VERTEX_BUFFER_BIT.rawValue | VK_BUFFER_USAGE_TRANSFER_DST_BIT.rawValue
        )

        var buffer: VulkanNullable<VkBuffer> = VK_NULL_HANDLE
        #expect(context.functions.vkCreateBuffer(context.device, &bufferInfo, nil, &buffer) == VK_SUCCESS)
        let createdBuffer = try #require(nonNull(buffer))

        var requirements = VkMemoryRequirements()
        context.functions.vkGetBufferMemoryRequirements(context.device, createdBuffer, &requirements)
        let allocation = context.memory.allocate(
            requirements,
            for: .geometry,
            device: context.device,
            functions: context.functions
        )

        let memory = try #require(allocation)
        #expect(context.functions.vkBindBufferMemory(context.device, createdBuffer, memory.memory, 0) == VK_SUCCESS)

        context.functions.vkDestroyBuffer(context.device, createdBuffer, nil)
        VulkanMemory.free(memory, device: context.device, functions: context.functions)
        #expect(context.withQueue { context.functions.vkQueueWaitIdle($0) } == VK_SUCCESS)
        return context.validationLog
    }

    /// With validation on, an invalid call is counted, so the zero counts above mean something.
    @Test func theMessengerCountsValidationErrors() throws {
        if Self.environment("GPUCORE_VULKAN_VALIDATION") != "1" {
            return
        }

        let context: VulkanContext
        do {
            context = try VulkanContext(options: .fromEnvironment(surfaces: false))
        } catch .noLoader {
            return
        }

        var bufferInfo = VkBufferCreateInfo()
        bufferInfo.sType = VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO
        // A size of 0 breaks VUID-VkBufferCreateInfo-size-00912.
        bufferInfo.size = 0
        bufferInfo.usage = VkBufferUsageFlags(VK_BUFFER_USAGE_VERTEX_BUFFER_BIT.rawValue)

        var buffer: VulkanNullable<VkBuffer> = VK_NULL_HANDLE
        let result = context.functions.vkCreateBuffer(context.device, &bufferInfo, nil, &buffer)
        if result == VK_SUCCESS, let createdBuffer = nonNull(buffer) {
            context.functions.vkDestroyBuffer(context.device, createdBuffer, nil)
        }

        #expect(context.validationLog.errorCount > 0)
    }

    @Test func withoutALoaderTheContextSaysSo() {
        var options = VulkanContext.Options.fromEnvironment(surfaces: false)
        options.loaderLibraryNames = ["libgpucore-no-such-vulkan.so"]

        do {
            _ = try VulkanContext(options: options)
            Issue.record("a context opened without a loader")
        } catch {
            guard case .noLoader = error else {
                Issue.record("expected noLoader, got \(error)")
                return
            }
        }
    }

    @Test func theMemoryPickerHonorsAllowedTypesAndPrefersPreferredFlags() {
        let deviceLocal = VkMemoryPropertyFlags(VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT.rawValue)
        let lazilyAllocated = VkMemoryPropertyFlags(VK_MEMORY_PROPERTY_LAZILY_ALLOCATED_BIT.rawValue)
        let hostVisible = VkMemoryPropertyFlags(VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT.rawValue)
        let hostCoherent = VkMemoryPropertyFlags(VK_MEMORY_PROPERTY_HOST_COHERENT_BIT.rawValue)
        let memory = VulkanMemory(types: [
            VulkanMemory.MemoryType(index: 0, flags: deviceLocal),
            VulkanMemory.MemoryType(index: 1, flags: hostVisible | hostCoherent),
            VulkanMemory.MemoryType(index: 2, flags: deviceLocal | lazilyAllocated),
        ])

        func pick(_ allowedTypeBits: UInt32, for use: VulkanMemory.Use) -> UInt32? {
            memory.pick(allowedTypeBits: allowedTypeBits, required: use.required, preferred: use.preferred)?.index
        }

        #expect(pick(0b111, for: .transientAttachment) == 2)
        #expect(pick(0b011, for: .transientAttachment) == 0)
        #expect(pick(0b111, for: .staging) == 1)
        #expect(pick(0b101, for: .staging) == nil)
    }
}
#endif
