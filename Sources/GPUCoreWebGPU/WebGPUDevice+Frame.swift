#if os(WASI)
import CWebGPU
import GPUCore

/// What a frame holds between `beginFrame` and `endFrame`.
struct WebGPUFrame {
    var encoder: WGPUCommandEncoder
    var drawable: WebGPUDrawable?
    var surface: WebGPUSurface?
    var pass: WebGPUPass?
    /// The uniform block the frame fills now, an index into `uniformBlocks`.
    var uniformBlockIndex: Int
}

/// The pass being recorded.
struct WebGPUPass {
    var encoder: WGPURenderPassEncoder
    /// The pixels the pass draws into, which scissors are clipped to.
    var area: GPUPixelRectangle
    var attachmentFormats: WebGPUAttachmentFormats
    /// The texture the pass draws into, which its draws can't sample. Nil for a drawable.
    let targetTexture: WebGPUTexture?

    /// Nil until a pipeline that fits the pass's attachments is set.
    var pipeline: WebGPUPipeline?
    /// Per vertex buffer slot, the bytes from the bound offset to the buffer's end. Nil for a slot without a buffer.
    var boundByteCounts = [Int?](repeating: nil, count: Int(CWEBGPU_MAXIMUM_VERTEX_BUFFERS))
    /// The texture slots of the bind group set since the pipeline, 0 while there is none.
    var boundTextureSlotCount = 0

    init(
        encoder: WGPURenderPassEncoder,
        area: GPUPixelRectangle,
        attachmentFormats: WebGPUAttachmentFormats,
        targetTexture: WebGPUTexture?
    ) {
        self.encoder = encoder
        self.area = area
        self.attachmentFormats = attachmentFormats
        self.targetTexture = targetTexture
    }
}

/// The frame and its passes.
extension WebGPUDevice {
    public func beginFrame() throws(GPUError) {
        if frame != nil {
            throw .invalidUse
        }

        guard let encoder = wgpuDeviceCreateCommandEncoder(device, nil) else {
            throw .outOfMemory
        }

        runFinishedActions()
        frame = WebGPUFrame(encoder: encoder, drawable: nil, surface: nil, pass: nil, uniformBlockIndex: 0)
    }

    /// Throws `invalidUse` when an attachment doesn't fit the target.
    ///
    /// A texture target is a single-sampled color texture that is both sampled and a render target. A multisampled
    /// color has 4 samples and the target's size and format. A stencil is `stencil8`, of the target's size, with as
    /// many samples as the color it draws with.
    public func beginPass(_ pass: GPURenderPass<WebGPUTexture, WebGPUDrawable>) throws(GPUError) {
        let (targetView, targetSize, targetFormat) = Self.attachment(of: pass.target)
        let colorSampleCount = pass.multisampledColor == nil ? 1 : 4
        guard
            let encoder = frame?.encoder,
            frame?.pass == nil,
            let targetView,
            Self.attachmentFits(pass.multisampledColor, size: targetSize, format: targetFormat, sampleCount: 4),
            Self.attachmentFits(pass.stencil, size: targetSize, format: .stencil8, sampleCount: colorSampleCount)
        else {
            throw .invalidUse
        }

        let multisampledView = pass.multisampledColor?.attachmentView
        let colorAttachment = Self.colorAttachment(
            view: multisampledView ?? targetView,
            resolveTarget: multisampledView == nil ? nil : targetView,
            clearColor: pass.clearColor
        )

        let stencilView = pass.stencil?.attachmentView
        var stencil = WGPURenderPassDepthStencilAttachment()
        stencil.view = stencilView
        stencil.stencilLoadOp = WGPULoadOp_Clear
        stencil.stencilStoreOp = WGPUStoreOp_Discard
        stencil.stencilClearValue = 0
        // The browser's bridge reads the depth clear value even without a depth aspect, and refuses NaN.
        stencil.depthClearValue = 0

        guard let passEncoder = CWebGPUBeginRenderPass(encoder, colorAttachment, stencilView != nil, stencil) else {
            throw .outOfMemory
        }

        let wholeTarget = GPUPixelRectangle(x: 0, y: 0, width: targetSize.width, height: targetSize.height)
        let area = pass.area.map { wholeTarget.intersection($0) } ?? wholeTarget
        let attachmentFormats = WebGPUAttachmentFormats(
            colorFormat: targetFormat,
            sampleCount: colorSampleCount,
            hasStencil: pass.stencil != nil
        )

        let targetTexture: WebGPUTexture? = switch pass.target {
        case .texture(let texture): texture
        case .drawable: nil
        }

        frame?.pass = WebGPUPass(
            encoder: passEncoder,
            area: area,
            attachmentFormats: attachmentFormats,
            targetTexture: targetTexture
        )

        setViewport(wholeTarget)
        setScissor(area)
        bindUniformSlot(of: UnsafeRawBufferPointer(start: nil, count: 0))
    }

    private static func colorAttachment(
        view: WGPUTextureView,
        resolveTarget: WGPUTextureView?,
        clearColor: GPUColor?
    ) -> WGPURenderPassColorAttachment {
        var colorAttachment = WGPURenderPassColorAttachment()
        colorAttachment.view = view
        colorAttachment.resolveTarget = resolveTarget
        colorAttachment.depthSlice = WGPU_DEPTH_SLICE_UNDEFINED
        // A multisampled color is always cleared, because it is discarded at the end of every pass.
        colorAttachment.loadOp = clearColor == nil && resolveTarget == nil ? WGPULoadOp_Load : WGPULoadOp_Clear
        colorAttachment.storeOp = resolveTarget == nil ? WGPUStoreOp_Store : WGPUStoreOp_Discard
        if let clearColor {
            colorAttachment.clearValue = WGPUColor(
                r: clearColor.red,
                g: clearColor.green,
                b: clearColor.blue,
                a: clearColor.alpha
            )
        }

        return colorAttachment
    }

    public func endPass() {
        guard let pass = frame?.pass else {
            return
        }

        wgpuRenderPassEncoderEnd(pass.encoder)
        wgpuRenderPassEncoderRelease(pass.encoder)
        frame?.pass = nil
    }

    /// Writes the frame's uniforms, submits it and presents its drawable.
    ///
    /// In a browser the canvas presents at the end of the task, and the bridge has no present call.
    public func endFrame() throws(GPUError) {
        guard let frame, frame.pass == nil else {
            throw .invalidUse
        }

        self.frame = nil
        for block in uniformBlocks {
            block.write(to: queue)
        }

        submit(frame.encoder)
        submittedSerial &+= 1
        reportFinish(ofSerial: submittedSerial)
    }
}
#endif
