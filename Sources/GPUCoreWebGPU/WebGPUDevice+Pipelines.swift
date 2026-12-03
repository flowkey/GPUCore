#if os(WASI)
import CWebGPU
import GPUCore

/// Render pipelines, with the uniforms at group 0 and the texture slots at group 1.
extension WebGPUDevice {
    public func makePipeline(
        _ descriptor: GPUPipelineDescriptor<WebGPUShaderLibrary, WebGPUSampler>
    ) -> WebGPUPipeline? {
        let vertexBuffers = descriptor.vertexBuffers
        guard
            let colorFormat = descriptor.colorFormat.webGPUColorFormat,
            let vertexLayouts = Self.vertexLayouts(vertexBuffers),
            descriptor.sampleCount == 1 || descriptor.sampleCount == 4,
            descriptor.textureSlots.count <= Self.maximumTextureSlotCount
        else {
            return nil
        }

        let slotCount = descriptor.textureSlots.count
        let textureLayout = slotCount == 0 ? nil : makeTextureLayout(slotCount: slotCount)
        if slotCount > 0 && textureLayout == nil {
            return nil
        }

        let layouts: [WGPUBindGroupLayout?] = slotCount == 0 ? [uniformLayout] : [uniformLayout, textureLayout]
        guard let pipelineLayout = CWebGPUCreatePipelineLayout(device, layouts.count, layouts) else {
            if let textureLayout {
                wgpuBindGroupLayoutRelease(textureLayout)
            }

            return nil
        }

        defer {
            wgpuPipelineLayoutRelease(pipelineLayout)
        }

        let stepModes = vertexBuffers.map { vertexBuffer in
            vertexBuffer.stepsPerInstance ? WGPUVertexStepMode_Instance : WGPUVertexStepMode_Vertex
        }

        let attributeCounts = vertexBuffers.map { $0.attributes.count }
        let colorOutput = descriptor.colorOutput
        let pipeline = CWebGPUCreateRenderPipeline(
            device,
            pipelineLayout,
            descriptor.library.module,
            stringView(descriptor.vertexFunction),
            stringView(descriptor.fragmentFunction),
            vertexBuffers.count,
            vertexLayouts.strides,
            stepModes,
            attributeCounts,
            vertexLayouts.attributes.count,
            vertexLayouts.attributes,
            colorFormat,
            colorOutput == .premultipliedOver,
            Self.premultipliedOver,
            colorOutput == .none ? WGPUColorWriteMask_None : WGPUColorWriteMask_All,
            descriptor.stencil != nil,
            descriptor.stencil.map { Self.depthStencil($0) } ?? WGPUDepthStencilState(),
            descriptor.sampleCount == 4 ? 4 : 1
        )

        guard let pipeline else {
            if let textureLayout {
                wgpuBindGroupLayoutRelease(textureLayout)
            }

            return nil
        }

        let attachmentFormats = WebGPUAttachmentFormats(
            colorFormat: descriptor.colorFormat,
            sampleCount: descriptor.sampleCount,
            hasStencil: descriptor.stencil != nil
        )

        return WebGPUPipeline(
            pipeline,
            vertexBuffers: vertexBuffers,
            textureLayout: textureLayout,
            fixedSamplers: descriptor.textureSlots.map { $0.fixedSampler },
            attachmentFormats: attachmentFormats
        )
    }

    /// Bind group 1 holds two bindings per slot, so WebGPU's default of 16 sampled textures and 16 samplers caps it.
    static let maximumTextureSlotCount = 16

    /// Texture slot n is a filterable 2D texture at binding 2n and a filtering sampler at binding 2n + 1.
    private func makeTextureLayout(slotCount: Int) -> WGPUBindGroupLayout? {
        let bindings = (0 ..< slotCount).flatMap { Self.textureSlotBindings(UInt32(truncatingIfNeeded: $0)) }
        return CWebGPUCreateBindGroupLayout(device, bindings.count, bindings)
    }

    private static func textureSlotBindings(_ slot: UInt32) -> [WGPUBindGroupLayoutEntry] {
        var textureBinding = WGPUBindGroupLayoutEntry()
        textureBinding.binding = slot * 2
        textureBinding.visibility = WGPUShaderStage_Fragment
        textureBinding.texture.sampleType = WGPUTextureSampleType_Float
        textureBinding.texture.viewDimension = WGPUTextureViewDimension_2D

        var samplerBinding = WGPUBindGroupLayoutEntry()
        samplerBinding.binding = slot * 2 + 1
        samplerBinding.visibility = WGPUShaderStage_Fragment
        samplerBinding.sampler.type = WGPUSamplerBindingType_Filtering

        return [textureBinding, samplerBinding]
    }

    /// Source times one plus target times one minus source alpha.
    private static let premultipliedOver = WGPUBlendState(
        color: WGPUBlendComponent(
            operation: WGPUBlendOperation_Add,
            srcFactor: WGPUBlendFactor_One,
            dstFactor: WGPUBlendFactor_OneMinusSrcAlpha
        ),
        alpha: WGPUBlendComponent(
            operation: WGPUBlendOperation_Add,
            srcFactor: WGPUBlendFactor_One,
            dstFactor: WGPUBlendFactor_OneMinusSrcAlpha
        )
    )

    /// A stencil-only state on a Stencil8 attachment, read with mask 0xFF against reference 0.
    private static func depthStencil(_ stencil: GPUStencilState) -> WGPUDepthStencilState {
        var depthStencil = WGPUDepthStencilState()
        depthStencil.format = WGPUTextureFormat_Stencil8
        depthStencil.depthWriteEnabled = WGPUOptionalBool_False
        depthStencil.depthCompare = WGPUCompareFunction_Always
        depthStencil.stencilReadMask = 0xFF
        depthStencil.stencilWriteMask = UInt32(stencil.writeMask)
        depthStencil.stencilFront = face(stencil.front)
        depthStencil.stencilBack = face(stencil.back)
        return depthStencil
    }

    private static func face(_ face: GPUStencilFace) -> WGPUStencilFaceState {
        let compare = switch face.comparison {
        case .always: WGPUCompareFunction_Always
        case .notEqual: WGPUCompareFunction_NotEqual
        }

        let passOperation = switch face.passOperation {
        case .keep: WGPUStencilOperation_Keep
        case .zero: WGPUStencilOperation_Zero
        case .incrementWrap: WGPUStencilOperation_IncrementWrap
        case .decrementWrap: WGPUStencilOperation_DecrementWrap
        }

        return WGPUStencilFaceState(
            compare: compare,
            failOp: WGPUStencilOperation_Keep,
            depthFailOp: WGPUStencilOperation_Keep,
            passOp: passOperation
        )
    }
}
#endif
