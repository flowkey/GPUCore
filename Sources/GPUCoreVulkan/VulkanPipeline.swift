#if os(Android) || os(Linux)
import CVulkan
import GPUCore

/// The SPIR-V modules of a vertex and fragment shader, from the CompileShaders plugin or another compiler.
public final class VulkanShaderLibrary {
    let vertex: VkShaderModule
    let fragment: VkShaderModule
    private let context: VulkanContext

    /// The modules of a plugin-made `Vulkan<Name>Shaders` enum's `vertex` and `fragment` words.
    ///
    /// Nil when the device refuses either module.
    public convenience init?<let vertexWordCount: Int, let fragmentWordCount: Int>(
        device: VulkanDevice,
        vertex: InlineArray<vertexWordCount, UInt32>,
        fragment: InlineArray<fragmentWordCount, UInt32>
    ) {
        self.init(
            device: device,
            vertex: (0 ..< vertexWordCount).map { vertex[$0] },
            fragment: (0 ..< fragmentWordCount).map { fragment[$0] }
        )
    }

    /// The modules of a vertex and a fragment shader's SPIR-V words. Nil when the device refuses either module.
    public init?(device: VulkanDevice, vertex: [UInt32], fragment: [UInt32]) {
        let context = device.context
        guard let vertexModule = Self.makeModule(vertex, context: context) else {
            return nil
        }

        guard let fragmentModule = Self.makeModule(fragment, context: context) else {
            context.functions.vkDestroyShaderModule(context.device, vertexModule, nil)
            return nil
        }

        self.vertex = vertexModule
        self.fragment = fragmentModule
        self.context = context
    }

    deinit {
        context.functions.vkDestroyShaderModule(context.device, vertex, nil)
        context.functions.vkDestroyShaderModule(context.device, fragment, nil)
    }

    private static func makeModule(_ words: [UInt32], context: VulkanContext) -> VkShaderModule? {
        var module: VulkanNullable<VkShaderModule> = VK_NULL_HANDLE
        let createModule = context.functions.vkCreateShaderModule
        let result = CVulkanCreateShaderModule(createModule, context.device, words.count, words, &module)
        return result == VK_SUCCESS ? nonNull(module) : nil
    }
}

/// A graphics pipeline, its layout and the layout of its texture slots.
public final class VulkanPipeline {
    let pipeline: VkPipeline
    let layout: VkPipelineLayout
    let textureSetLayout: VkDescriptorSetLayout

    /// Each texture slot's fixed sampler, or nil, which the texture set layout holds and needs alive.
    let fixedSamplers: [VulkanSampler?]
    /// The render pass variant it was made against, whose passes it can draw in.
    let renderPassKey: VulkanRenderPassKey
    let vertexBuffers: [GPUVertexBufferLayout]
    private let context: VulkanContext

    init(
        pipeline: VkPipeline,
        layout: VkPipelineLayout,
        textureSetLayout: VkDescriptorSetLayout,
        fixedSamplers: [VulkanSampler?],
        renderPassKey: VulkanRenderPassKey,
        vertexBuffers: [GPUVertexBufferLayout],
        context: VulkanContext
    ) {
        self.pipeline = pipeline
        self.layout = layout
        self.textureSetLayout = textureSetLayout

        self.fixedSamplers = fixedSamplers
        self.renderPassKey = renderPassKey
        self.vertexBuffers = vertexBuffers
        self.context = context
    }

    var textureSlotCount: Int { fixedSamplers.count }

    deinit {
        context.functions.vkDestroyPipeline(context.device, pipeline, nil)
        context.functions.vkDestroyPipelineLayout(context.device, layout, nil)
        context.functions.vkDestroyDescriptorSetLayout(context.device, textureSetLayout, nil)
    }
}

extension VulkanContext {
    /// A pipeline layout with `setLayout` as set 0, when given, and the uniform push constants of both stages.
    func makePipelineLayout(setLayout: VkDescriptorSetLayout?) -> VkPipelineLayout? {
        let stages = VK_SHADER_STAGE_VERTEX_BIT.rawValue | VK_SHADER_STAGE_FRAGMENT_BIT.rawValue
        let uniforms = VkPushConstantRange(
            stageFlags: VkShaderStageFlags(stages),
            offset: 0,
            size: UInt32(clamping: GPUShaderInterface.maximumUniformByteCount)
        )

        let pushConstantRanges = [uniforms]
        let setLayouts: [VulkanNullable<VkDescriptorSetLayout>] = setLayout.map { [$0] } ?? []
        var layout: VulkanNullable<VkPipelineLayout> = VK_NULL_HANDLE
        let result = CVulkanCreatePipelineLayout(
            functions.vkCreatePipelineLayout,
            device,
            UInt32(clamping: setLayouts.count),
            setLayouts,
            UInt32(clamping: pushConstantRanges.count),
            pushConstantRanges,
            &layout
        )

        return result == VK_SUCCESS ? nonNull(layout) : nil
    }
}
#endif
