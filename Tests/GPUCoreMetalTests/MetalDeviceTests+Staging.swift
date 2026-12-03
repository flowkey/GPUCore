#if canImport(Metal)
import GPUCore
@testable import GPUCoreMetal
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
}
#endif
