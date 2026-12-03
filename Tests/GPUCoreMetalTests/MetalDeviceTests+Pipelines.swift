#if canImport(Metal)
import GPUCore
import GPUCoreMetal
import Testing

/// Pipelines that fit their pass or not, and the stencil test.
extension MetalDeviceTests {
    @Test func aPipelineForOtherAttachmentsIsRefusedAndItsDrawsSkipped() throws {
        let fixture = try #require(Fixture())
        let device = fixture.device
        let target = try #require(fixture.makeTexture(size: 2, format: .rgba8Unorm, usage: [.sampled, .renderTarget]))

        let keep = GPUStencilFace(comparison: .always, passOperation: .keep)
        let keepingStencil = GPUStencilState(writeMask: 0, front: keep, back: keep)
        let multisampledPipeline = fixture.makeColorPipeline(colorOutput: .replace, sampleCount: 4, stencil: nil)
        let stencilPipeline = fixture.makeColorPipeline(colorOutput: .replace, sampleCount: 1, stencil: keepingStencil)

        let multisampled = try #require(multisampledPipeline)
        let stenciled = try #require(stencilPipeline)

        let corners: [Float] = [-1, -1, 3, -1, -1, 3]
        let buffer = try #require(device.makeBuffer(byteCount: 24))
        corners.withUnsafeBytes { device.write($0, to: buffer, at: 0) }

        for pipeline in [multisampled, stenciled] {
            try fixture.drawFrame(into: target, clearColor: Fixture.red, area: nil) {
                device.setPipeline(pipeline)
                device.setVertexBuffer(buffer, offset: 0, slot: 0)
                setUniformColor(SIMD4(1, 1, 1, 1), on: device)
                device.draw(vertexCount: 3, instanceCount: 1, firstVertex: 0, firstInstance: 0)
            }

            #expect(device.readPixels(of: target) == Fixture.repeated([255, 0, 0, 255], count: 4))
        }
    }

    @Test func anAttributeReachingPastItsStrideIsRefused() throws {
        let fixture = try #require(Fixture())
        let position = GPUVertexAttribute(location: 0, format: .float32x4, offset: 8)
        let layout = GPUVertexBufferLayout(stride: 8, stepsPerInstance: false, attributes: [position])
        let pipeline = fixture.makePipeline(
            vertexFunction: "positioned",
            fragmentFunction: "uniformColor",
            vertexBuffers: [layout],
            textureSlots: [],
            colorOutput: .replace,
            sampleCount: 1,
            stencil: nil
        )

        #expect(pipeline == nil)
    }

    @Test func theStencilKeepsDrawsToWhereEarlierDrawsMarkedIt() throws {
        let fixture = try #require(Fixture())
        let device = fixture.device
        let target = try #require(fixture.makeTexture(size: 4, format: .rgba8Unorm, usage: [.sampled, .renderTarget]))
        let stencil = try #require(fixture.makeTexture(size: 4, format: .stencil8, usage: .renderTarget))

        let increment = GPUStencilFace(comparison: .always, passOperation: .incrementWrap)
        let marked = GPUStencilFace(comparison: .notEqual, passOperation: .keep)
        let marking = GPUStencilState(writeMask: 0xFF, front: increment, back: increment)
        let testing = GPUStencilState(writeMask: 0, front: marked, back: marked)

        let markingPipeline = fixture.makeColorPipeline(colorOutput: .none, sampleCount: 1, stencil: marking)
        let testingPipeline = fixture.makeColorPipeline(colorOutput: .replace, sampleCount: 1, stencil: testing)
        let marker = try #require(markingPipeline)
        let tester = try #require(testingPipeline)

        // Two triangles over the left half of clip space, then a triangle over all of it.
        let corners: [Float] = [-1, -1, 0, -1, -1, 1, 0, -1, 0, 1, -1, 1, -1, -1, 3, -1, -1, 3]
        let buffer = try #require(device.makeBuffer(byteCount: corners.count * 4))
        corners.withUnsafeBytes { device.write($0, to: buffer, at: 0) }

        try device.beginFrame()
        try device.beginPass(Fixture.pass(into: target, stencil: stencil, clearColor: Fixture.red))
        device.setPipeline(marker)
        device.setVertexBuffer(buffer, offset: 0, slot: 0)
        device.draw(vertexCount: 6, instanceCount: 1, firstVertex: 0, firstInstance: 0)

        device.setPipeline(tester)
        setUniformColor(SIMD4(0, 1, 0, 1), on: device)
        device.draw(vertexCount: 3, instanceCount: 1, firstVertex: 6, firstInstance: 0)
        device.endPass()
        try device.endFrame()

        let pixels = try #require(device.readPixels(of: target))
        #expect(Fixture.pixel(pixels, x: 1, y: 1, width: 4) == [0, 255, 0, 255])
        #expect(Fixture.pixel(pixels, x: 2, y: 1, width: 4) == [255, 0, 0, 255])
    }
}
#endif
