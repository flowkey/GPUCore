#if canImport(Metal)
import GPUCore
import GPUCoreMetal
import Testing

@Suite struct MetalDeviceTests {
    typealias Fixture = MetalTestFixture

    @Test func uploadedPixelsReadBackInEveryFormat() throws {
        let fixture = try #require(Fixture())
        let cases: [(GPUTextureFormat, [UInt8], [UInt8])] = [
            (.rgba8Unorm, [1, 2, 3, 4], [1, 2, 3, 4]),
            (.bgra8Unorm, [1, 2, 3, 4], [3, 2, 1, 4]),
            (.luminanceAlpha8Unorm, [7, 9], [7, 7, 7, 9]),
            (.alpha8Unorm, [5], [0, 0, 0, 5]),
        ]

        for (format, pixel, rgba) in cases {
            let texture = try #require(fixture.makeTexture(size: 2, format: format, usage: .sampled))
            let pixels = Fixture.repeated(pixel, count: 4)
            pixels.withUnsafeBytes { fixture.device.replacePixels(of: texture, with: $0, bytesPerRow: 2 * pixel.count) }
            #expect(fixture.device.readPixels(of: texture) == Fixture.repeated(rgba, count: 4))
        }
    }

    @Test func aPassClearsItsTargetForLaterReading() throws {
        let fixture = try #require(Fixture())
        let target = try #require(fixture.makeTexture(size: 4, format: .rgba8Unorm, usage: [.sampled, .renderTarget]))
        try fixture.drawFrame(into: target, clearColor: Fixture.red, area: nil) {}

        let pixels = try #require(fixture.device.readPixels(of: target))
        #expect(pixels == Fixture.repeated([255, 0, 0, 255], count: 16))
    }

    @Test func aScissoredDrawCoversOnlyItsRectangleWithTheUniformColor() throws {
        let fixture = try #require(Fixture())
        let device = fixture.device
        let target = try #require(fixture.makeTexture(size: 4, format: .rgba8Unorm, usage: [.sampled, .renderTarget]))
        let pipeline = try #require(fixture.makeColorPipeline(colorOutput: .replace, sampleCount: 1, stencil: nil))

        let corners: [Float] = [-1, -1, 3, -1, -1, 3]
        let buffer = try #require(device.makeBuffer(byteCount: 24))
        corners.withUnsafeBytes { device.write($0, to: buffer, at: 0) }

        try fixture.drawFrame(into: target, clearColor: Fixture.transparent, area: nil) {
            device.setPipeline(pipeline)
            device.setVertexBuffer(buffer, offset: 0, slot: 0)
            setUniformColor(SIMD4(0, 1, 0, 1), on: device)
            device.setScissor(GPUPixelRectangle(x: 0, y: 0, width: 2, height: 4))
            device.draw(vertexCount: 3, instanceCount: 1, firstVertex: 0, firstInstance: 0)
        }

        let pixels = try #require(device.readPixels(of: target))
        #expect(Fixture.pixel(pixels, x: 1, y: 3, width: 4) == [0, 255, 0, 255])
        #expect(Fixture.pixel(pixels, x: 2, y: 0, width: 4) == [0, 0, 0, 0])
    }

