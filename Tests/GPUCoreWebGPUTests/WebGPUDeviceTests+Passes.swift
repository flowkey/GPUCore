import GPUCore
import GPUCoreWebGPU

/// Multisampled passes, the stencil, and pipelines that fit their pass or not.
extension WebGPUDeviceTests {
    static let passTests = [
        WebGPUDeviceTest(
            name: "aMultisampledPassResolvesIntoItsTarget",
            record: aMultisampledPassResolvesIntoItsTarget
        ),
        WebGPUDeviceTest(name: "aMultisampledDrawBlendsItsEdges", record: aMultisampledDrawBlendsItsEdges),
        WebGPUDeviceTest(
            name: "theStencilKeepsDrawsToWhereEarlierDrawsMarkedIt",
            record: theStencilKeepsDrawsToWhereEarlierDrawsMarkedIt
        ),
        WebGPUDeviceTest(name: "aPipelineForOtherAttachmentsIsRefused", record: aPipelineForOtherAttachmentsIsRefused),
    ]

    /// A render target of 4 x 4 pixels with 4 samples.
    static func makeMultisampled(_ fixture: Fixture, format: GPUTextureFormat) throws(GPUError) -> WebGPUTexture {
        let descriptor = GPUTextureDescriptor(
            width: 4,
            height: 4,
            format: format,
            isMipmapped: false,
            sampleCount: 4,
            usage: .renderTarget
        )

        return try required(fixture.device.makeTexture(descriptor), "The multisampled texture")
    }

    static func aMultisampledPassResolvesIntoItsTarget(_ fixture: Fixture) throws(GPUError) -> () -> Void {
        let device = fixture.device
        let target = try fixture.requiredTarget(size: 4)
        let renderPass = GPURenderPass<WebGPUTexture, WebGPUDrawable>(
            target: .texture(target),
            multisampledColor: try makeMultisampled(fixture, format: .rgba8Unorm),
            stencil: try makeMultisampled(fixture, format: .stencil8),
            clearColor: Fixture.red,
            area: nil
        )

        try device.beginFrame()
        try device.beginPass(renderPass)
        device.endPass()
        try device.endFrame()

        let readback = WebGPUReadback(target)
        return { expect(readback.pixels, equals: Fixture.repeated([255, 0, 0, 255], count: 16), "The resolved clear") }
    }

    /// A triangle over the lower left half covers half the samples of the pixels on its diagonal edge.
    static func aMultisampledDrawBlendsItsEdges(_ fixture: Fixture) throws(GPUError) -> () -> Void {
        let device = fixture.device
        let target = try fixture.requiredTarget(size: 4)
        let pipeline = try required(
            fixture.makeColorPipeline(colorOutput: .replace, sampleCount: 4, stencil: nil),
            "The multisampled pipeline"
        )

        let buffer = try fixture.makeVertexBuffer([-1, -1, 1, -1, -1, 1])
        let renderPass = GPURenderPass<WebGPUTexture, WebGPUDrawable>(
            target: .texture(target),
            multisampledColor: try makeMultisampled(fixture, format: .rgba8Unorm),
            stencil: nil,
            clearColor: Fixture.red,
            area: nil
        )

        try device.beginFrame()
        try device.beginPass(renderPass)

        device.setPipeline(pipeline)
        device.setVertexBuffer(buffer, offset: 0, slot: 0)
        setUniformColor(SIMD4(0, 1, 0, 1), on: device)
        device.draw(vertexCount: 3, instanceCount: 1, firstVertex: 0, firstInstance: 0)

        device.endPass()
        try device.endFrame()

        let readback = WebGPUReadback(target)
        return {
            let pixels = readback.pixels
            expect(Fixture.pixel(pixels, x: 0, y: 3, width: 4), equals: [0, 255, 0, 255], "Inside the triangle")
            expect(Fixture.pixel(pixels, x: 3, y: 0, width: 4), equals: [255, 0, 0, 255], "Outside the triangle")

            let edge = Fixture.pixel(pixels, x: 1, y: 1, width: 4)
            expect(edge[0], in: 64 ... 191, "The edge's red")
            expect(edge[1], in: 64 ... 191, "The edge's green")
        }
    }

