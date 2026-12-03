#if os(Android) || os(Linux)
import CVulkan
import GPUCore

/// A buffer bound to its own memory, mapped when its memory is host-visible.
///
/// It is destroyed with its last reference. Frames keep the buffers they use until they have finished.
public final class VulkanBuffer: GPUBuffer, Hashable {
    public let buffer: VkBuffer
    public let byteCount: Int
    let memory: VkDeviceMemory
    let memoryFlags: VkMemoryPropertyFlags
    /// Where the host reads and writes the buffer's bytes, nil for device-local memory.
    let hostAddress: UnsafeMutableRawPointer?
    private let context: VulkanContext

    /// Nil when `byteCount` isn't positive, or the device refuses the buffer or its memory.
    init?(context: VulkanContext, byteCount: Int, usage: VkBufferUsageFlags, memoryUse: VulkanMemory.Use) {
        guard byteCount > 0 else {
            return nil
        }

        let functions = context.functions
        let device = context.device

        var bufferDescription = VkBufferCreateInfo()
        bufferDescription.sType = VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO
        bufferDescription.size = VkDeviceSize(clamping: byteCount)
        bufferDescription.usage = usage
        bufferDescription.sharingMode = VK_SHARING_MODE_EXCLUSIVE

        var buffer: VulkanNullable<VkBuffer> = VK_NULL_HANDLE
        guard
            functions.vkCreateBuffer(device, &bufferDescription, nil, &buffer) == VK_SUCCESS,
            let buffer = nonNull(buffer)
        else {
            return nil
        }

        var requirements = VkMemoryRequirements()
        functions.vkGetBufferMemoryRequirements(device, buffer, &requirements)
        let allocation = context.memory.allocate(requirements, for: memoryUse, device: device, functions: functions)
        guard let allocation, functions.vkBindBufferMemory(device, buffer, allocation.memory, 0) == VK_SUCCESS else {
            functions.vkDestroyBuffer(device, buffer, nil)
            if let allocation {
                VulkanMemory.free(allocation, device: device, functions: functions)
            }

            return nil
        }

        var hostAddress: UnsafeMutableRawPointer?
        let memory = allocation.memory
        let wholeSize = VkDeviceSize(VK_WHOLE_SIZE)
        let isHostVisible = memoryUse == .staging || memoryUse == .readBack
        if isHostVisible, functions.vkMapMemory(device, memory, 0, wholeSize, 0, &hostAddress) != VK_SUCCESS {
            functions.vkDestroyBuffer(device, buffer, nil)
            VulkanMemory.free(allocation, device: device, functions: functions)
            return nil
        }

        self.buffer = buffer
        self.byteCount = byteCount
        self.context = context

        self.memory = memory
        memoryFlags = allocation.type.flags
        self.hostAddress = hostAddress
    }

    deinit {
        context.functions.vkDestroyBuffer(context.device, buffer, nil)
        context.functions.vkFreeMemory(context.device, memory, nil)
    }

    /// Makes what the GPU wrote visible to the host, when the memory isn't coherent.
    func invalidateMappedBytes() {
        let hostCoherent = VkMemoryPropertyFlags(VK_MEMORY_PROPERTY_HOST_COHERENT_BIT.rawValue)
        if memoryFlags & hostCoherent != 0 {
            return
        }

        var range = VkMappedMemoryRange()
        range.sType = VK_STRUCTURE_TYPE_MAPPED_MEMORY_RANGE
        range.memory = memory
        range.size = VkDeviceSize(VK_WHOLE_SIZE)
        _ = context.functions.vkInvalidateMappedMemoryRanges(context.device, 1, &range)
    }

    public static func == (left: VulkanBuffer, right: VulkanBuffer) -> Bool { left === right }
    public func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}
#endif
