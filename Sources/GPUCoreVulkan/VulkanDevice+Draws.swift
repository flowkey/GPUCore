#if os(Android) || os(Linux)
import CVulkan
import GPUCore

extension VulkanDevice {
    public func setVertexBuffer(_ buffer: VulkanBuffer, offset: Int, slot bindingSlot: Int) {
        let bindingSlots = 0 ..< Int(clamping: limits.maxVertexInputBindings)
        guard
            let slot = passSlot,
            bindingSlots.contains(bindingSlot),
            let binding = UInt32(exactly: bindingSlot),
            offset >= 0,
            offset < buffer.byteCount
        else {
            return
        }

        var handle: VulkanNullable<VkBuffer> = buffer.buffer
        var byteOffset = VkDeviceSize(clamping: offset)
        context.functions.vkCmdBindVertexBuffers(slot.commandBuffer, binding, 1, &handle, &byteOffset)
        slot.retained.append(buffer)
        frame?.pass?.boundByteCounts[bindingSlot] = buffer.byteCount - offset
    }

    /// Pushes all `maximumUniformByteCount` bytes of the push constants, zero after `bytes`.
    ///
    /// An empty call zeroes them all. More bytes than the maximum are skipped.
    public func setUniformBytes(_ bytes: UnsafeRawBufferPointer) {
        let byteCount = GPUShaderInterface.maximumUniformByteCount
        guard let slot = passSlot, bytes.count <= byteCount else {
            return
        }

        let stages = VK_SHADER_STAGE_VERTEX_BIT.rawValue | VK_SHADER_STAGE_FRAGMENT_BIT.rawValue
        withUnsafeTemporaryAllocation(byteCount: byteCount, alignment: 16) { uniforms in
            uniforms.initializeMemory(as: UInt8.self, repeating: 0)
            uniforms.copyMemory(from: bytes)
            guard let baseAddress = uniforms.baseAddress else {
                return
            }

            context.functions.vkCmdPushConstants(
                slot.commandBuffer,
                uniformLayout,
                VkShaderStageFlags(stages),
                0,
                UInt32(clamping: byteCount),
                baseAddress
            )
        }
    }

    /// Draws, or skips a draw that reads past a vertex buffer, lacks a bound input, or has counts out of range.
    public func draw(vertexCount: Int, instanceCount: Int, firstVertex: Int, firstInstance: Int) {
        let vertexEnd = firstVertex.addingReportingOverflow(vertexCount)
        let instanceEnd = firstInstance.addingReportingOverflow(instanceCount)
        let countsArePositive = vertexCount > 0 && instanceCount > 0 && firstVertex >= 0 && firstInstance >= 0
        if vertexEnd.overflow || instanceEnd.overflow {
            return
        }

        guard
            countsArePositive,
            let slot = passSlot,
            let pass = frame?.pass,
            let pipeline = pass.pipeline,
            pipeline.textureSlotCount == 0 || pass.texturesAreBound,
            Self.buffersHold(pass, pipeline: pipeline, ends: (vertexEnd.partialValue, instanceEnd.partialValue)),
            let vertexCount = UInt32(exactly: vertexCount),
            let instanceCount = UInt32(exactly: instanceCount),
            let firstVertex = UInt32(exactly: firstVertex),
            let firstInstance = UInt32(exactly: firstInstance)
        else {
            return
        }

        context.functions.vkCmdDraw(slot.commandBuffer, vertexCount, instanceCount, firstVertex, firstInstance)
    }

    /// Whether every vertex buffer of the pipeline is bound and holds `stride` times the vertices or instances read.
    private static func buffersHold(
        _ pass: VulkanPassState,
        pipeline: VulkanPipeline,
        ends: (vertex: Int, instance: Int)
    ) -> Bool {
        pipeline.vertexBuffers.enumerated().allSatisfy { bindingSlot, layout in
            let end = layout.stepsPerInstance ? ends.instance : ends.vertex
            let byteCount = layout.stride.multipliedReportingOverflow(by: end)
            guard let boundByteCount = pass.boundByteCounts[bindingSlot] else {
                return false
            }

            return byteCount.overflow == false && byteCount.partialValue <= boundByteCount
        }
    }
}
#endif
