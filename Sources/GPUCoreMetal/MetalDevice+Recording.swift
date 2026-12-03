#if canImport(Metal)
import GPUCore
import Metal

/// The state and draws of a pass.
extension MetalDevice {
    /// Refuses a pipeline made for another color format, sample count or stencil than the pass draws with. Draws are
    /// then skipped until a pipeline that fits is set.
    public func setPipeline(_ pipeline: MetalPipeline) {
        frame?.pass?.pipeline = nil
        frame?.pass?.boundTextureSlots = []
        guard let pass = frame?.pass, pipeline.attachmentFormats == pass.attachmentFormats else {
            return
        }

        pass.encoder.setRenderPipelineState(pipeline.renderState)
        if let stencilState = pipeline.stencilState {
            pass.encoder.setDepthStencilState(stencilState)
        }

        frame?.pass?.pipeline = pipeline
    }

    public func setVertexBuffer(_ buffer: MetalBuffer, offset: Int, slot: Int) {
        let slots = 0 ..< GPUShaderInterface.metalUniformBufferIndex
        guard offset >= 0, offset % 4 == 0, offset < buffer.byteCount, slots.contains(slot) else {
            return
        }

        frame?.pass?.encoder.setVertexBuffer(buffer.buffer, offset: offset, index: slot)
        frame?.pass?.boundByteCounts[slot] = buffer.byteCount - offset
    }

    /// Binds texture slot n as texture n with sampler n.
    ///
    /// A slot with a fixed sampler samples every binding with it. A slot without one takes the binding's sampler, and
    /// stays unbound when the binding has none, so draws are skipped. Bindings beyond the pipeline's slots, textures
    /// that aren't sampled and the pass's own target are skipped. Each call unbinds the textures before it.
    public func setTextures(_ bindings: [GPUTextureBinding<MetalTexture, MetalSampler>]) {
        frame?.pass?.boundTextureSlots = []
        guard let pass = frame?.pass, let pipeline = pass.pipeline else {
            return
        }

        for (slot, (binding, fixedSampler)) in zip(bindings, pipeline.fixedSamplers).enumerated() {
            let textureCanBeSampled = binding.texture.isSampled && binding.texture !== pass.targetTexture
            guard textureCanBeSampled, let sampler = fixedSampler ?? binding.sampler else {
                continue
            }

            pass.encoder.setFragmentTexture(binding.texture.sampledTexture, index: slot)
            pass.encoder.setFragmentSamplerState(sampler.sampler, index: slot)
            frame?.pass?.boundTextureSlots.insert(slot)
        }
    }

    /// Binds `maximumUniformByteCount` bytes, zero after `bytes`, as Metal aborts a draw whose shader reads past them.
    public func setUniformBytes(_ bytes: UnsafeRawBufferPointer) {
        let byteCount = GPUShaderInterface.maximumUniformByteCount
        guard let encoder = frame?.pass?.encoder, bytes.count <= byteCount else {
            return
        }

        withUnsafeTemporaryAllocation(byteCount: byteCount, alignment: 16) { uniforms in
            uniforms.initializeMemory(as: UInt8.self, repeating: 0)
            uniforms.copyMemory(from: bytes)
            guard let baseAddress = uniforms.baseAddress else {
                return
            }

            let uniformBufferIndex = GPUShaderInterface.metalUniformBufferIndex
            encoder.setVertexBytes(baseAddress, length: byteCount, index: uniformBufferIndex)
            encoder.setFragmentBytes(baseAddress, length: byteCount, index: uniformBufferIndex)
        }
    }

    /// Clip space covers the viewport, which may reach past the pass's area. The scissor keeps draws inside the area.
    public func setViewport(_ viewport: GPUPixelRectangle) {
        let metalViewport = MTLViewport(
            originX: Double(viewport.x),
            originY: Double(viewport.y),
            width: Double(viewport.width),
            height: Double(viewport.height),
            znear: 0,
            zfar: 1
        )

        frame?.pass?.encoder.setViewport(metalViewport)
    }

    public func setScissor(_ scissor: GPUPixelRectangle) {
        guard let pass = frame?.pass else {
            return
        }

        let scissorInArea = pass.area.intersection(scissor)
        let hasPixels = scissorInArea.width > 0 && scissorInArea.height > 0
        frame?.pass?.scissorHasPixels = hasPixels
        if !hasPixels {
            return
        }

        let metalScissor = MTLScissorRect(
            x: scissorInArea.x,
            y: scissorInArea.y,
            width: scissorInArea.width,
            height: scissorInArea.height
        )

        pass.encoder.setScissorRect(metalScissor)
    }

    public func draw(vertexCount: Int, instanceCount: Int, firstVertex: Int, firstInstance: Int) {
        let (vertexEnd, vertexEndOverflowed) = firstVertex.addingReportingOverflow(vertexCount)
        let (instanceEnd, instanceEndOverflowed) = firstInstance.addingReportingOverflow(instanceCount)
        let countsAreValid = vertexCount > 0 && instanceCount > 0 && firstVertex >= 0 && firstInstance >= 0
        if !countsAreValid || vertexEndOverflowed || instanceEndOverflowed {
            return
        }

        guard
            let pass = frame?.pass,
            pass.isReadyToDraw,
            let pipeline = pass.pipeline,
            pipeline.fixedSamplers.indices.allSatisfy(pass.boundTextureSlots.contains),
            Self.buffersHold(pass: pass, pipeline: pipeline, vertexEnd: vertexEnd, instanceEnd: instanceEnd)
        else {
            return
        }

        pass.encoder.drawPrimitives(
            type: .triangle,
            vertexStart: firstVertex,
            vertexCount: vertexCount,
            instanceCount: instanceCount,
            baseInstance: firstInstance
        )
    }

    /// Whether every vertex buffer of the pipeline is bound and holds `stride` times the vertices or instances read.
    private static func buffersHold(
        pass: MetalPass,
        pipeline: MetalPipeline,
        vertexEnd: Int,
        instanceEnd: Int
    ) -> Bool {
        for (slot, layout) in pipeline.vertexBuffers.enumerated() {
            let end = layout.stepsPerInstance ? instanceEnd : vertexEnd
            let (byteCount, overflowed) = layout.stride.multipliedReportingOverflow(by: end)
            if overflowed || slot >= pass.boundByteCounts.count {
                return false
            }

            guard let boundByteCount = pass.boundByteCounts[slot], byteCount <= boundByteCount else {
                return false
            }
        }

        return true
    }
}
#endif
