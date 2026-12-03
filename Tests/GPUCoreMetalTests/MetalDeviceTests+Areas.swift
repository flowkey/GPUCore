#if canImport(Metal)
import GPUCore
import GPUCoreMetal
import Testing

/// A pass that draws part of its target.
extension MetalDeviceTests {
    @Test func aPassAreaClipsTheScissorButNotTheViewport() throws {
        let fixture = try #require(Fixture())
        let device = fixture.device
        let target = try #require(fixture.makeTexture(size: 4, format: .rgba8Unorm, usage: [.sampled, .renderTarget]))
        let pipeline = try #require(fixture.makeColorPipeline(colorOutput: .replace, sampleCount: 1, stencil: nil))

        // Two triangles over the right half of clip space, then a triangle over all of it.
        let corners: [Float] = [0, -1, 1, -1, 0, 1, 1, -1, 1, 1, 0, 1, -1, -1, 3, -1, -1, 3]
        let buffer = try #require(device.makeBuffer(byteCount: corners.count * 4))
        corners.withUnsafeBytes { device.write($0, to: buffer, at: 0) }

        try fixture.drawFrame(into: target, clearColor: Fixture.red, area: nil) {}

        let leftHalf = GPUPixelRectangle(x: 0, y: 0, width: 2, height: 4)
        try fixture.drawFrame(into: target, clearColor: nil, area: leftHalf) {
            device.setPipeline(pipeline)
            device.setVertexBuffer(buffer, offset: 0, slot: 0)
            setUniformColor(SIMD4(0, 0, 1, 1), on: device)
            device.draw(vertexCount: 6, instanceCount: 1, firstVertex: 0, firstInstance: 0)

            device.setScissor(GPUPixelRectangle(x: 0, y: 0, width: 4, height: 1))
            setUniformColor(SIMD4(0, 1, 0, 1), on: device)
            device.draw(vertexCount: 3, instanceCount: 1, firstVertex: 6, firstInstance: 0)
        }

        let pixels = try #require(device.readPixels(of: target))
        #expect(Fixture.pixel(pixels, x: 1, y: 0, width: 4) == [0, 255, 0, 255])
        #expect(Fixture.pixel(pixels, x: 1, y: 2, width: 4) == [255, 0, 0, 255])
        #expect(Fixture.pixel(pixels, x: 2, y: 0, width: 4) == [255, 0, 0, 255])
        #expect(Fixture.pixel(pixels, x: 3, y: 3, width: 4) == [255, 0, 0, 255])
    }
}
#endif
