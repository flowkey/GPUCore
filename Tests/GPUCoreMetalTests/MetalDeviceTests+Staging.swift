#if canImport(Metal)
@testable import GPUCore
@testable import GPUCoreMetal
import Metal
import Testing

/// The staging chunks that buffer writes and pixels go through.
extension MetalDeviceTests {
    @Test func aChunkIsReusedAfterItsFrameAndALargeWriteGetsOneOfItsOwn() throws {
        let fixture = try #require(Fixture())
        let device = fixture.device
        let target = try #require(fixture.makeTexture(size: 2, format: .rgba8Unorm, usage: [.sampled, .renderTarget]))
        let buffer = try #require(device.makeBuffer(byteCount: 4 << 20))

        let small = [UInt8](repeating: 1, count: 16)
        small.withUnsafeBytes { device.write($0, to: buffer, at: 0) }
        let pixels = Fixture.repeated([1, 2, 3, 4], count: 4)
        pixels.withUnsafeBytes { device.replacePixels(of: target, with: $0, bytesPerRow: 8) }
        #expect(device.uploads.chunkCount == 1)

        try fixture.drawFrame(into: target, clearColor: nil, area: nil) {}
        device.waitUntilIdle()
        small.withUnsafeBytes { device.write($0, to: buffer, at: 16) }
        #expect(device.uploads.chunkCount == 1)

        let large = [UInt8](repeating: 2, count: 2 << 20)
        large.withUnsafeBytes { device.write($0, to: buffer, at: 1 << 20) }
        #expect(device.uploads.chunkCount == 2)

        device.waitUntilIdle()
        #expect(device.uploads.chunkCount == 1)
        #expect(device.readPixels(of: target) == Fixture.repeated([1, 2, 3, 4], count: 4))
    }

    @Test func aFrameAnActionSubmitsWhileWaitingKeepsItsChunk() throws {
        let fixture = try #require(Fixture())
        let device = fixture.device
        let target = try #require(fixture.makeTexture(size: 2, format: .rgba8Unorm, usage: [.sampled, .renderTarget]))
        let buffer = try #require(device.makeBuffer(byteCount: 64))

        // The first frame waits for `gate`, so the action can only run inside `waitUntilIdle`.
        let gate = try #require(device.device.makeSharedEvent())
        try device.beginFrame()
        device.frame?.commandBuffer.encodeWaitForEvent(gate, value: 1)
        try device.endFrame()

        var frameWasSubmitted = false
        device.afterSubmittedFrames {
            let bytes = [UInt8](repeating: 1, count: 16)
            bytes.withUnsafeBytes { device.write($0, to: buffer, at: 0) }
            frameWasSubmitted = (try? fixture.drawFrame(into: target, clearColor: Fixture.red, area: nil) {}) != nil
        }

        gate.signaledValue = 1
        // The action's frame may still be reading the chunk, so the chunk isn't free until that frame finishes.
        device.waitUntilIdle()
        #expect(frameWasSubmitted)
        #expect(device.uploads.chunks.allSatisfy { $0.consumingSerial != nil })
    }
}
#endif
