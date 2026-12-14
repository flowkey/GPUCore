#if os(Android) || os(Linux)
import CVulkan
import GPUCore

/// The target, bound state and bound inputs of the pass being recorded.
struct VulkanPassState {
    /// The size of the target the client draws, before any rotation of the drawable.
    var width: Int
    var height: Int
    var quarterTurns: Int
    var area: GPUPixelRectangle
    /// The render pass a pipeline must have been made against to draw in this pass.
    var renderPassKey: VulkanRenderPassKey
    /// The texture the pass draws into, which its draws can't sample. Nil for a drawable.
    var targetTexture: VulkanTexture?

    var pipeline: VulkanPipeline?
    /// Whether the last `setTextures` since the pipeline was set bound every slot.
    var texturesAreBound: Bool
    /// The bytes from each vertex buffer slot's offset to the end of its buffer.
    var boundByteCounts: [Int: Int]
}

extension VulkanDevice {
    /// The frame's slot while a pass is being recorded, and nil otherwise.
    var passSlot: VulkanFrameSlot? { frame?.pass == nil ? nil : frame?.slot }

    public func beginPass(_ pass: GPURenderPass<VulkanTexture, VulkanDrawable>) throws(GPUError) {
        guard let slot = frame?.slot, frame?.pass == nil, let target = VulkanPassTarget(pass.target) else {
            throw .invalidUse
        }

        if let drawable = target.drawable, drawable !== frame?.drawable {
            throw .invalidUse
        }

        let attachments = try attachments(of: pass, target: target)
        let fullArea = GPUPixelRectangle(x: 0, y: 0, width: target.width, height: target.height)
        let area = (pass.area ?? fullArea).intersection(fullArea)
        if area.width <= 0 || area.height <= 0 {
            throw .invalidUse
        }

        // A multisampled pass never loads, because the multisampled color holds nothing between passes.
        let multisampledColor = attachments.multisampledColor
        let loadsTarget = pass.clearColor == nil && multisampledColor == nil
        let key = VulkanRenderPassKey(
            format: target.format,
            isMultisampled: multisampledColor != nil,
            hasStencil: attachments.stencil != nil,
            clearsColor: pass.clearColor != nil,
            initialLayout: loadsTarget ? target.layout : VK_IMAGE_LAYOUT_UNDEFINED,
            finalLayout: target.finalLayout
        )

        // The render pass's attachment order: the color drawn into, the stencil, then the target a color resolves into.
        let colorView = multisampledColor?.view ?? target.view
        let stencilViews = [attachments.stencil?.view].compactMap { $0 }
        let resolveViews = multisampledColor == nil ? [] : [target.view]
        let views = [colorView] + stencilViews + resolveViews
        guard
            let renderPass = renderPass(key),
            let framebuffer = framebuffer(
                of: views,
                attachments: attachments,
                target: target,
                renderPass: renderPass,
                slot: slot
            )
        else {
            throw .outOfMemory
        }

        let clearColor = pass.clearColor ?? GPUColor(red: 0, green: 0, blue: 0, alpha: 0)
        let red = Float(clearColor.red)
        let green = Float(clearColor.green)
        let blue = Float(clearColor.blue)
        let alpha = Float(clearColor.alpha)

        var colorClear = VkClearValue()
        colorClear.color = VkClearColorValue(float32: (red, green, blue, alpha))

        var stencilClear = VkClearValue()
        stencilClear.depthStencil = VkClearDepthStencilValue(depth: 0, stencil: 0)

        // Indexed by attachment, and only the first color and the stencil are cleared, so one order fits every pass.
        let clearValues = [colorClear, stencilClear, colorClear]
        let quarterTurns = target.quarterTurns
        let renderArea = Self.turned(area, width: target.width, height: target.height, quarterTurns: quarterTurns)
        CVulkanBeginRenderPass(
            context.functions.vkCmdBeginRenderPass,
            slot.commandBuffer,
            renderPass,
            framebuffer,
            renderArea,
            UInt32(clamping: views.count),
            clearValues,
            VK_SUBPASS_CONTENTS_INLINE
        )

        let pipelineKey = VulkanRenderPassKey.forPipelines(
            format: key.format,
            isMultisampled: key.isMultisampled,
            hasStencil: key.hasStencil
        )

        slot.retained.append(contentsOf: [multisampledColor, attachments.stencil, target.texture].compactMap { $0 })
        target.finishPass()
        frame?.pass = VulkanPassState(
            width: target.width,
            height: target.height,
            quarterTurns: quarterTurns,
            area: area,
            renderPassKey: pipelineKey,
            targetTexture: target.texture,
            pipeline: nil,
            texturesAreBound: false,
            boundByteCounts: [:]
        )

        // Mali drivers crash on a draw whose push constants were never set, so every pass starts with zeros.
        setUniformBytes(UnsafeRawBufferPointer(start: nil, count: 0))
        setViewport(fullArea)
        setScissor(area)
    }

    /// Binds `pipeline`, which must have been made for the pass's color format, sample count and stencil.
    ///
    /// A refused pipeline unbinds the one before, so draws are skipped until a pipeline that fits is set. Either way
    /// the textures are unbound until `setTextures` binds them for the new pipeline.
    public func setPipeline(_ pipeline: VulkanPipeline) {
        guard let slot = passSlot, let pass = frame?.pass else {
            return
        }

        frame?.pass?.pipeline = nil
        frame?.pass?.texturesAreBound = false
        if pipeline.renderPassKey != pass.renderPassKey {
            return
        }

        context.functions.vkCmdBindPipeline(slot.commandBuffer, VK_PIPELINE_BIND_POINT_GRAPHICS, pipeline.pipeline)
        slot.retained.append(pipeline)
        frame?.pass?.pipeline = pipeline
    }

    public func endPass() {
        guard let slot = passSlot else {
            return
        }

        context.functions.vkCmdEndRenderPass(slot.commandBuffer)
        frame?.pass = nil
    }
}
#endif
