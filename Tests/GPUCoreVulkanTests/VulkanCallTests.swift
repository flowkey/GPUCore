#if os(Android) || os(Linux)
import CVulkan
import Synchronization
import Testing

/// The C wrappers' own checks, which need no device.
@Suite(.serialized) struct VulkanCallTests {
    private static let createdModuleCount = Mutex(0)

    /// Counts calls instead of making a module, and never reads the code.
    private static let countingCreateShaderModule: PFN_vkCreateShaderModule = { _, _, _, _ in
        createdModuleCount.withLock { $0 &+= 1 }
        return VK_SUCCESS
    }

    /// A word count whose byte size wraps around `size_t` is refused before the driver sees a wrong small size.
    @Test func aShaderModuleTooLargeToMeasureIsRefused() throws {
        let device = try #require(OpaquePointer(bitPattern: 0x10))
        let code = try #require(UnsafePointer<UInt32>(bitPattern: 0x10))
        var module: VkShaderModule?
        // 2^62 words are 2^64 bytes, which wrap to 0.
        let wordCount = 1 << 62

        let result = CVulkanCreateShaderModule(Self.countingCreateShaderModule, device, wordCount, code, &module)
        #expect(result == VK_ERROR_INITIALIZATION_FAILED)
        #expect(Self.createdModuleCount.withLock { $0 } == 0)
    }
}
#endif
