#if os(WASI)
import CWebGPU
import GPUCore

/// A uniform buffer of slots, bound at group 0 binding 0 at the offset of the slot a draw reads.
///
/// A frame fills its slots on the CPU and writes them to the buffer before it submits. The queue runs that write
/// after the frames submitted before it, so the next frame may fill the same slots again.
final class WebGPUUniformBlock {
    let buffer: WGPUBuffer
    let bindGroup: WGPUBindGroup
    var bytes: [UInt8]
    var usedSlotCount = 0

    static let slotCount = 256
    static let slotByteCount = GPUShaderInterface.webGPUUniformSlotByteCount
    static let byteCount = slotCount * slotByteCount

    /// Nil when the device refuses the buffer or its bind group.
    init?(device: WGPUDevice, layout: WGPUBindGroupLayout) {
        var bufferDescriptor = WGPUBufferDescriptor()
        bufferDescriptor.usage = WGPUBufferUsage_Uniform | WGPUBufferUsage_CopyDst
        bufferDescriptor.size = UInt64(Self.byteCount)
        guard let buffer = wgpuDeviceCreateBuffer(device, &bufferDescriptor) else {
            return nil
        }

        var bufferBinding = WGPUBindGroupEntry()
        bufferBinding.binding = 0
        bufferBinding.buffer = buffer
        bufferBinding.offset = 0
        bufferBinding.size = UInt64(GPUShaderInterface.maximumUniformByteCount)

        let bindings = [bufferBinding]
        guard let bindGroup = CWebGPUCreateBindGroup(device, layout, bindings.count, bindings) else {
            wgpuBufferDestroy(buffer)
            wgpuBufferRelease(buffer)
            return nil
        }

        self.buffer = buffer
        self.bindGroup = bindGroup
        bytes = [UInt8](repeating: 0, count: Self.byteCount)
    }

    deinit {
        wgpuBindGroupRelease(bindGroup)
        wgpuBufferDestroy(buffer)
        wgpuBufferRelease(buffer)
    }

    var isFull: Bool { usedSlotCount >= Self.slotCount }

    /// Copies `uniforms` into the next slot, zero after them, and returns the slot's byte offset.
    ///
    /// Nil when the block is full or `uniforms` holds more than `maximumUniformByteCount` bytes.
    func append(_ uniforms: UnsafeRawBufferPointer) -> UInt32? {
        if isFull || uniforms.count > GPUShaderInterface.maximumUniformByteCount {
            return nil
        }

        let offset = usedSlotCount * Self.slotByteCount
        usedSlotCount += 1
        bytes.withUnsafeMutableBytes { slots in
            let slot = UnsafeMutableRawBufferPointer(rebasing: slots[offset ..< offset + Self.slotByteCount])
            slot.initializeMemory(as: UInt8.self, repeating: 0)
            slot.copyMemory(from: uniforms)
        }

        return UInt32(truncatingIfNeeded: offset)
    }

    /// Writes the filled slots to the buffer and starts the block over.
    func write(to queue: WGPUQueue) {
        if usedSlotCount == 0 {
            return
        }

        let byteCount = usedSlotCount * Self.slotByteCount
        bytes.withUnsafeBytes { wgpuQueueWriteBuffer(queue, buffer, 0, $0.baseAddress, byteCount) }
        usedSlotCount = 0
    }
}

/// The bind group layout of the uniform blocks.
///
/// It holds one uniform buffer, which both stages read at a dynamic offset.
func makeUniformLayout(device: WGPUDevice) -> WGPUBindGroupLayout? {
    var uniformBinding = WGPUBindGroupLayoutEntry()
    uniformBinding.binding = 0
    uniformBinding.visibility = WGPUShaderStage_Vertex | WGPUShaderStage_Fragment
    uniformBinding.buffer.type = WGPUBufferBindingType_Uniform
    uniformBinding.buffer.hasDynamicOffset = 1
    uniformBinding.buffer.minBindingSize = 0

    let bindings = [uniformBinding]
    return CWebGPUCreateBindGroupLayout(device, bindings.count, bindings)
}

/// Uniform bytes, in slots of the uniform blocks.
extension WebGPUDevice {
    public func setUniformBytes(_ bytes: UnsafeRawBufferPointer) {
        bindUniformSlot(of: bytes)
    }

    /// Copies `uniforms` into the next free slot and binds group 0 at its offset.
    ///
    /// Does nothing for more than `maximumUniformByteCount` bytes.
    func bindUniformSlot(of uniforms: UnsafeRawBufferPointer) {
        guard let frame, let pass = frame.pass, uniforms.count <= GPUShaderInterface.maximumUniformByteCount else {
            return
        }

        let frameBlockIndex = frame.uniformBlockIndex
        let frameBlockIsFull = frameBlockIndex < uniformBlocks.count && uniformBlocks[frameBlockIndex].isFull
        let blockIndex = frameBlockIsFull ? frameBlockIndex + 1 : frameBlockIndex
        if blockIndex == uniformBlocks.count {
            guard let block = WebGPUUniformBlock(device: device, layout: uniformLayout) else {
                return
            }

            uniformBlocks.append(block)
        }

        let block = uniformBlocks[blockIndex]
        guard var offset = block.append(uniforms) else {
            return
        }

        self.frame?.uniformBlockIndex = blockIndex
        wgpuRenderPassEncoderSetBindGroup(pass.encoder, 0, block.bindGroup, 1, &offset)
    }
}
#endif
