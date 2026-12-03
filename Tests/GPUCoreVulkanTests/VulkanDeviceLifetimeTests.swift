#if os(Android) || os(Linux)
import GPUCore
@testable import GPUCoreVulkan
import Testing

/// When a `VulkanDevice` and its staging memory are freed.
@Suite(.serialized) struct VulkanDeviceLifetimeTests {
    /// Commands queued for the next frame, such as a sampled texture's first barrier, don't keep the device alive,
    /// before a frame records them or after, when its frame slot holds them.
    @Test(arguments: [false, true])
    func aDeviceWithCommandsQueuedIsFreedWhenDropped(afterAFrame: Bool) throws {
        let test = try VulkanTestDevice(surfaces: false)
        let descriptor = GPUTextureDescriptor(
            width: 4,
            height: 4,
            format: .rgba8Unorm,
            isMipmapped: false,
            sampleCount: 1,
            usage: [.sampled]
        )

        weak var droppedDevice: VulkanDevice?
        do {
            let device = try #require(VulkanDevice(context: test.context))
            let texture = try #require(device.makeTexture(descriptor))
            let pixels = VulkanTestDevice.rows(VulkanTestDevice.red, count: 16)
            pixels.withUnsafeBytes { device.replacePixels(of: texture, with: $0, bytesPerRow: 16) }
            if afterAFrame {
                try device.beginFrame()
                try device.endFrame()
            }

            droppedDevice = device
        }

        #expect(droppedDevice == nil)
        test.finish()
    }

    /// A read-back runs the uploads written before it and waits for them, so their staging is reused.
    @Test func readBackReusesTheStagingOfTheUploadsItRan() throws {
        let test = try VulkanTestDevice(surfaces: false)
        let buffer = try #require(test.device.makeBuffer(byteCount: 16))
        let target = try test.makeColorTarget(width: 2, height: 2)
        let bytes = [UInt8](repeating: 1, count: 16)

        for _ in 0 ..< 4 {
            bytes.withUnsafeBytes { test.device.write($0, to: buffer, at: 0) }
            _ = try #require(test.device.readPixels(of: target))
        }

        #expect(test.device.uploads.chunkCount == 1)
        test.finish()
    }
}
#endif
