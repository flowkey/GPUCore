#if os(WASI)
import CWebGPU
import GPUCore

/// The state and draws of a pass.
extension WebGPUDevice {
    /// Refuses a pipeline made for another color format, sample count or stencil than the pass draws with. Draws are
    /// then skipped until a pipeline that fits is set.
    public func setPipeline(_ pipeline: WebGPUPipeline) {
        frame?.pass?.pipeline = nil
        frame?.pass?.boundTextureSlotCount = 0
        guard let pass = frame?.pass, pipeline.attachmentFormats == pass.attachmentFormats else {
            return
        }

        wgpuRenderPassEncoderSetPipeline(pass.encoder, pipeline.pipeline)
        frame?.pass?.pipeline = pipeline
    }

    /// Binds `buffer` from `offset`, a multiple of 4, to a slot below 8, WebGPU's default `maxVertexBuffers`.
    public func setVertexBuffer(_ buffer: WebGPUBuffer, offset: Int, slot: Int) {
        guard
            let encoder = frame?.pass?.encoder,
            offset % 4 == 0,
            offset < buffer.byteCount,
            let byteOffset = UInt64(exactly: offset),
            let slotIndex = UInt32(exactly: slot),
            slotIndex < CWEBGPU_MAXIMUM_VERTEX_BUFFERS
        else {
            return
        }

        wgpuRenderPassEncoderSetVertexBuffer(encoder, slotIndex, buffer.buffer, byteOffset, WGPU_WHOLE_SIZE)
        frame?.pass?.boundByteCounts[slot] = buffer.byteCount - offset
    }

    /// Makes bind group 1, with texture n at binding 2n and its sampler at 2n + 1.
    ///
    /// A slot with a fixed sampler samples every binding with it. A slot without one takes the binding's sampler.
    /// Bindings beyond the pipeline's slots are ignored. Nothing is bound unless every slot has a sampler and a
    /// sampled texture other than the pass's target, and draws are skipped until there is.
    public func setTextures(_ textureBindings: [GPUTextureBinding<WebGPUTexture, WebGPUSampler>]) {
        frame?.pass?.boundTextureSlotCount = 0
        guard let pass = frame?.pass, let pipeline = pass.pipeline, let layout = pipeline.textureLayout else {
            return
        }

        let bindingsInSlots = textureBindings.prefix(pipeline.fixedSamplers.count)
        let samplers = zip(bindingsInSlots, pipeline.fixedSamplers).compactMap { $1 ?? $0.sampler }
        let texturesCanBeSampled = bindingsInSlots.allSatisfy {
            $0.texture.isSampled && $0.texture !== pass.targetTexture
        }

        if samplers.count < pipeline.fixedSamplers.count || !texturesCanBeSampled {
            return
        }

        let bindings = samplers.indices.flatMap { slot in
            Self.slotBindings(slot: slot, view: bindingsInSlots[slot].texture.view, sampler: samplers[slot].sampler)
        }

        guard let bindGroup = CWebGPUCreateBindGroup(device, layout, bindings.count, bindings) else {
            return
        }

        wgpuRenderPassEncoderSetBindGroup(pass.encoder, 1, bindGroup, 0, nil)
        wgpuBindGroupRelease(bindGroup)
        frame?.pass?.boundTextureSlotCount = samplers.count
    }

    /// The texture and sampler bindings of bind group 1 for one slot.
    private static func slotBindings(
        slot: Int,
        view: WGPUTextureView,
        sampler: WGPUSampler
    ) -> [WGPUBindGroupEntry] {
        let binding = UInt32(truncatingIfNeeded: slot) * 2

        var textureBinding = WGPUBindGroupEntry()
        textureBinding.binding = binding
        textureBinding.textureView = view

        var samplerBinding = WGPUBindGroupEntry()
        samplerBinding.binding = binding + 1
        samplerBinding.sampler = sampler

        return [textureBinding, samplerBinding]
    }

    /// Skips a viewport outside the bounds WebGPU accepts, which would invalidate the whole pass.
    ///
    /// With M the largest texture size, x and y are at least -2M, the width and height at most M, and the right and
    /// bottom edges at most 2M - 1.
    public func setViewport(_ viewport: GPUPixelRectangle) {
        let limit = maximumTextureSize
        let sizeIsValid = (0 ... limit).contains(viewport.width) && (0 ... limit).contains(viewport.height)
        guard
            let encoder = frame?.pass?.encoder,
            sizeIsValid,
            (-2 * limit ... 2 * limit - 1 - viewport.width).contains(viewport.x),
            (-2 * limit ... 2 * limit - 1 - viewport.height).contains(viewport.y)
        else {
            return
        }

        wgpuRenderPassEncoderSetViewport(
            encoder,
            Float(viewport.x),
            Float(viewport.y),
            Float(viewport.width),
            Float(viewport.height),
            0,
            1
        )
    }

    /// Sets the scissor, clipped to the pass's area. An empty scissor is valid in WebGPU, and draws nothing.
    public func setScissor(_ scissor: GPUPixelRectangle) {
        guard let pass = frame?.pass else {
            return
        }

        let scissorInArea = pass.area.intersection(scissor)
        wgpuRenderPassEncoderSetScissorRect(
            pass.encoder,
            UInt32(clamping: scissorInArea.x),
            UInt32(clamping: scissorInArea.y),
            UInt32(clamping: scissorInArea.width),
            UInt32(clamping: scissorInArea.height)
        )
    }

    /// Skips a draw without a pipeline or its textures, and one that reads past a bound vertex buffer.
    public func draw(vertexCount: Int, instanceCount: Int, firstVertex: Int, firstInstance: Int) {
        let (vertexEnd, vertexEndOverflowed) = firstVertex.addingReportingOverflow(vertexCount)
        let (instanceEnd, instanceEndOverflowed) = firstInstance.addingReportingOverflow(instanceCount)
        let endsOverflow = vertexEndOverflowed || instanceEndOverflowed
        let endsFit = UInt32(exactly: vertexEnd) != nil && UInt32(exactly: instanceEnd) != nil
        if vertexCount <= 0 || instanceCount <= 0 || endsOverflow || !endsFit {
            return
        }

        guard
            let pass = frame?.pass,
            let pipeline = pass.pipeline,
            pass.boundTextureSlotCount == pipeline.fixedSamplers.count,
            Self.buffersHold(pass: pass, pipeline: pipeline, vertexEnd: vertexEnd, instanceEnd: instanceEnd),
            let vertices = UInt32(exactly: vertexCount),
            let instances = UInt32(exactly: instanceCount),
            let firstVertex = UInt32(exactly: firstVertex),
            let firstInstance = UInt32(exactly: firstInstance)
        else {
            return
        }

        wgpuRenderPassEncoderDraw(pass.encoder, vertices, instances, firstVertex, firstInstance)
    }

    /// Whether every vertex buffer of the pipeline is bound and holds `stride` times the vertices or instances read.
    private static func buffersHold(
        pass: WebGPUPass,
        pipeline: WebGPUPipeline,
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
