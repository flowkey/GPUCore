#if os(Android) || os(Linux)
import GPUCore
@testable import GPUCoreVulkan
import Testing

/// The staging buffers textures keep for their uploads.
@Suite(.serialized) struct VulkanStagingBufferTests {
    @Test func aTextureUploadedToOnceKeepsNoStagingBuffer() throws {
        let test = try VulkanTestDevice(surfaces: false)
        let texture = try Self.makeTexture(on: test)
        Self.upload(VulkanTestDevice.red, to: texture, on: test.device)
        try Self.finishFrame(on: test.device)

        #expect(texture.stagingBuffers.isEmpty)
        #expect(test.device.readPixels(of: texture) == VulkanTestDevice.rows(VulkanTestDevice.red, count: 16))
        test.finish()
    }

    /// A reused buffer holds the new pixels, and only one is kept while every frame finishes before the next upload.
    @Test func laterUploadsReuseOneStagingBufferOnceItsFrameFinishes() throws {
        let test = try VulkanTestDevice(surfaces: false)
        let texture = try Self.makeTexture(on: test)
        for color in [VulkanTestDevice.red, VulkanTestDevice.green, VulkanTestDevice.blue, VulkanTestDevice.red] {
            Self.upload(color, to: texture, on: test.device)
            try Self.finishFrame(on: test.device)
            #expect(test.device.readPixels(of: texture) == VulkanTestDevice.rows(color, count: 16))
        }

        #expect(texture.stagingBuffers.count == 1)
        test.finish()
    }

    /// Uploads that no frame has run yet each need a buffer, and can outnumber those that are kept.
    @Test func pendingUploadsShareNoStagingBuffer() throws {
        let test = try VulkanTestDevice(surfaces: false)
        let texture = try Self.makeTexture(on: test)
        for color in [VulkanTestDevice.red, VulkanTestDevice.green, VulkanTestDevice.blue] {
            Self.upload(color, to: texture, on: test.device)
        }

        #expect(texture.stagingBuffers.count == 2)
        for color in [VulkanTestDevice.red, VulkanTestDevice.blue, VulkanTestDevice.green] {
            Self.upload(color, to: texture, on: test.device)
        }

        #expect(texture.stagingBuffers.count == VulkanDevice.framesInFlight + 1)
        #expect(test.device.readPixels(of: texture) == VulkanTestDevice.rows(VulkanTestDevice.green, count: 16))
        test.finish()
    }

    private static func makeTexture(on test: VulkanTestDevice) throws -> VulkanTexture {
        try test.makeTexture(width: 4, height: 4, format: .rgba8Unorm, sampleCount: 1, usage: .sampled)
    }

    /// Fills the 4 x 4 `texture` with `color`.
    private static func upload(_ color: [UInt8], to texture: VulkanTexture, on device: VulkanDevice) {
        let pixels = VulkanTestDevice.rows(color, count: 16)
        pixels.withUnsafeBytes { device.replacePixels(of: texture, with: $0, bytesPerRow: 16) }
    }

    private static func finishFrame(on device: VulkanDevice) throws {
        try device.beginFrame()
        try device.endFrame()
        device.waitUntilIdle()
    }
}
#endif
