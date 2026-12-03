#if os(Android) || os(Linux)
import CVulkan

/// What one frame in flight owns, reused once the frame has finished.
///
/// A slot holds:
/// - its command buffers
/// - the fence its submission signals
/// - the semaphore a drawable's acquire signals
/// - the descriptor sets and framebuffers its passes made
/// - the objects its commands use, kept alive until it finishes
final class VulkanFrameSlot {
    /// Sets one descriptor pool holds. A frame takes another pool when a pool runs out.
    static let setsPerPool: UInt32 = 256
    /// A YCbCr-converting sampler may take up to three descriptors, one per plane.
    static let descriptorsPerSet: UInt32 = 4

    let context: VulkanContext
    let commandPool: VkCommandPool

    /// The frame's uploads and texture commands, submitted before `commandBuffer`.
    ///
    /// Writes made while the frame records its passes still run before them.
    let uploadCommandBuffer: VkCommandBuffer
    let commandBuffer: VkCommandBuffer

    let fence: VkFence
    let acquired: VkSemaphore

    /// The serial of the frame last submitted from this slot.
    var serial: UInt64 = 0
    /// Whether the slot's last frame wrote both timestamps, which have not been read yet.
    var timestampsPending = false
    var retained: [AnyObject] = []
    var framebuffers: [VkFramebuffer] = []

    private var descriptorPools: [VkDescriptorPool] = []
    private var descriptorPoolsInUse = 0

    init?(context: VulkanContext) {
        let functions = context.functions
        let device = context.device

        var poolDescription = VkCommandPoolCreateInfo()
        poolDescription.sType = VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO
        poolDescription.flags = VkCommandPoolCreateFlags(VK_COMMAND_POOL_CREATE_TRANSIENT_BIT.rawValue)
        poolDescription.queueFamilyIndex = context.queueFamily

        var pool: VulkanNullable<VkCommandPool> = VK_NULL_HANDLE
        guard
            functions.vkCreateCommandPool(device, &poolDescription, nil, &pool) == VK_SUCCESS,
            let pool = nonNull(pool)
        else {
            return nil
        }

        var allocation = VkCommandBufferAllocateInfo()
        allocation.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO
        allocation.commandPool = pool
        allocation.level = VK_COMMAND_BUFFER_LEVEL_PRIMARY
        allocation.commandBufferCount = 2

        // Signaled, so the first wait for the slot returns at once.
        var fenceDescription = VkFenceCreateInfo()
        fenceDescription.sType = VK_STRUCTURE_TYPE_FENCE_CREATE_INFO
        fenceDescription.flags = VkFenceCreateFlags(VK_FENCE_CREATE_SIGNALED_BIT.rawValue)

        var semaphoreDescription = VkSemaphoreCreateInfo()
        semaphoreDescription.sType = VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO

        var commandBuffers: [VkCommandBuffer?] = [nil, nil]
        var fence: VulkanNullable<VkFence> = VK_NULL_HANDLE
        var semaphore: VulkanNullable<VkSemaphore> = VK_NULL_HANDLE
        guard
            functions.vkAllocateCommandBuffers(device, &allocation, &commandBuffers) == VK_SUCCESS,
            let uploadCommandBuffer = commandBuffers[0],
            let commandBuffer = commandBuffers[1],
            functions.vkCreateFence(device, &fenceDescription, nil, &fence) == VK_SUCCESS,
            let fence = nonNull(fence),
            functions.vkCreateSemaphore(device, &semaphoreDescription, nil, &semaphore) == VK_SUCCESS,
            let semaphore = nonNull(semaphore)
        else {
            if let fence = nonNull(fence) {
                functions.vkDestroyFence(device, fence, nil)
            }

            functions.vkDestroyCommandPool(device, pool, nil)
            return nil
        }

        self.context = context
        self.commandPool = pool
        self.uploadCommandBuffer = uploadCommandBuffer
        self.commandBuffer = commandBuffer

        self.fence = fence
        acquired = semaphore
    }

    /// Destroys the slot's objects. Its last frame must have finished.
    deinit {
        let functions = context.functions
        let device = context.device
        recycle()

        for pool in descriptorPools {
            functions.vkDestroyDescriptorPool(device, pool, nil)
        }

        functions.vkDestroySemaphore(device, acquired, nil)
        functions.vkDestroyFence(device, fence, nil)
        functions.vkDestroyCommandPool(device, commandPool, nil)
    }

    /// Whether the slot's last frame has finished on the GPU.
    var hasFinished: Bool { context.functions.vkGetFenceStatus(context.device, fence) == VK_SUCCESS }

    /// Waits for the slot's last frame without a time limit. Losing the device is the only failure.
    func waitUntilFinished() -> VkResult {
        var fences: VulkanNullable<VkFence> = fence
        return context.functions.vkWaitForFences(context.device, 1, &fences, VkBool32(VK_TRUE), UInt64.max)
    }

    /// Lets go of what the slot's last frame used. That frame must have finished.
    func recycle() {
        for framebuffer in framebuffers {
            context.functions.vkDestroyFramebuffer(context.device, framebuffer, nil)
        }

        for pool in descriptorPools {
            _ = context.functions.vkResetDescriptorPool(context.device, pool, 0)
        }

        framebuffers.removeAll()
        retained.removeAll()
        descriptorPoolsInUse = descriptorPools.isEmpty ? 0 : 1
    }

    /// A descriptor set of `layout` for this frame. Nil when the device refuses another pool.
    func allocateDescriptorSet(layout: VkDescriptorSetLayout) -> VkDescriptorSet? {
        let setLayouts: [VulkanNullable<VkDescriptorSetLayout>] = [layout]
        while true {
            let poolIndex = descriptorPoolsInUse - 1
            let poolInUse = descriptorPools.indices.contains(poolIndex) ? descriptorPools[poolIndex] : nil
            guard let pool = poolInUse ?? makeDescriptorPool() else {
                return nil
            }

            if poolInUse == nil {
                descriptorPools.append(pool)
                descriptorPoolsInUse = descriptorPools.count
            }

            var descriptorSet: VulkanNullable<VkDescriptorSet> = VK_NULL_HANDLE
            let result = CVulkanAllocateDescriptorSets(
                context.functions.vkAllocateDescriptorSets,
                context.device,
                pool,
                UInt32(clamping: setLayouts.count),
                setLayouts,
                &descriptorSet
            )

            if result == VK_SUCCESS {
                return nonNull(descriptorSet)
            }

            // A pool made for this set that cannot hold it never will.
            if poolInUse == nil {
                return nil
            }

            // This pool is full, so the next one is tried, made when there is none.
            descriptorPoolsInUse += 1
        }
    }

    private func makeDescriptorPool() -> VkDescriptorPool? {
        let imageSamplers = VkDescriptorPoolSize(
            type: VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER,
            descriptorCount: Self.setsPerPool * Self.descriptorsPerSet
        )

        let sizes = [imageSamplers]
        var pool: VulkanNullable<VkDescriptorPool> = VK_NULL_HANDLE
        let result = CVulkanCreateDescriptorPool(
            context.functions.vkCreateDescriptorPool,
            context.device,
            0,
            Self.setsPerPool,
            UInt32(clamping: sizes.count),
            sizes,
            &pool
        )

        return result == VK_SUCCESS ? nonNull(pool) : nil
    }
}
#endif
