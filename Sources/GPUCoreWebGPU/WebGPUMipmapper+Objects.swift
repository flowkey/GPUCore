#if os(WASI)
import CWebGPU
import GPUCore

/// The objects the mipmapper draws with.
extension WebGPUMipmapper {
    /// The pipeline drawing into levels of `format`. Nil for a format without one.
    func pipeline(for format: GPUTextureFormat) -> WGPURenderPipeline? {
        if let formatPipeline = pipelines.first(where: { $0.format == format }) {
            return formatPipeline.pipeline
        }

        guard
            let webGPUFormat = format.webGPUColorFormat,
            let pipeline = CWebGPUCreateRenderPipeline(
                device,
                pipelineLayout,
                module,
                stringView("fullScreen"),
                stringView("sampled"),
                0,
                [],
                [],
                [],
                0,
                [],
                webGPUFormat,
                false,
                WGPUBlendState(),
                WGPUColorWriteMask_All,
                false,
                WGPUDepthStencilState(),
                1
            )
        else {
            return nil
        }

        pipelines.append((format, pipeline))
        return pipeline
    }

    static func makeLayout(device: WGPUDevice) -> WGPUBindGroupLayout? {
        var sourceBinding = WGPUBindGroupLayoutEntry()
        sourceBinding.binding = 0
        sourceBinding.visibility = WGPUShaderStage_Fragment
        sourceBinding.texture.sampleType = WGPUTextureSampleType_Float
        sourceBinding.texture.viewDimension = WGPUTextureViewDimension_2D

        var samplerBinding = WGPUBindGroupLayoutEntry()
        samplerBinding.binding = 1
        samplerBinding.visibility = WGPUShaderStage_Fragment
        samplerBinding.sampler.type = WGPUSamplerBindingType_Filtering

        let bindings = [sourceBinding, samplerBinding]
        return CWebGPUCreateBindGroupLayout(device, bindings.count, bindings)
    }

    /// Nil without a bind group layout.
    static func makePipelineLayout(device: WGPUDevice, layout: WGPUBindGroupLayout?) -> WGPUPipelineLayout? {
        guard let layout else {
            return nil
        }

        let layouts: [WGPUBindGroupLayout?] = [layout]
        return CWebGPUCreatePipelineLayout(device, layouts.count, layouts)
    }

    static func makeSampler(device: WGPUDevice) -> WGPUSampler? {
        var descriptor = WGPUSamplerDescriptor()
        descriptor.addressModeU = WGPUAddressMode_ClampToEdge
        descriptor.addressModeV = WGPUAddressMode_ClampToEdge
        descriptor.addressModeW = WGPUAddressMode_ClampToEdge
        descriptor.magFilter = WGPUFilterMode_Linear
        descriptor.minFilter = WGPUFilterMode_Linear
        descriptor.mipmapFilter = WGPUMipmapFilterMode_Nearest
        descriptor.lodMaxClamp = 32
        descriptor.maxAnisotropy = 1

        return wgpuDeviceCreateSampler(device, &descriptor)
    }

    static func release(
        module: WGPUShaderModule?,
        layout: WGPUBindGroupLayout?,
        pipelineLayout: WGPUPipelineLayout?,
        sampler: WGPUSampler?
    ) {
        if let sampler {
            wgpuSamplerRelease(sampler)
        }

        if let pipelineLayout {
            wgpuPipelineLayoutRelease(pipelineLayout)
        }

        if let layout {
            wgpuBindGroupLayoutRelease(layout)
        }

        if let module {
            wgpuShaderModuleRelease(module)
        }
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
