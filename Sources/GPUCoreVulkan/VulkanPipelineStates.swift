#if os(Android) || os(Linux)
import CVulkan
import GPUCore

/// The vertex buffer bindings and attributes of a pipeline, each buffer bound at the binding of its slot.
struct VulkanVertexInput {
    let bindings: [VkVertexInputBindingDescription]
    let attributes: [VkVertexInputAttributeDescription]

    /// Nil when the buffers exceed the device's vertex input limits, or two attributes share a location.
    init?(_ buffers: [GPUVertexBufferLayout], limits: VkPhysicalDeviceLimits) {
        let slotBindings = buffers.enumerated().map { Self.binding($1, slot: $0, limits: limits) }
        let slotAttributes = buffers.enumerated().flatMap { slot, buffer in
            buffer.attributes.map { Self.attribute($0, slot: slot, limits: limits) }
        }

        let bindings = slotBindings.compactMap { $0 }
        let attributes = slotAttributes.compactMap { $0 }
        let locations = Set(attributes.map { $0.location })
        guard
            bindings.count == slotBindings.count,
            attributes.count == slotAttributes.count,
            locations.count == attributes.count,
            bindings.count <= Int(clamping: limits.maxVertexInputBindings),
            attributes.count <= Int(clamping: limits.maxVertexInputAttributes)
        else {
            return nil
        }

        self.bindings = bindings
        self.attributes = attributes
    }

    /// The binding of the buffer in `slot`, or nil when its slot or stride exceeds the limits.
    private static func binding(
        _ buffer: GPUVertexBufferLayout,
        slot: Int,
        limits: VkPhysicalDeviceLimits
    ) -> VkVertexInputBindingDescription? {
        guard
            let binding = UInt32(exactly: slot),
            let stride = UInt32(exactly: buffer.stride),
            stride <= limits.maxVertexInputBindingStride
        else {
            return nil
        }

        let inputRate = buffer.stepsPerInstance ? VK_VERTEX_INPUT_RATE_INSTANCE : VK_VERTEX_INPUT_RATE_VERTEX
        return VkVertexInputBindingDescription(binding: binding, stride: stride, inputRate: inputRate)
    }

    /// The attribute read from the buffer in `slot`, or nil when its location or offset exceeds the limits.
    private static func attribute(
        _ attribute: GPUVertexAttribute,
        slot: Int,
        limits: VkPhysicalDeviceLimits
    ) -> VkVertexInputAttributeDescription? {
        guard
            let binding = UInt32(exactly: slot),
            let location = UInt32(exactly: attribute.location),
            location < limits.maxVertexInputAttributes,
            let offset = UInt32(exactly: attribute.offset),
            offset <= limits.maxVertexInputAttributeOffset
        else {
            return nil
        }

        return VkVertexInputAttributeDescription(
            location: location,
            binding: binding,
            format: vulkanFormat(attribute.format),
            offset: offset
        )
    }

    private static func vulkanFormat(_ format: GPUVertexFormat) -> VkFormat {
        switch format {
        case .float32x2: VK_FORMAT_R32G32_SFLOAT
        case .float32x3: VK_FORMAT_R32G32B32_SFLOAT
        case .float32x4: VK_FORMAT_R32G32B32A32_SFLOAT
        case .uint32: VK_FORMAT_R32_UINT
        }
    }
}

/// The states every pipeline shares, apart from its sample count.
///
/// Pipelines draw triangle lists with no culling. One viewport and one scissor are set per pass.
struct VulkanFixedStates {
    var inputAssembly = VkPipelineInputAssemblyStateCreateInfo()
    var viewport = VkPipelineViewportStateCreateInfo()
    var rasterization = VkPipelineRasterizationStateCreateInfo()
    var multisample = VkPipelineMultisampleStateCreateInfo()

    init(samples: VkSampleCountFlagBits) {
        inputAssembly.sType = VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO
        inputAssembly.topology = VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST

        viewport.sType = VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO
        viewport.viewportCount = 1
        viewport.scissorCount = 1

        rasterization.sType = VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO
        rasterization.polygonMode = VK_POLYGON_MODE_FILL
        rasterization.cullMode = VkCullModeFlags(VK_CULL_MODE_NONE.rawValue)
        rasterization.frontFace = VK_FRONT_FACE_COUNTER_CLOCKWISE
        rasterization.lineWidth = 1

        multisample.sType = VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO
        multisample.rasterizationSamples = samples
    }
}

extension VulkanDevice {
    static func blendAttachment(_ output: GPUColorOutput) -> VkPipelineColorBlendAttachmentState {
        let redAndGreen = VK_COLOR_COMPONENT_R_BIT.rawValue | VK_COLOR_COMPONENT_G_BIT.rawValue
        let blueAndAlpha = VK_COLOR_COMPONENT_B_BIT.rawValue | VK_COLOR_COMPONENT_A_BIT.rawValue
        let allChannels = redAndGreen | blueAndAlpha

        var blend = VkPipelineColorBlendAttachmentState()
        blend.colorWriteMask = VkColorComponentFlags(output == .none ? 0 : allChannels)
        if output != .premultipliedOver {
            return blend
        }

        blend.blendEnable = VkBool32(VK_TRUE)
        blend.srcColorBlendFactor = VK_BLEND_FACTOR_ONE
        blend.dstColorBlendFactor = VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA
        blend.colorBlendOp = VK_BLEND_OP_ADD
        blend.srcAlphaBlendFactor = VK_BLEND_FACTOR_ONE
        blend.dstAlphaBlendFactor = VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA
        blend.alphaBlendOp = VK_BLEND_OP_ADD
        return blend
    }

    /// The stencil test against reference 0 with read mask 0xFF, and no depth test.
    ///
    /// Without a stencil state the test is off, and render passes without a stencil ignore the state.
    static func depthStencil(_ stencil: GPUStencilState?) -> VkPipelineDepthStencilStateCreateInfo {
        var depthStencil = VkPipelineDepthStencilStateCreateInfo()
        depthStencil.sType = VK_STRUCTURE_TYPE_PIPELINE_DEPTH_STENCIL_STATE_CREATE_INFO
        guard let stencil else {
            return depthStencil
        }

        depthStencil.stencilTestEnable = VkBool32(VK_TRUE)
        depthStencil.front = stencilFace(stencil.front, writeMask: stencil.writeMask)
        depthStencil.back = stencilFace(stencil.back, writeMask: stencil.writeMask)
        return depthStencil
    }

    private static func stencilFace(_ face: GPUStencilFace, writeMask: UInt8) -> VkStencilOpState {
        let passOperation = switch face.passOperation {
        case .keep: VK_STENCIL_OP_KEEP
        case .zero: VK_STENCIL_OP_ZERO
        case .incrementWrap: VK_STENCIL_OP_INCREMENT_AND_WRAP
        case .decrementWrap: VK_STENCIL_OP_DECREMENT_AND_WRAP
        }

        let compare = face.comparison == .always ? VK_COMPARE_OP_ALWAYS : VK_COMPARE_OP_NOT_EQUAL
        return VkStencilOpState(
            failOp: VK_STENCIL_OP_KEEP,
            passOp: passOperation,
            depthFailOp: VK_STENCIL_OP_KEEP,
            compareOp: compare,
            compareMask: 0xFF,
            writeMask: UInt32(writeMask),
            reference: 0
        )
    }
}
#endif