    @Test func premultipliedColorBlendsOverTheTarget() throws {
        let fixture = try #require(Fixture())
        let device = fixture.device
        let target = try #require(fixture.makeTexture(size: 2, format: .rgba8Unorm, usage: [.sampled, .renderTarget]))
        let blendingPipeline = fixture.makeColorPipeline(colorOutput: .premultipliedOver, sampleCount: 1, stencil: nil)
        let pipeline = try #require(blendingPipeline)

        let buffer = try #require(device.makeBuffer(byteCount: 24))
        let corners: [Float] = [-1, -1, 3, -1, -1, 3]
        corners.withUnsafeBytes { device.write($0, to: buffer, at: 0) }

        try fixture.drawFrame(into: target, clearColor: Fixture.red, area: nil) {
            device.setPipeline(pipeline)
            device.setVertexBuffer(buffer, offset: 0, slot: 0)
            setUniformColor(SIMD4(0, 0, 0.5, 0.5), on: device)
            device.draw(vertexCount: 3, instanceCount: 1, firstVertex: 0, firstInstance: 0)
        }

        let pixel = Fixture.pixel(try #require(device.readPixels(of: target)), x: 0, y: 0, width: 2)
        let (red, blue, alpha) = (pixel[0], pixel[2], pixel[3])
        #expect((127 ... 128).contains(red))
        #expect((127 ... 128).contains(blue))
        #expect(alpha == 255)
    }

    @Test func uniformBytesShorterThanTheShaderReadsAreZeroPadded() throws {
        let fixture = try #require(Fixture())
        let device = fixture.device
        let target = try #require(fixture.makeTexture(size: 2, format: .rgba8Unorm, usage: [.sampled, .renderTarget]))
        let pipeline = try #require(fixture.makeColorPipeline(colorOutput: .replace, sampleCount: 1, stencil: nil))

        let corners: [Float] = [-1, -1, 3, -1, -1, 3]
        let buffer = try #require(device.makeBuffer(byteCount: 24))
        corners.withUnsafeBytes { device.write($0, to: buffer, at: 0) }

        // The shader reads four floats. Only the first, red, is given.
        let red: [Float] = [1]
        try fixture.drawFrame(into: target, clearColor: Fixture.transparent, area: nil) {
            device.setPipeline(pipeline)
            device.setVertexBuffer(buffer, offset: 0, slot: 0)
            red.withUnsafeBytes { device.setUniformBytes($0) }
            device.draw(vertexCount: 3, instanceCount: 1, firstVertex: 0, firstInstance: 0)
        }

        #expect(device.readPixels(of: target) == Fixture.repeated([255, 0, 0, 0], count: 4))
    }

    @Test func aGrownBufferKeepsTheContentsCopiedIntoIt() throws {
        let fixture = try #require(Fixture())
        let device = fixture.device
        let target = try #require(fixture.makeTexture(size: 2, format: .rgba8Unorm, usage: [.sampled, .renderTarget]))
        let pipeline = try #require(fixture.makeColorPipeline(colorOutput: .replace, sampleCount: 1, stencil: nil))

        let small = try #require(device.makeBuffer(byteCount: 24))
        let corners: [Float] = [-1, -1, 3, -1, -1, 3]
        corners.withUnsafeBytes { device.write($0, to: small, at: 0) }

        let grown = try #require(device.makeBuffer(byteCount: 4096))
        device.copy(small, to: grown, byteCount: 24)

        try fixture.drawFrame(into: target, clearColor: Fixture.transparent, area: nil) {
            device.setPipeline(pipeline)
            device.setVertexBuffer(grown, offset: 0, slot: 0)
            setUniformColor(SIMD4(1, 1, 1, 1), on: device)
            device.draw(vertexCount: 3, instanceCount: 1, firstVertex: 0, firstInstance: 0)
        }

        #expect(device.readPixels(of: target) == [UInt8](repeating: 255, count: 16))
    }

    @Test func actionsRunOnceTheFramesBeforeThemHaveFinished() throws {
        let fixture = try #require(Fixture())
        let target = try #require(fixture.makeTexture(size: 2, format: .rgba8Unorm, usage: [.sampled, .renderTarget]))
        try fixture.drawFrame(into: target, clearColor: Fixture.red, area: nil) {}

        var hasRun = false
        fixture.device.afterSubmittedFrames { hasRun = true }
        fixture.device.waitUntilIdle()
        #expect(hasRun)
        #expect(fixture.device.frameTimes?.frameCount == 1)
    }

    @Test func invalidDescriptorsAndOutOfOrderCallsAreRefused() throws {
        let fixture = try #require(Fixture())
        #expect(fixture.makeTexture(size: 0, format: .rgba8Unorm, usage: .sampled) == nil)
        #expect(fixture.makeTexture(size: 2, format: .stencil8, usage: .sampled) == nil)
        #expect(fixture.device.makeBuffer(byteCount: 0) == nil)
        #expect(throws: GPUError.invalidUse) { try fixture.device.endFrame() }
    }
}
#endif
