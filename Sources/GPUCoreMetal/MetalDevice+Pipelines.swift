#if canImport(Metal)
import GPUCore
import Metal

/// Render pipelines and their stencil states.
extension MetalDevice {
    /// Nil for vertex buffers or texture slots Metal has no room for, and for strides that aren't positive
    /// multiples of 4.
    public func makePipeline(_ descriptor: GPUPipelineDescriptor<MetalShaderLibrary, MetalSampler>) -> MetalPipeline? {
        if descriptor.colorFormat == .stencil8 {
            return nil
        }

        guard
            descriptor.sampleCount == 1 || descriptor.sampleCount == 4,
            descriptor.vertexBuffers.count <= GPUShaderInterface.metalUniformBufferIndex,
            descriptor.vertexBuffers.allSatisfy({ Self.layoutIsValid($0) }),
            descriptor.textureSlots.count <= Self.maximumTextureSlotCount
        else {
            return nil
        }

        let library = descriptor.library.library
        guard
            let vertexFunction = library.makeFunction(name: "\(descriptor.vertexFunction)"),
            let fragmentFunction = library.makeFunction(name: "\(descriptor.fragmentFunction)")
        else {
            return nil
        }

        let metalDescriptor = MTLRenderPipelineDescriptor()
        metalDescriptor.vertexFunction = vertexFunction
        metalDescriptor.fragmentFunction = fragmentFunction
        metalDescriptor.vertexDescriptor = Self.vertexDescriptor(descriptor.vertexBuffers)
        metalDescriptor.rasterSampleCount = descriptor.sampleCount
        metalDescriptor.stencilAttachmentPixelFormat = descriptor.stencil == nil ? .invalid : .stencil8

        let colorAttachment = metalDescriptor.colorAttachments[0]
        colorAttachment?.pixelFormat = descriptor.colorFormat.metalPixelFormat
        colorAttachment?.writeMask = descriptor.colorOutput == .none ? [] : .all
        colorAttachment?.isBlendingEnabled = descriptor.colorOutput == .premultipliedOver
        colorAttachment?.sourceRGBBlendFactor = .one
        colorAttachment?.sourceAlphaBlendFactor = .one
        colorAttachment?.destinationRGBBlendFactor = .oneMinusSourceAlpha
        colorAttachment?.destinationAlphaBlendFactor = .oneMinusSourceAlpha

        guard let renderState = try? device.makeRenderPipelineState(descriptor: metalDescriptor) else {
            return nil
        }

        let stencilState = descriptor.stencil.flatMap { makeStencilState($0) }
        if descriptor.stencil != nil && stencilState == nil {
            return nil
        }

        let attachmentFormats = MetalAttachmentFormats(
            colorFormat: descriptor.colorFormat,
            sampleCount: descriptor.sampleCount,
            hasStencil: descriptor.stencil != nil
        )

        return MetalPipeline(
            renderState: renderState,
            stencilState: stencilState,
            fixedSamplers: descriptor.textureSlots.map { $0.fixedSampler },
            vertexBuffers: descriptor.vertexBuffers,
            attachmentFormats: attachmentFormats
        )
    }

    /// Vertex buffer slot n is buffer index n, and attribute location n is `[[attribute(n)]]`.
    private static func vertexDescriptor(_ layouts: [GPUVertexBufferLayout]) -> MTLVertexDescriptor {
        let descriptor = MTLVertexDescriptor()
        for (slot, layout) in layouts.enumerated() {
            let metalLayout: MTLVertexBufferLayoutDescriptor? = descriptor.layouts[slot]
            metalLayout?.stride = layout.stride
            metalLayout?.stepFunction = layout.stepsPerInstance ? .perInstance : .perVertex
            for attribute in layout.attributes {
                let metalAttribute: MTLVertexAttributeDescriptor? = descriptor.attributes[attribute.location]
                metalAttribute?.format = vertexFormat(attribute.format)
                metalAttribute?.offset = attribute.offset
                metalAttribute?.bufferIndex = slot
            }
        }

        return descriptor
    }

    /// Metal binds 16 samplers per stage on every GPU it runs on, and each texture slot takes one.
    static let maximumTextureSlotCount = 16

    /// Whether the stride is a positive multiple of 4, and each attribute lies within the stride at one of Metal's 31
    /// locations.
    ///
    /// Metal's descriptor arrays trap on any other location. An attribute past the stride would make draws read past
    /// the bytes `draw` checks the bound buffers for.
    private static func layoutIsValid(_ layout: GPUVertexBufferLayout) -> Bool {
        guard layout.stride > 0, layout.stride % 4 == 0 else {
            return false
        }

        return layout.attributes.allSatisfy { attribute in
            let lastFittingOffset = layout.stride - attributeByteCount(attribute.format)
            let offsetFits = attribute.offset >= 0 && attribute.offset <= lastFittingOffset
            return (0 ..< 31).contains(attribute.location) && offsetFits
        }
    }

    private static func attributeByteCount(_ format: GPUVertexFormat) -> Int {
        switch format {
        case .float32x2: 8
        case .float32x3: 12
        case .float32x4: 16
        case .uint32: 4
        }
    }

    private static func vertexFormat(_ format: GPUVertexFormat) -> MTLVertexFormat {
        switch format {
        case .float32x2: .float2
        case .float32x3: .float3
        case .float32x4: .float4
        case .uint32: .uint
        }
    }

    private func makeStencilState(_ stencil: GPUStencilState) -> (any MTLDepthStencilState)? {
        let descriptor = MTLDepthStencilDescriptor()
        descriptor.depthCompareFunction = .always
        descriptor.isDepthWriteEnabled = false
        descriptor.frontFaceStencil = Self.stencilDescriptor(stencil.front, writeMask: stencil.writeMask)
        descriptor.backFaceStencil = Self.stencilDescriptor(stencil.back, writeMask: stencil.writeMask)

        return device.makeDepthStencilState(descriptor: descriptor)
    }

    private static func stencilDescriptor(_ face: GPUStencilFace, writeMask: UInt8) -> MTLStencilDescriptor {
        let descriptor = MTLStencilDescriptor()
        descriptor.stencilCompareFunction = switch face.comparison {
        case .always: .always
        case .notEqual: .notEqual
        }

        descriptor.depthStencilPassOperation = switch face.passOperation {
        case .keep: .keep
        case .zero: .zero
        case .incrementWrap: .incrementWrap
        case .decrementWrap: .decrementWrap
        }

        descriptor.stencilFailureOperation = .keep
        descriptor.depthFailureOperation = .keep
        descriptor.readMask = 0xFF
        descriptor.writeMask = UInt32(writeMask)
        return descriptor
    }
}
#endif
