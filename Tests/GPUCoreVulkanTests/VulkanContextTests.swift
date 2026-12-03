#if os(Android) || os(Linux)
import CVulkan
@testable import GPUCoreVulkan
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
    /// The environment variables only the tests read.
    enum TestEnvironmentVariable: String {
        case expectedDevices = "GPUCORE_VULKAN_EXPECT_DEVICES"
        /// The address of an on-screen `ANativeWindow`, which a test app passes.
        case window = "GPUCORE_VULKAN_TEST_WINDOW"
    }

    /// The comma-separated device names in `GPUCORE_VULKAN_EXPECT_DEVICES`, which must be usable.
    static var expectedDevices: [Substring] {
        let names = getenv(TestEnvironmentVariable.expectedDevices.rawValue).map { String(cString: $0) }
        return (names ?? "").split(separator: ",")
    }

    @Test func aContextOpensOnEveryUsableDeviceWithoutValidationMessages() throws {
        let reportLog = VulkanValidationLog()
        let reports: [VulkanDeviceReport]
        do {
            let options = VulkanContext.Options.fromEnvironment(surfaces: false)
            reports = try VulkanContext.deviceReports(options: options, validationLog: reportLog)
        } catch .noLoader {
            #expect(Self.expectedDevices.isEmpty, "no Vulkan loader on this host")
            try Test.cancel("no Vulkan loader on this host")
        }

        for report in reports {
            print("vulkan device: \(report)")
        }

        #expect(reportLog.messageCount == 0, "device reports: \(reportLog.messages)")

        let usable = reports.filter { $0.rejection == nil }
        for expected in Self.expectedDevices {
            let expectedName = expected.lowercased()
            #expect(usable.contains(where: { $0.name.lowercased().contains(expectedName) }), "no usable \(expected)")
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

        var bufferDescription = VkBufferCreateInfo()
        bufferDescription.sType = VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO
        bufferDescription.size = 65536
        bufferDescription.usage = VkBufferUsageFlags(
            VK_BUFFER_USAGE_VERTEX_BUFFER_BIT.rawValue | VK_BUFFER_USAGE_TRANSFER_DST_BIT.rawValue
        )

        var nullableBuffer: VulkanNullable<VkBuffer> = VK_NULL_HANDLE
        let createResult = context.functions.vkCreateBuffer(context.device, &bufferDescription, nil, &nullableBuffer)
        #expect(createResult == VK_SUCCESS)
        let buffer = try #require(nonNull(nullableBuffer))

        var requirements = VkMemoryRequirements()
        context.functions.vkGetBufferMemoryRequirements(context.device, buffer, &requirements)
        let allocation = try #require(
            context.memory.allocate(requirements, for: .geometry, device: context.device, functions: context.functions)
        )

        #expect(context.functions.vkBindBufferMemory(context.device, buffer, allocation.memory, 0) == VK_SUCCESS)

        context.functions.vkDestroyBuffer(context.device, buffer, nil)
        VulkanMemory.free(allocation, device: context.device, functions: context.functions)
        #expect(context.withQueue { context.functions.vkQueueWaitIdle($0) } == VK_SUCCESS)
        return context.validationLog
    }

    /// With validation on, an invalid call is counted, so the zero counts above mean something.
    @Test func theMessengerCountsValidationErrors() throws {
        if VulkanContext.Options.environment(.validation) != "1" {
            try Test.cancel("validation is off, as GPUCORE_VULKAN_VALIDATION isn't 1")
        }

        let context = try VulkanTestDevice(surfaces: false).context

        var bufferDescription = VkBufferCreateInfo()
        bufferDescription.sType = VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO
        // A size of 0 breaks VUID-VkBufferCreateInfo-size-00912.
        bufferDescription.size = 0
        bufferDescription.usage = VkBufferUsageFlags(VK_BUFFER_USAGE_VERTEX_BUFFER_BIT.rawValue)

        var buffer: VulkanNullable<VkBuffer> = VK_NULL_HANDLE
        let result = context.functions.vkCreateBuffer(context.device, &bufferDescription, nil, &buffer)
        if result == VK_SUCCESS, let buffer = nonNull(buffer) {
            context.functions.vkDestroyBuffer(context.device, buffer, nil)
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
        let memory = VulkanMemory(
            types: [
                VulkanMemory.MemoryType(index: 0, flags: deviceLocal),
                VulkanMemory.MemoryType(index: 1, flags: hostVisible | hostCoherent),
                VulkanMemory.MemoryType(index: 2, flags: deviceLocal | lazilyAllocated),
            ]
        )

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