    static func theStencilKeepsDrawsToWhereEarlierDrawsMarkedIt(_ fixture: Fixture) throws(GPUError) -> () -> Void {
        let device = fixture.device
        let target = try fixture.requiredTarget(size: 4)
        let stencil = try required(fixture.makeTexture(size: 4, format: .stencil8, usage: .renderTarget), "The stencil")

        let increment = GPUStencilFace(comparison: .always, passOperation: .incrementWrap)
        let marked = GPUStencilFace(comparison: .notEqual, passOperation: .keep)
        let marking = GPUStencilState(writeMask: 0xFF, front: increment, back: increment)
        let testing = GPUStencilState(writeMask: 0, front: marked, back: marked)

        let markingPipeline = fixture.makeColorPipeline(colorOutput: .none, sampleCount: 1, stencil: marking)
        let testingPipeline = fixture.makeColorPipeline(colorOutput: .replace, sampleCount: 1, stencil: testing)

        // Two triangles over the left half of clip space, then a triangle over all of it.
        let buffer = try fixture.makeVertexBuffer([-1, -1, 0, -1, -1, 1, 0, -1, 0, 1, -1, 1, -1, -1, 3, -1, -1, 3])

        try device.beginFrame()
        try device.beginPass(Fixture.pass(into: target, stencil: stencil, clearColor: Fixture.red))

        device.setPipeline(try required(markingPipeline, "The marking pipeline"))
        device.setVertexBuffer(buffer, offset: 0, slot: 0)
        device.draw(vertexCount: 6, instanceCount: 1, firstVertex: 0, firstInstance: 0)

        device.setPipeline(try required(testingPipeline, "The testing pipeline"))
        setUniformColor(SIMD4(0, 1, 0, 1), on: device)
        device.draw(vertexCount: 3, instanceCount: 1, firstVertex: 6, firstInstance: 0)

        device.endPass()
        try device.endFrame()

        let readback = WebGPUReadback(target)
        return {
            let pixels = readback.pixels
            expect(Fixture.pixel(pixels, x: 1, y: 1, width: 4), equals: [0, 255, 0, 255], "Marked")
            expect(Fixture.pixel(pixels, x: 2, y: 1, width: 4), equals: [255, 0, 0, 255], "Unmarked")
        }
    }

    static func aPipelineForOtherAttachmentsIsRefused(_ fixture: Fixture) throws(GPUError) -> () -> Void {
        let device = fixture.device
        let target = try fixture.requiredTarget(size: 2)

        let keep = GPUStencilFace(comparison: .always, passOperation: .keep)
        let keepingStencil = GPUStencilState(writeMask: 0, front: keep, back: keep)
        let multisampled = fixture.makeColorPipeline(colorOutput: .replace, sampleCount: 4, stencil: nil)
        let stenciled = fixture.makeColorPipeline(colorOutput: .replace, sampleCount: 1, stencil: keepingStencil)

        let buffer = try fixture.makeVertexBuffer(Fixture.wholeTarget)
        let pipelines = [try required(multisampled, "Multisampled"), try required(stenciled, "Stenciled")]
        let readbacks = try pipelines.map { pipeline throws(GPUError) in
            try fixture.drawFrame(into: target, clearColor: Fixture.red, area: nil) {
                device.setPipeline(pipeline)
                device.setVertexBuffer(buffer, offset: 0, slot: 0)
                setUniformColor(SIMD4(1, 1, 1, 1), on: device)
                device.draw(vertexCount: 3, instanceCount: 1, firstVertex: 0, firstInstance: 0)
            }

            return WebGPUReadback(target)
        }

        return {
            for readback in readbacks {
                expect(readback.pixels, equals: Fixture.repeated([255, 0, 0, 255], count: 4), "The undrawn target")
            }
        }
    }
}
