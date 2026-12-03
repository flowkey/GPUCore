#if canImport(Metal)
import GPUCore
@testable import GPUCoreMetal
import Testing

/// Failed command buffers and the frames after them.
extension MetalDeviceTests {
    /// `readPixels` commits the pending transfers itself, so no later check sees its command buffer.
    @Test func failedReadbackTransfersLoseTheDevice() throws {
        let fixture = try #require(Fixture())
        let device = fixture.device
        let texture = try #require(fixture.makeTexture(size: 2, format: .rgba8Unorm, usage: .sampled))
        device.commandBufferHasFailed = { _ in true }

        _ = device.readPixels(of: texture)
        #expect(throws: GPUError.deviceLost) { try device.beginFrame() }
    }
}
#endif
