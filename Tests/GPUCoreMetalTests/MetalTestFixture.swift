#if canImport(Metal)
import GPUCore
import GPUCoreMetal

/// A device with the test shaders, drawing into textures it reads back.
struct MetalTestFixture {
    let device: MetalDevice
    let library: MetalShaderLibrary

    /// The test shaders.
    ///
    /// - `positioned` takes clip-space positions from vertex buffer 0.
    /// - `fullScreen` makes a triangle over the whole target.
    /// - `uniformColor` returns the color in the uniform bytes.
    /// - `sampled` samples texture 0.
    static let shaders = """
        #include <metal_stdlib>
        using namespace metal;

        struct Vertex { float2 position [[attribute(0)]]; };
        struct Uniforms { float4 color; };
        struct Sampled { float4 position [[position]]; float2 coordinate; };

        vertex float4 positioned(Vertex in [[stage_in]]) { return float4(in.position, 0, 1); }

        fragment float4 uniformColor(constant Uniforms &uniforms [[buffer(16)]]) { return uniforms.color; }

        vertex Sampled fullScreen(uint index [[vertex_id]]) {
            float2 corner = float2((index << 1) & 2, index & 2);
            Sampled out;
            out.position = float4(corner * 2 - 1, 0, 1);
            out.coordinate = float2(corner.x, 1 - corner.y);
            return out;
        }

        fragment float4 sampled(Sampled in [[stage_in]], texture2d<float> image [[texture(0)]],
                                sampler imageSampler [[sampler(0)]]) {
            return image.sample(imageSampler, in.coordinate);
        }
        """

    init?() {
        guard let device = MetalDevice(), let library = device.makeShaderLibrary(source: Self.shaders) else {
            return nil
        }

        self.device = device
        self.library = library
    }

    func makeTexture(size: Int, format: GPUTextureFormat, usage: GPUTextureUsage) -> MetalTexture? {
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

    func makePipeline(
        vertexFunction: StaticString,
        fragmentFunction: StaticString,
        vertexBuffers: [GPUVertexBufferLayout],
        textureSlots: [GPUTextureSlot<MetalSampler>],
        colorOutput: GPUColorOutput,
        sampleCount: Int,
        stencil: GPUStencilState?
    ) -> MetalPipeline? {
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
    func makeColorPipeline(colorOutput: GPUColorOutput, sampleCount: Int, stencil: GPUStencilState?) -> MetalPipeline? {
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
    func makeSampledPipeline(fixedSampler: MetalSampler?) -> MetalPipeline? {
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
        into target: MetalTexture,
        clearColor: GPUColor?,
        area: GPUPixelRectangle?,
        _ record: () -> Void
    ) throws(GPUError) {
        try device.beginFrame()

        let pass = GPURenderPass<MetalTexture, MetalDrawable>(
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

    /// The red, green, blue and alpha bytes of the pixel at `x`, `y` of `pixels` of a `width` pixel wide texture.
    ///
    /// Zero for a pixel outside `pixels`, so a short read fails the test instead of crashing the run.
    static func pixel(_ pixels: [UInt8], x: Int, y: Int, width: Int) -> SIMD4<UInt8> {
        let start = (y * width + x) * 4
        guard start >= 0, start + 4 <= pixels.count else {
            return SIMD4(0, 0, 0, 0)
        }

        return SIMD4(pixels[start], pixels[start + 1], pixels[start + 2], pixels[start + 3])
    }

    /// `pixel` `count` times, as `readPixels` returns a texture of one color.
    static func repeated(_ pixel: [UInt8], count: Int) -> [UInt8] {
        Array([[UInt8]](repeating: pixel, count: count).joined())
    }

    /// A pass into the whole of `target`, with `stencil`.
    static func pass(
        into target: MetalTexture,
        stencil: MetalTexture?,
        clearColor: GPUColor?
    ) -> GPURenderPass<MetalTexture, MetalDrawable> {
        GPURenderPass(
            target: .texture(target),
            multisampledColor: nil,
            stencil: stencil,
            clearColor: clearColor,
            area: nil
        )
    }

    static let red = GPUColor(red: 1, green: 0, blue: 0, alpha: 1)
    static let transparent = GPUColor(red: 0, green: 0, blue: 0, alpha: 0)
}

/// Sets `color` as the uniform bytes, four floats.
func setUniformColor(_ color: SIMD4<Float>, on device: MetalDevice) {
    withUnsafeBytes(of: color) { device.setUniformBytes($0) }
}
#endif
