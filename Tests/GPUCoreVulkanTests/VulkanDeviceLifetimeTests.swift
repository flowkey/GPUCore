#if os(Android) || os(Linux)
import GPUCore
import GPUCoreVulkan
import Testing

/// When a `VulkanDevice` is freed.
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
}
#endif
