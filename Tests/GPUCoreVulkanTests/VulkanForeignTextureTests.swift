#if os(Android) || os(Linux)
import GPUCore
@testable import GPUCoreVulkan
import Testing

/// Textures a producer outside Vulkan writes, which frames take from it and hand back.
@Suite(.serialized) struct VulkanForeignTextureTests {
    /// Only hardware-buffer textures have a producer.
    @Test func anOwnedTextureHasNoProducer() throws {
        let test = try VulkanTestDevice(surfaces: false)
        let texture = try test.makeColorTarget(width: 2, height: 2)
        let pendingCommandCount = test.device.pendingCommands.count

        test.device.acquireFromProducer(texture)
        #expect(test.device.pendingCommands.count == pendingCommandCount)
        #expect(test.device.pendingForeignReleases.isEmpty)
        #expect(texture.borrowed() == nil)
        test.finish()
    }

    /// A frame takes a borrowed texture from the producer as it would the imported one.
    @Test func aBorrowedTextureHasTheProducerOfItsImport() throws {
        #if os(Android)
        let (test, buffer) = try VulkanHardwareBufferImportTests.prepare()
        let imported = try Self.makeTexture(of: buffer, on: test)
        let borrowed = try #require(imported.borrowed())
        let pendingCommandCount = test.device.pendingCommands.count

        test.device.acquireFromProducer(borrowed)
        #expect(test.device.pendingCommands.count == pendingCommandCount + 1)
        #expect(test.device.pendingForeignReleases.count == 1)

        try test.device.beginFrame()
        try test.device.endFrame()
        withExtendedLifetime((buffer, imported)) {}
        test.finish()
        #else
        try Test.cancel("AHardwareBuffer exists only on Android")
        #endif
    }

    @Test func aTextureIsAcquiredOnceAFrame() throws {
        #if os(Android)
        let (test, buffer) = try VulkanHardwareBufferImportTests.prepare()
        let texture = try Self.makeTexture(of: buffer, on: test)
        let pendingCommandCount = test.device.pendingCommands.count

        test.device.acquireFromProducer(texture)
        test.device.acquireFromProducer(texture)
        #expect(test.device.pendingCommands.count == pendingCommandCount + 1)
        #expect(test.device.pendingForeignReleases.count == 1)

        try test.device.beginFrame()
        try test.device.endFrame()
        withExtendedLifetime(buffer) {}
        test.finish()
        #else
        try Test.cancel("AHardwareBuffer exists only on Android")
        #endif
    }

    /// A frame begun and never ended still hands back what it acquired, as `beginFrame` submits it.
    @Test func anAbandonedFrameHandsItsTexturesBack() throws {
        #if os(Android)
        let (test, buffer) = try VulkanHardwareBufferImportTests.prepare()
        let texture = try Self.makeTexture(of: buffer, on: test)

        test.device.acquireFromProducer(texture)
        try test.device.beginFrame()
        try test.device.beginFrame()
        #expect(test.device.pendingForeignReleases.isEmpty)

        try test.device.endFrame()
        withExtendedLifetime(buffer) {}
        test.finish()
        #else
        try Test.cancel("AHardwareBuffer exists only on Android")
        #endif
    }

    @Test func aHardwareBufferTextureWithoutPixelsIsRefused() throws {
        #if os(Android)
        let (test, buffer) = try VulkanHardwareBufferImportTests.prepare()
        let sampler = try VulkanHardwareBufferImportTests.makeConvertingSampler(for: buffer, on: test)
        let properties = try #require(VulkanHardwareBufferProperties(of: buffer.buffer, context: test.context))
        for (width, height) in [(0, 16), (16, 0)] {
            let texture = test.context.makeTexture(
                hardwareBuffer: buffer.buffer,
                properties: properties,
                width: width,
                height: height,
                sampler: sampler
            )

            #expect(texture == nil)
        }

        withExtendedLifetime(buffer) {}
        test.finish()
        #else
        try Test.cancel("AHardwareBuffer exists only on Android")
        #endif
    }

    #if os(Android)
    private static func makeTexture(of buffer: YCbCrHardwareBuffer, on test: VulkanTestDevice) throws -> VulkanTexture {
        let sampler = try VulkanHardwareBufferImportTests.makeConvertingSampler(for: buffer, on: test)
        return try VulkanHardwareBufferImportTests.importTexture(of: buffer, sampler: sampler, on: test)
    }
    #endif
}
#endif
