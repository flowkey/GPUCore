#if os(Android) || os(Linux)
import CVulkan
import GPUCore

/// What makes two render passes differ.
///
/// Every variant has the same attachments and dependencies for its format, sample count and stencil, so they are all
/// compatible, and a pipeline made against one draws in any of them.
struct VulkanRenderPassKey: Hashable {
    var format: VkFormat
    var isMultisampled: Bool
    var hasStencil: Bool
    var clearsColor: Bool
    /// The target's layout before the pass, which it loads unless it clears.
    var initialLayout: VkImageLayout
    /// The target's layout after the pass, for sampling, presenting or drawing into again.
    var finalLayout: VkImageLayout

    /// The variant pipelines are made against.
    static func forPipelines(format: VkFormat, isMultisampled: Bool, hasStencil: Bool) -> VulkanRenderPassKey {
        VulkanRenderPassKey(
            format: format,
            isMultisampled: isMultisampled,
            hasStencil: hasStencil,
            clearsColor: true,
            initialLayout: VK_IMAGE_LAYOUT_UNDEFINED,
            finalLayout: VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL
        )
    }
}

extension VulkanDevice {
    /// The render pass of `key`, made on first use.
    ///
    /// Its attachments are the color, then the stencil when there is one, then the target the multisampled color
    /// resolves into. The incoming dependency orders the pass after earlier writes and reads of its attachments, and
    /// the outgoing one makes the target readable by later fragment shaders and transfers, on any device of the queue.
    func renderPass(_ key: VulkanRenderPassKey) -> VkRenderPass? {
        if let renderPass = renderPasses[key] {
            return renderPass
        }

        let colorLoad = key.clearsColor ? VK_ATTACHMENT_LOAD_OP_CLEAR : VK_ATTACHMENT_LOAD_OP_LOAD
        let target = VkAttachmentDescription(
            flags: 0,
            format: key.format,
            samples: VK_SAMPLE_COUNT_1_BIT,
            loadOp: key.isMultisampled ? VK_ATTACHMENT_LOAD_OP_DONT_CARE : colorLoad,
            storeOp: VK_ATTACHMENT_STORE_OP_STORE,
            stencilLoadOp: VK_ATTACHMENT_LOAD_OP_DONT_CARE,
            stencilStoreOp: VK_ATTACHMENT_STORE_OP_DONT_CARE,
            initialLayout: key.isMultisampled ? VK_IMAGE_LAYOUT_UNDEFINED : key.initialLayout,
            finalLayout: key.finalLayout
        )

        var multisampledColor = target
        multisampledColor.samples = key.isMultisampled ? VK_SAMPLE_COUNT_4_BIT : VK_SAMPLE_COUNT_1_BIT
        // A multisampled color is always cleared, to the clear color or to zero, as the pass contract promises.
        multisampledColor.loadOp = VK_ATTACHMENT_LOAD_OP_CLEAR
        multisampledColor.storeOp = VK_ATTACHMENT_STORE_OP_DONT_CARE
        multisampledColor.initialLayout = VK_IMAGE_LAYOUT_UNDEFINED
        multisampledColor.finalLayout = VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL

        let stencilLayout = VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL
        var stencil = multisampledColor
        stencil.format = context.stencilFormat
        stencil.loadOp = VK_ATTACHMENT_LOAD_OP_DONT_CARE
        stencil.stencilLoadOp = VK_ATTACHMENT_LOAD_OP_CLEAR
        stencil.finalLayout = stencilLayout

        let color = key.isMultisampled ? multisampledColor : target
        let attachments = [color] + (key.hasStencil ? [stencil] : []) + (key.isMultisampled ? [target] : [])
        let colorLayout = VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL
        let resolveIndex = UInt32(clamping: attachments.count - 1)
        let dependencies = Self.renderPassDependencies

        var renderPass: VulkanNullable<VkRenderPass> = VK_NULL_HANDLE
        let result = CVulkanCreateRenderPass(
            context.functions.vkCreateRenderPass,
            context.device,
            UInt32(clamping: attachments.count),
            attachments,
            VkAttachmentReference(attachment: 0, layout: colorLayout),
            key.isMultisampled,
            VkAttachmentReference(attachment: resolveIndex, layout: colorLayout),
            key.hasStencil,
            VkAttachmentReference(attachment: 1, layout: stencilLayout),
            UInt32(clamping: dependencies.count),
            dependencies,
            &renderPass
        )

        guard result == VK_SUCCESS, let renderPass = nonNull(renderPass) else {
            return nil
        }

        renderPasses[key] = renderPass
        return renderPass
    }

    private static var renderPassDependencies: [VkSubpassDependency] {
        let colorOutput = VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT.rawValue
        let earlyTests = VK_PIPELINE_STAGE_EARLY_FRAGMENT_TESTS_BIT.rawValue
        let fragmentTests = earlyTests | VK_PIPELINE_STAGE_LATE_FRAGMENT_TESTS_BIT.rawValue
        let fragmentShader = VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT.rawValue
        let transfer = VK_PIPELINE_STAGE_TRANSFER_BIT.rawValue

        let colorWrite = VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT.rawValue
        let attachmentWrites = colorWrite | VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT.rawValue
        let colorAccess = attachmentWrites | VK_ACCESS_COLOR_ATTACHMENT_READ_BIT.rawValue
        let attachmentAccess = colorAccess | VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_READ_BIT.rawValue
        let laterReads = VK_ACCESS_SHADER_READ_BIT.rawValue | VK_ACCESS_TRANSFER_READ_BIT.rawValue

        let incoming = VkSubpassDependency(
            srcSubpass: VK_SUBPASS_EXTERNAL,
            dstSubpass: 0,
            srcStageMask: VkPipelineStageFlags(colorOutput | fragmentTests | fragmentShader | transfer),
            dstStageMask: VkPipelineStageFlags(colorOutput | fragmentTests),
            srcAccessMask: VkAccessFlags(attachmentWrites | VK_ACCESS_TRANSFER_WRITE_BIT.rawValue),
            dstAccessMask: VkAccessFlags(attachmentAccess),
            dependencyFlags: 0
        )

        let outgoing = VkSubpassDependency(
            srcSubpass: 0,
            dstSubpass: VK_SUBPASS_EXTERNAL,
            srcStageMask: VkPipelineStageFlags(colorOutput),
            dstStageMask: VkPipelineStageFlags(fragmentShader | transfer),
            srcAccessMask: VkAccessFlags(VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT.rawValue),
            dstAccessMask: VkAccessFlags(laterReads),
            dependencyFlags: 0
        )

        return [incoming, outgoing]
    }

    /// A framebuffer of `views`, destroyed once the frame in `slot` has finished.
    func makeFramebuffer(
        _ views: [VulkanNullable<VkImageView>],
        renderPass: VkRenderPass,
        extent: VkExtent2D,
        slot: VulkanFrameSlot
    ) -> VkFramebuffer? {
        var framebuffer: VulkanNullable<VkFramebuffer> = VK_NULL_HANDLE
        let result = CVulkanCreateFramebuffer(
            context.functions.vkCreateFramebuffer,
            context.device,
            renderPass,
            UInt32(clamping: views.count),
            views,
            extent.width,
            extent.height,
            &framebuffer
        )

        guard result == VK_SUCCESS, let framebuffer = nonNull(framebuffer) else {
            return nil
        }

        slot.framebuffers.append(framebuffer)
        return framebuffer
    }
}
#endif
