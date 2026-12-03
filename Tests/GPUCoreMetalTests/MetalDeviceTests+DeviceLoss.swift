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

    /// Transfers committed outside a frame are checked only by `waitUntilIdle`, which commits them.
    @Test func failedTransfersCommittedWhileWaitingLoseTheDevice() throws {
        let fixture = try #require(Fixture())
        let device = fixture.device
        let texture = try #require(fixture.makeTexture(size: 2, format: .rgba8Unorm, usage: .sampled))
        let pixels = Fixture.repeated([1, 2, 3, 4], count: 4)
        pixels.withUnsafeBytes { device.replacePixels(of: texture, with: $0, bytesPerRow: 8) }

        device.commandBufferHasFailed = { _ in true }
        device.waitUntilIdle()
        #expect(throws: GPUError.deviceLost) { try device.beginFrame() }
    }

    /// Only the frame's own command buffer fails, so its transfers' check can't stand in for this one.
    @Test func aFailedFrameLosesTheDevice() throws {
        let fixture = try #require(Fixture())
        let device = fixture.device
        let frameInFlight = try submitFrameWithTransfers(fixture)

        device.commandBufferHasFailed = { $0 === frameInFlight.commandBuffer }
        device.waitUntilIdle()
        #expect(throws: GPUError.deviceLost) { try device.beginFrame() }
    }

    /// Only the transfers committed with the frame fail, so the frame's own check can't stand in for this one.
    @Test func failedTransfersOfAFrameLoseTheDevice() throws {
        let fixture = try #require(Fixture())
        let device = fixture.device
        let frameInFlight = try submitFrameWithTransfers(fixture)
        let transferCommandBuffer = try #require(frameInFlight.transferCommandBuffer)

        device.commandBufferHasFailed = { $0 === transferCommandBuffer }
        device.waitUntilIdle()
        #expect(throws: GPUError.deviceLost) { try device.beginFrame() }
    }

    /// A frame drawn after a buffer write, so it is submitted with transfers of its own.
    private func submitFrameWithTransfers(_ fixture: Fixture) throws -> MetalFrameInFlight {
        let device = fixture.device
        let target = try #require(fixture.makeTexture(size: 2, format: .rgba8Unorm, usage: [.sampled, .renderTarget]))
        let buffer = try #require(device.makeBuffer(byteCount: 16))
        let bytes = [UInt8](repeating: 1, count: 16)
        bytes.withUnsafeBytes { device.write($0, to: buffer, at: 0) }

        try fixture.drawFrame(into: target, clearColor: Fixture.red, area: nil) {}
        return try #require(device.framesInFlight.last)
    }
}
#endif
