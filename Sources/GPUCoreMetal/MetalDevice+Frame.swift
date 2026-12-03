#if canImport(Metal)
import GPUCore
import Metal
import QuartzCore

/// What a frame holds between `beginFrame` and `endFrame`.
struct MetalFrame {
    var commandBuffer: any MTLCommandBuffer
    var drawable: MetalDrawable?
    var pass: MetalPass?
}

/// The pass being recorded.
struct MetalPass {
    var encoder: any MTLRenderCommandEncoder
    /// The pixels the pass draws into, which scissors are clipped to.
    var area: GPUPixelRectangle
    var attachmentFormats: MetalAttachmentFormats
    /// The texture the pass draws into, which its draws can't sample. Nil for a drawable.
    let targetTexture: MetalTexture?
    /// Nil until a pipeline that fits the pass's attachments is set.
    var pipeline: MetalPipeline? = nil
    /// Whether the scissor leaves any pixels. Metal refuses an empty scissor, so draws are skipped instead.
    var scissorHasPixels: Bool
    /// The bytes from each vertex buffer slot's offset to its buffer's end, nil while the slot is unbound.
    var boundByteCounts = [Int?](repeating: nil, count: GPUShaderInterface.metalUniformBufferIndex)
    /// The texture slots bound with a texture and a sampler since the pipeline was set.
    var boundTextureSlots: Set<Int> = []

    var isReadyToDraw: Bool { pipeline != nil && scissorHasPixels }
}

/// Surfaces, and the frame with its passes.
extension MetalDevice {
    public func pixelSize(of layer: CAMetalLayer) -> GPUPixelSize? {
        let width = Int(exactly: (layer.bounds.width * layer.contentsScale).rounded())
        let height = Int(exactly: (layer.bounds.height * layer.contentsScale).rounded())
        guard let width, let height, width > 0, height > 0 else {
            return nil
        }

        return GPUPixelSize(width: width, height: height)
    }

    /// Drawables are retained by the frames presenting them, so waiting for every frame lets the layer go.
    public func releaseSurface(_ layer: CAMetalLayer) {
        waitUntilIdle()
    }

    /// The waiting actions run first, so one that begins a frame makes this call throw `invalidUse`.
    public func beginFrame() throws(GPUError) {
        if framesInFlight.count >= Self.frameSlotCount, let oldest = framesInFlight.first {
            oldest.commandBuffer.waitUntilCompleted()
        }

        collectFinishedFrames()
        guard frame == nil else {
            throw .invalidUse
        }

        if isDeviceLost {
            throw .deviceLost
        }

        guard let commandBuffer = queue.makeCommandBuffer() else {
            throw .outOfMemory
        }

        frame = MetalFrame(commandBuffer: commandBuffer, drawable: nil, pass: nil)
    }

    /// Gives the layer this device and the BGRA8 format, the only one GPUCore draws drawables in.
    ///
    /// Throws `surfaceUnavailable` when the layer has no drawable within a second.
    public func nextDrawable(of layer: CAMetalLayer, size: GPUPixelSize) throws(GPUError) -> MetalDrawable {
        guard let frame, frame.drawable == nil, size.width > 0, size.height > 0 else {
            throw .invalidUse
        }

        if layer.device !== device {
            layer.device = device
        }

        if layer.pixelFormat != .bgra8Unorm {
            layer.pixelFormat = .bgra8Unorm
        }

        let drawableSize = CGSize(width: size.width, height: size.height)
        if layer.drawableSize != drawableSize {
            layer.drawableSize = drawableSize
        }

        guard let metalDrawable = layer.nextDrawable() else {
            throw .surfaceUnavailable
        }

        let drawable = MetalDrawable(metalDrawable, format: .bgra8Unorm)
        self.frame?.drawable = drawable
        return drawable
    }

    /// Throws `invalidUse` when an attachment doesn't fit the target or the others.
    ///
    /// A multisampled color is always cleared, because a memoryless one can't be loaded. Its resolve then replaces
    /// the whole target, even with no clear color or with an area.
    public func beginPass(_ pass: GPURenderPass<MetalTexture, MetalDrawable>) throws(GPUError) {
        guard let commandBuffer = frame?.commandBuffer, frame?.pass == nil, Self.attachmentsFit(pass) else {
            throw .invalidUse
        }

        let targetTexture = switch pass.target {
        case .texture(let texture): texture.texture
        case .drawable(let drawable): drawable.drawable.texture
        }

        let isMultisampled = pass.multisampledColor != nil
        let clearColor = pass.clearColor ?? GPUColor(red: 0, green: 0, blue: 0, alpha: 0)
        let descriptor = MTLRenderPassDescriptor()

        let colorAttachment = descriptor.colorAttachments[0]
        colorAttachment?.texture = pass.multisampledColor?.texture ?? targetTexture
        colorAttachment?.resolveTexture = isMultisampled ? targetTexture : nil
        colorAttachment?.loadAction = pass.clearColor == nil && !isMultisampled ? .load : .clear
        colorAttachment?.storeAction = isMultisampled ? .multisampleResolve : .store
        colorAttachment?.clearColor = MTLClearColor(
            red: clearColor.red,
            green: clearColor.green,
            blue: clearColor.blue,
            alpha: clearColor.alpha
        )

        let stencilAttachment: MTLRenderPassStencilAttachmentDescriptor? = descriptor.stencilAttachment
        stencilAttachment?.texture = pass.stencil?.texture
        stencilAttachment?.loadAction = .clear
        stencilAttachment?.storeAction = .dontCare
        stencilAttachment?.clearStencil = 0

        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else {
            throw .outOfMemory
        }

        encoder.setFrontFacing(.counterClockwise)
        encoder.setCullMode(.none)

        let wholeTarget = GPUPixelRectangle(x: 0, y: 0, width: targetTexture.width, height: targetTexture.height)
        let area = pass.area.map { wholeTarget.intersection($0) } ?? wholeTarget
        frame?.pass = MetalPass(
            encoder: encoder,
            area: area,
            attachmentFormats: Self.attachmentFormats(of: pass),
            targetTexture: Self.targetTexture(of: pass),
            scissorHasPixels: true
        )

        setViewport(wholeTarget)
        setScissor(area)
        // Metal aborts a draw whose shaders read uniforms that were never set.
        setUniformBytes(UnsafeRawBufferPointer(start: nil, count: 0))
    }

    private static func targetTexture(of pass: GPURenderPass<MetalTexture, MetalDrawable>) -> MetalTexture? {
        switch pass.target {
        case .texture(let texture): texture
        case .drawable: nil
        }
    }

    public func endPass() {
        frame?.pass?.encoder.endEncoding()
        frame?.pass = nil
    }

    public func endFrame() throws(GPUError) {
        guard let frame, frame.pass == nil else {
            throw .invalidUse
        }

        self.frame = nil
        let transferCommandBuffer = commitTransfers()
        if let drawable = frame.drawable {
            frame.commandBuffer.present(drawable.drawable)
        }

        frame.commandBuffer.commit()
        submittedSerial &+= 1
        let frameInFlight = MetalFrameInFlight(
            serial: submittedSerial,
            commandBuffer: frame.commandBuffer,
            transferCommandBuffer: transferCommandBuffer
        )

        framesInFlight.append(frameInFlight)
    }
}
#endif
