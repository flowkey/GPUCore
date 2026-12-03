#if os(WASI)
import CWebGPU
import GPUCore

/// Draws each mipmap level from the one before it, which WebGPU has no call for.
final class WebGPUMipmapper {
    let device: WGPUDevice
    let module: WGPUShaderModule
    /// The level drawn from at binding 0, and a linear sampler at binding 1.
    let layout: WGPUBindGroupLayout
    let pipelineLayout: WGPUPipelineLayout
    let sampler: WGPUSampler

    /// One pipeline per color format, made when a texture of that format first needs it.
    var pipelines: [(format: GPUTextureFormat, pipeline: WGPURenderPipeline)] = []

    /// A triangle over the whole level, sampling the level before it.
    static let shaders: StaticString = """
        struct Corner {
            @builtin(position) position: vec4f,
            @location(0) coordinate: vec2f,
        };

        @group(0) @binding(0) var source: texture_2d<f32>;
        @group(0) @binding(1) var sourceSampler: sampler;

        @vertex fn fullScreen(@builtin(vertex_index) index: u32) -> Corner {
            let corner = vec2f(f32((index << 1u) & 2u), f32(index & 2u));
            return Corner(vec4f(corner * 2.0 - 1.0, 0.0, 1.0), vec2f(corner.x, 1.0 - corner.y));
        }

        @fragment fn sampled(corner: Corner) -> @location(0) vec4f {
            return textureSample(source, sourceSampler, corner.coordinate);
        }
        """

    /// Nil when the device refuses the shaders, the layouts or the sampler.
    init?(device: WGPUDevice) {
        let module = CWebGPUCreateShaderModule(device, stringView(Self.shaders))
        let layout = Self.makeLayout(device: device)
        let pipelineLayout = Self.makePipelineLayout(device: device, layout: layout)
        let sampler = Self.makeSampler(device: device)
        guard let module, let layout, let pipelineLayout, let sampler else {
            Self.release(module: module, layout: layout, pipelineLayout: pipelineLayout, sampler: sampler)
            return nil
        }

        self.device = device
        self.module = module
        self.layout = layout
        self.pipelineLayout = pipelineLayout
        self.sampler = sampler
    }

    deinit {
        for formatPipeline in pipelines {
            wgpuRenderPipelineRelease(formatPipeline.pipeline)
        }

        Self.release(module: module, layout: layout, pipelineLayout: pipelineLayout, sampler: sampler)
    }

    /// Encodes one pass per level after the first of `texture`, each drawing from the level before it.
    func encodeMipmaps(of texture: WebGPUTexture, into encoder: WGPUCommandEncoder) {
        guard let pipeline = pipeline(for: texture.format) else {
            return
        }

        guard let format = texture.format.webGPUFormat else {
            return
        }

        for level in 1 ..< UInt32(clamping: texture.mipLevelCount) {
            encodeLevel(level, of: texture.texture, format: format, pipeline: pipeline, into: encoder)
        }
    }

    private func encodeLevel(
        _ level: UInt32,
        of texture: WGPUTexture,
        format: WGPUTextureFormat,
        pipeline: WGPURenderPipeline,
        into encoder: WGPUCommandEncoder
    ) {
        let sourceView = levelView(of: texture, format: format, firstLevel: level - 1, levelCount: 1)
        let targetView = levelView(of: texture, format: format, firstLevel: level, levelCount: 1)
        defer {
            if let sourceView {
                wgpuTextureViewRelease(sourceView)
            }

            if let targetView {
                wgpuTextureViewRelease(targetView)
            }
        }

        guard let sourceView, let targetView else {
            return
        }

        var sourceBinding = WGPUBindGroupEntry()
        sourceBinding.binding = 0
        sourceBinding.textureView = sourceView

        var samplerBinding = WGPUBindGroupEntry()
        samplerBinding.binding = 1
        samplerBinding.sampler = sampler

        let bindings = [sourceBinding, samplerBinding]
        guard let bindGroup = CWebGPUCreateBindGroup(device, layout, bindings.count, bindings) else {
            return
        }

        defer {
            wgpuBindGroupRelease(bindGroup)
        }

        guard let pass = CWebGPUBeginRenderPass(encoder, Self.attachment(targetView), false, .init()) else {
            return
        }

        wgpuRenderPassEncoderSetPipeline(pass, pipeline)
        wgpuRenderPassEncoderSetBindGroup(pass, 0, bindGroup, 0, nil)
        wgpuRenderPassEncoderDraw(pass, 3, 1, 0, 0)
        wgpuRenderPassEncoderEnd(pass)
        wgpuRenderPassEncoderRelease(pass)
    }

    private static func attachment(_ view: WGPUTextureView) -> WGPURenderPassColorAttachment {
        var color = WGPURenderPassColorAttachment()
        color.view = view
        color.depthSlice = WGPU_DEPTH_SLICE_UNDEFINED
        color.loadOp = WGPULoadOp_Clear
        color.storeOp = WGPUStoreOp_Store
        return color
    }
}

extension WebGPUDevice {
    /// Draws the levels in a command buffer of its own, submitted at once so it runs in call order.
    public func generateMipmaps(of texture: WebGPUTexture) {
        if texture.mipLevelCount <= 1 || !texture.isSampled {
            return
        }

        if mipmapper == nil {
            mipmapper = WebGPUMipmapper(device: device)
        }

        guard let mipmapper, let encoder = wgpuDeviceCreateCommandEncoder(device, nil) else {
            return
        }

        mipmapper.encodeMipmaps(of: texture, into: encoder)
        submit(encoder)
    }
}
#endif
