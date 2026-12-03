#if os(Android) || os(Linux)
import CVulkan
import GPUCore

extension VulkanDevice {
    /// A pipeline drawing triangle lists with no culling, its viewport and scissor set per pass.
    public func makePipeline(
        _ descriptor: GPUPipelineDescriptor<VulkanShaderLibrary, VulkanSampler>
    ) -> VulkanPipeline? {
        let isMultisampled = descriptor.sampleCount == 4
        let sampleCountFits = descriptor.sampleCount == 1 || isMultisampled
        guard sampleCountFits, descriptor.colorFormat != .stencil8 else {
            return nil
        }

        let fixedSamplers = descriptor.textureSlots.map { $0.fixedSampler }
        let renderPassKey = VulkanRenderPassKey.forPipelines(
            format: VulkanContext.vulkanFormat(descriptor.colorFormat),
            isMultisampled: isMultisampled,
            hasStencil: descriptor.stencil != nil
        )

        guard
            let vertexInput = VulkanVertexInput(descriptor.vertexBuffers, limits: limits),
            let renderPass = renderPass(renderPassKey),
            let textureSetLayout = makeTextureSetLayout(fixedSamplers)
        else {
            return nil
        }

        guard let layout = context.makePipelineLayout(setLayout: textureSetLayout) else {
            context.functions.vkDestroyDescriptorSetLayout(context.device, textureSetLayout, nil)
            return nil
        }

        let blendAttachments = [Self.blendAttachment(descriptor.colorOutput)]
        let dynamicStates = [VK_DYNAMIC_STATE_VIEWPORT, VK_DYNAMIC_STATE_SCISSOR]
        let fixedStates = VulkanFixedStates(samples: isMultisampled ? VK_SAMPLE_COUNT_4_BIT : VK_SAMPLE_COUNT_1_BIT)

        var pipeline: VulkanNullable<VkPipeline> = VK_NULL_HANDLE
        let result = CVulkanCreateGraphicsPipeline(
            context.functions.vkCreateGraphicsPipelines,
            context.device,
            context.pipelineCache,
            layout,
            renderPass,
            descriptor.library.vertex,
            descriptor.vertexFunction.description,
            descriptor.library.fragment,
            descriptor.fragmentFunction.description,
            UInt32(clamping: vertexInput.bindings.count),
            vertexInput.bindings,
            UInt32(clamping: vertexInput.attributes.count),
            vertexInput.attributes,
            fixedStates.inputAssembly,
            fixedStates.viewport,
            fixedStates.rasterization,
            fixedStates.multisample,
            Self.depthStencil(descriptor.stencil),
            UInt32(clamping: blendAttachments.count),
            blendAttachments,
            UInt32(clamping: dynamicStates.count),
            dynamicStates,
            &pipeline
        )

        guard result == VK_SUCCESS, let pipeline = nonNull(pipeline) else {
            context.functions.vkDestroyPipelineLayout(context.device, layout, nil)
            context.functions.vkDestroyDescriptorSetLayout(context.device, textureSetLayout, nil)
            return nil
        }

        return VulkanPipeline(
            pipeline: pipeline,
            layout: layout,
            textureSetLayout: textureSetLayout,
            fixedSamplers: fixedSamplers,
            renderPassKey: renderPassKey,
            vertexBuffers: descriptor.vertexBuffers,
            context: context
        )
    }

    /// Binds `bindings` as set 0, each a combined image sampler at the binding of its slot.
    ///
    /// A binding without a sampler takes its slot's fixed sampler, which the set layout already holds. Bindings beyond
    /// the pipeline's slots are ignored. A refused call unbinds the textures before it, and nothing is bound unless
    /// every slot has a binding that fits it, of a texture other than the pass's target.
    public func setTextures(_ bindings: [GPUTextureBinding<VulkanTexture, VulkanSampler>]) {
        guard let slot = passSlot, let pass = frame?.pass, let pipeline = pass.pipeline else {
            return
        }

        frame?.pass?.texturesAreBound = false

        let bindingsInSlots = bindings.prefix(pipeline.textureSlotCount)
        let slotsFit = zip(bindingsInSlots, pipeline.fixedSamplers).allSatisfy { Self.slotFits($0, fixedSampler: $1) }
        let targetIsUnbound = bindingsInSlots.allSatisfy { $0.texture !== pass.targetTexture }
        guard
            bindingsInSlots.count == pipeline.textureSlotCount,
            slotsFit,
            targetIsUnbound,
            let descriptorSet = slot.allocateDescriptorSet(layout: pipeline.textureSetLayout)
        else {
            return
        }

        let images = bindingsInSlots.map {
            VkDescriptorImageInfo(
                sampler: $0.sampler?.sampler ?? VK_NULL_HANDLE,
                imageView: $0.texture.view,
                imageLayout: VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL
            )
        }

        CVulkanWriteImageDescriptors(
            context.functions.vkUpdateDescriptorSets,
            context.device,
            descriptorSet,
            VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER,
            UInt32(clamping: images.count),
            images
        )

        var setToBind: VulkanNullable<VkDescriptorSet> = descriptorSet
        context.functions.vkCmdBindDescriptorSets(
            slot.commandBuffer,
            VK_PIPELINE_BIND_POINT_GRAPHICS,
            pipeline.layout,
            0,
            1,
            &setToBind,
            0,
            nil
        )

        slot.retained.append(contentsOf: bindingsInSlots.map { $0.texture })
        slot.retained.append(contentsOf: bindingsInSlots.compactMap { $0.sampler })
        frame?.pass?.texturesAreBound = true
    }

    private func makeTextureSetLayout(_ fixedSamplers: [VulkanSampler?]) -> VkDescriptorSetLayout? {
        let samplers: [VulkanNullable<VkSampler>] = fixedSamplers.map { $0?.sampler ?? VK_NULL_HANDLE }
        var layout: VulkanNullable<VkDescriptorSetLayout> = VK_NULL_HANDLE
        let result = CVulkanCreateTextureSetLayout(
            context.functions.vkCreateDescriptorSetLayout,
            context.device,
            UInt32(clamping: samplers.count),
            samplers,
            &layout
        )

        return result == VK_SUCCESS ? nonNull(layout) : nil
    }

    /// Whether `binding` can fill a texture slot whose fixed sampler is `fixedSampler`.
    ///
    /// The slot needs a sampler, and the texture must be sampleable. A view made with a YCbCr conversion is sampled
    /// only through a fixed sampler with the same conversion, and a view without one only through a sampler without
    /// one.
    private static func slotFits(
        _ binding: GPUTextureBinding<VulkanTexture, VulkanSampler>,
        fixedSampler: VulkanSampler?
    ) -> Bool {
        guard let sampler = fixedSampler ?? binding.sampler, binding.texture.isSampleable else {
            return false
        }

        let conversionIsFixed = sampler.conversion == nil || fixedSampler != nil
        return binding.texture.conversion == sampler.conversion && conversionIsFixed
    }
}
#endif
