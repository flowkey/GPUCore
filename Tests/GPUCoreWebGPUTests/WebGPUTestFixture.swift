import CWebGPU
import GPUCore
import GPUCoreWebGPU

/// A device with the test shaders, drawing into textures it reads back.
struct WebGPUTestFixture {
    let device: WebGPUDevice
    let library: WebGPUShaderLibrary

    /// The test shaders.
    ///
    /// - `positioned` takes clip-space positions from vertex buffer 0.
    /// - `fullScreen` makes a triangle over the whole target.
    /// - `uniformColor` returns the color in the uniform bytes.
    /// - `sampled` samples texture slot 0.
    static let shaders = """
        struct Uniforms { color: vec4f };
        struct Sampled { @builtin(position) position: vec4f, @location(0) coordinate: vec2f };

        @group(0) @binding(0) var<uniform> uniforms: Uniforms;
        @group(1) @binding(0) var image: texture_2d<f32>;
        @group(1) @binding(1) var imageSampler: sampler;

        @vertex fn positioned(@location(0) position: vec2f) -> @builtin(position) vec4f {
            return vec4f(position, 0.0, 1.0);
        }

        @fragment fn uniformColor() -> @location(0) vec4f { return uniforms.color; }

        @vertex fn fullScreen(@builtin(vertex_index) index: u32) -> Sampled {
            let corner = vec2f(f32((index << 1u) & 2u), f32(index & 2u));
            return Sampled(vec4f(corner * 2.0 - 1.0, 0.0, 1.0), vec2f(corner.x, 1.0 - corner.y));
        }

        @fragment fn sampled(input: Sampled) -> @location(0) vec4f {
            return textureSample(image, imageSampler, input.coordinate);
        }
        """

    init?(device hostDevice: WGPUDevice) {
        guard
            let device = WebGPUDevice(device: hostDevice, adapter: nil),
            let library = device.makeShaderLibrary(source: Self.shaders)
        else {
            return nil
        }

        self.device = device
        self.library = library
    }

    func makeTexture(size: Int, format: GPUTextureFormat, usage: GPUTextureUsage) -> WebGPUTexture? {
        let descriptor = GPUTextureDescriptor(
            width: size,
            height: size,
            format: format,
            isMipmapped: false,
            sampleCount: 1,
            usage: usage
        )

        return device.makeTexture(descriptor)
    }

    /// An RGBA render target of `size` that is also sampled, or a failure that stops the test.
    func requiredTarget(size: Int) throws(GPUError) -> WebGPUTexture {
        try required(makeTexture(size: size, format: .rgba8Unorm, usage: [.sampled, .renderTarget]), "The target")
    }

    /// A single-sampled color pipeline without a stencil, or a failure that stops the test.
    func requiredColorPipeline(colorOutput: GPUColorOutput) throws(GPUError) -> WebGPUPipeline {
        try required(makeColorPipeline(colorOutput: colorOutput, sampleCount: 1, stencil: nil), "The color pipeline")
    }

    /// A buffer holding the clip-space `corners`, two floats each.
    func makeVertexBuffer(_ corners: [Float]) throws(GPUError) -> WebGPUBuffer {
        let buffer = try required(device.makeBuffer(byteCount: corners.count * 4), "The vertex buffer")
        corners.withUnsafeBytes { device.write($0, to: buffer, at: 0) }
        return buffer
    }

    func makePipeline(
        vertexFunction: StaticString,
        fragmentFunction: StaticString,
        vertexBuffers: [GPUVertexBufferLayout],
        textureSlots: [GPUTextureSlot<WebGPUSampler>],
        colorOutput: GPUColorOutput,
        sampleCount: Int,
        stencil: GPUStencilState?
    ) -> WebGPUPipeline? {
        let descriptor = GPUPipelineDescriptor(
            library: library,
            vertexFunction: vertexFunction,
            fragmentFunction: fragmentFunction,
            vertexBuffers: vertexBuffers,
            textureSlots: textureSlots,
            colorFormat: .rgba8Unorm,
            sampleCount: sampleCount,
            colorOutput: colorOutput,
            stencil: stencil
        )

        return device.makePipeline(descriptor)
    }

    /// A pipeline drawing 2D positions from vertex buffer 0 in the uniform color.
    func makeColorPipeline(
        colorOutput: GPUColorOutput,
        sampleCount: Int,
        stencil: GPUStencilState?
    ) -> WebGPUPipeline? {
        let position = GPUVertexAttribute(location: 0, format: .float32x2, offset: 0)
        let layout = GPUVertexBufferLayout(stride: 8, stepsPerInstance: false, attributes: [position])
        return makePipeline(
            vertexFunction: "positioned",
            fragmentFunction: "uniformColor",
            vertexBuffers: [layout],
            textureSlots: [],
            colorOutput: colorOutput,
            sampleCount: sampleCount,
            stencil: stencil
        )
    }

    /// A pipeline sampling texture slot 0 over the whole target.
    func makeSampledPipeline(fixedSampler: WebGPUSampler?) -> WebGPUPipeline? {
        makePipeline(
            vertexFunction: "fullScreen",
            fragmentFunction: "sampled",
            vertexBuffers: [],
            textureSlots: [GPUTextureSlot(fixedSampler: fixedSampler)],
            colorOutput: .replace,
            sampleCount: 1,
            stencil: nil
        )
    }

    /// One frame of one pass into `target`, cleared to `clearColor`, with `record` drawing in it.
    func drawFrame(
        into target: WebGPUTexture,
        clearColor: GPUColor?,
        area: GPUPixelRectangle?,
        _ record: () -> Void
    ) throws(GPUError) {
        try device.beginFrame()

        let pass = GPURenderPass<WebGPUTexture, WebGPUDrawable>(
            target: .texture(target),
            multisampledColor: nil,
            stencil: nil,
            clearColor: clearColor,
            area: area
        )

        try device.beginPass(pass)
        record()
        device.endPass()
        try device.endFrame()
    }
}

/// Sets `color` as the uniform bytes, four floats.
func setUniformColor(_ color: SIMD4<Float>, on device: WebGPUDevice) {
    withUnsafeBytes(of: color) { device.setUniformBytes($0) }
}
