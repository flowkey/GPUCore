import GPUCore
import GPUCoreWebGPU

/// Textures, pipelines, attachments and calls the device refuses before WebGPU sees them.
extension WebGPUDeviceTests {
    static let refusalTests = [
        WebGPUDeviceTest(
            name: "invalidTexturesAndOutOfOrderCallsAreRefused",
            record: invalidTexturesAndOutOfOrderCallsAreRefused
        ),
        WebGPUDeviceTest(name: "invalidPipelinesAreRefused", record: invalidPipelinesAreRefused),
        WebGPUDeviceTest(name: "aLayoutWithAnExtremeStrideIsRefused", record: aLayoutWithAnExtremeStrideIsRefused),
        WebGPUDeviceTest(
            name: "attachmentsThatDontFitTheTargetAreRefused",
            record: attachmentsThatDontFitTheTargetAreRefused
        ),
    ]

    /// A 4 x 4 texture without mipmaps.
    static func descriptor(format: GPUTextureFormat, sampleCount: Int, usage: GPUTextureUsage) -> GPUTextureDescriptor {
        GPUTextureDescriptor(
            width: 4,
            height: 4,
            format: format,
            isMipmapped: false,
            sampleCount: sampleCount,
            usage: usage
        )
    }

    static func invalidTexturesAndOutOfOrderCallsAreRefused(_ fixture: Fixture) throws(GPUError) -> () -> Void {
        let device = fixture.device
        let tooLarge = GPUTextureDescriptor(
            width: device.maximumTextureSize + 1,
            height: 4,
            format: .rgba8Unorm,
            isMipmapped: false,
            sampleCount: 1,
            usage: .sampled
        )

        expect(fixture.makeTexture(size: 0, format: .rgba8Unorm, usage: .sampled) == nil, "An empty texture")
        expect(fixture.makeTexture(size: 2, format: .stencil8, usage: .sampled) == nil, "A sampled stencil")
        expect(fixture.makeTexture(size: 2, format: .alpha8Unorm, usage: .sampled) == nil, "An alpha texture")
        expect(fixture.makeTexture(size: 2, format: .luminanceAlpha8Unorm, usage: .sampled) == nil, "A luminance one")
        expect(fixture.makeTexture(size: 2, format: .rgba8Unorm, usage: []) == nil, "A texture without usage")

        let sampledMultisampled = descriptor(format: .rgba8Unorm, sampleCount: 4, usage: [.sampled, .renderTarget])
        let twoSamples = descriptor(format: .rgba8Unorm, sampleCount: 2, usage: .renderTarget)

        expect(device.makeTexture(tooLarge) == nil, "A texture wider than the largest size")
        expect(device.makeTexture(sampledMultisampled) == nil, "A sampled multisampled texture")
        expect(device.makeTexture(twoSamples) == nil, "Two samples")
        expect(device.makeBuffer(byteCount: 0) == nil, "An empty buffer")

        expect(throws: .invalidUse, "Ending a frame that never began") { () throws(GPUError) in try device.endFrame() }
        try device.beginFrame()
        expect(throws: .invalidUse, "Beginning a frame twice") { () throws(GPUError) in try device.beginFrame() }
        try device.endFrame()
        return {}
    }

    static func invalidPipelinesAreRefused(_ fixture: Fixture) throws(GPUError) -> () -> Void {
        let position = GPUVertexAttribute(location: 0, format: .float32x2, offset: 0)
        let farPosition = GPUVertexAttribute(location: 1, format: .float32x2, offset: 4)
        let layouts = [
            GPUVertexBufferLayout(stride: 6, stepsPerInstance: false, attributes: [position]),
            GPUVertexBufferLayout(stride: 4096, stepsPerInstance: false, attributes: [position]),
            GPUVertexBufferLayout(stride: 8, stepsPerInstance: false, attributes: [position, position]),
            GPUVertexBufferLayout(stride: 8, stepsPerInstance: false, attributes: [farPosition]),
        ]

        for layout in layouts {
            let pipeline = fixture.makePipeline(
                vertexFunction: "positioned",
                fragmentFunction: "uniformColor",
                vertexBuffers: [layout],
                textureSlots: [],
                colorOutput: .replace,
                sampleCount: 1,
                stencil: nil
            )

            expect(pipeline == nil, "A pipeline with a vertex layout WebGPU refuses")
        }

        let slots = [GPUTextureSlot<WebGPUSampler>](repeating: GPUTextureSlot(fixedSampler: nil), count: 17)
        let manySlots = fixture.makePipeline(
            vertexFunction: "fullScreen",
            fragmentFunction: "sampled",
            vertexBuffers: [],
            textureSlots: slots,
            colorOutput: .replace,
            sampleCount: 1,
            stencil: nil
        )

        expect(manySlots == nil, "A pipeline with 17 texture slots")
        expect(fixture.makeColorPipeline(colorOutput: .replace, sampleCount: 2, stencil: nil) == nil, "Two samples")
        return {}
    }

    /// A stride far below zero must be refused, not overflow while its attributes are checked.
    static func aLayoutWithAnExtremeStrideIsRefused(_ fixture: Fixture) throws(GPUError) -> () -> Void {
        let position = GPUVertexAttribute(location: 0, format: .float32x2, offset: 0)
        let layout = GPUVertexBufferLayout(stride: Int.min, stepsPerInstance: false, attributes: [position])
        let pipeline = fixture.makePipeline(
            vertexFunction: "positioned",
            fragmentFunction: "uniformColor",
            vertexBuffers: [layout],
            textureSlots: [],
            colorOutput: .replace,
            sampleCount: 1,
            stencil: nil
        )

        expect(pipeline == nil, "A pipeline with a stride of Int.min")
        return {}
    }

    /// A pass's target keeps what it draws, so it is sampled as well as a render target, and has a color format.
    static func attachmentsThatDontFitTheTargetAreRefused(_ fixture: Fixture) throws(GPUError) -> () -> Void {
        let device = fixture.device
        let target = try fixture.requiredTarget(size: 4)

        let renderTargetOnly = try required(
            fixture.makeTexture(size: 4, format: .rgba8Unorm, usage: .renderTarget),
            "Render target only"
        )

        let stencilTarget = try required(
            fixture.makeTexture(size: 4, format: .stencil8, usage: .renderTarget),
            "The stencil target"
        )

        let sampledOnly = try required(
            fixture.makeTexture(size: 4, format: .rgba8Unorm, usage: .sampled),
            "Sampled only"
        )

        let smallStencil = try required(
            fixture.makeTexture(size: 2, format: .stencil8, usage: .renderTarget),
            "The small stencil"
        )

        let otherFormat = device.makeTexture(descriptor(format: .bgra8Unorm, sampleCount: 4, usage: .renderTarget))
        let otherFormatPass = GPURenderPass<WebGPUTexture, WebGPUDrawable>(
            target: .texture(target),
            multisampledColor: try required(otherFormat, "The other format"),
            stencil: nil,
            clearColor: nil,
            area: nil
        )

        let passes: [(description: StaticString, pass: GPURenderPass<WebGPUTexture, WebGPUDrawable>)] = [
            ("A render target only", Fixture.pass(into: renderTargetOnly, stencil: nil, clearColor: nil)),
            ("A stencil target", Fixture.pass(into: stencilTarget, stencil: nil, clearColor: nil)),
            ("A sampled-only target", Fixture.pass(into: sampledOnly, stencil: nil, clearColor: nil)),
            ("A smaller stencil", Fixture.pass(into: target, stencil: smallStencil, clearColor: nil)),
            ("The target as its own stencil", Fixture.pass(into: target, stencil: target, clearColor: nil)),
            ("A multisampled color of another format", otherFormatPass),
        ]

        try device.beginFrame()
        for (description, pass) in passes {
            expect(throws: .invalidUse, description) { () throws(GPUError) in
                try device.beginPass(pass)
            }
        }

        try device.endFrame()
        return {}
    }
}
