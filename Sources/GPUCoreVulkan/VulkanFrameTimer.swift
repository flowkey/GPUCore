#if os(Android) || os(Linux)
import CVulkan
import GPUCore

/// The GPU time of each frame, from two timestamps per frame slot.
///
/// The first timestamp is written at the top of the frame's uploads, the second after its passes. They are read once
/// the slot's fence shows the frame has finished. A device whose queue has no timestamps gets no timer.
final class VulkanFrameTimer {
    let pool: VkQueryPool
    /// Nanoseconds per tick.
    let period: Double
    /// Keeps the valid low bits of a tick difference, so a counter that wrapped once still gives the right time.
    let tickMask: UInt64
    var times = GPUFrameTimes(frameCount: 0, totalNanoseconds: 0, lastFrameNanoseconds: 0)
    private let context: VulkanContext

    init?(context: VulkanContext, slotCount: Int) {
        let validBits = context.deviceReport.timestampValidBits
        let period = context.deviceReport.timestampPeriod
        guard validBits > 0, period > 0, let queryCount = UInt32(exactly: slotCount * 2) else {
            return nil
        }

        var poolDescription = VkQueryPoolCreateInfo()
        poolDescription.sType = VK_STRUCTURE_TYPE_QUERY_POOL_CREATE_INFO
        poolDescription.queryType = VK_QUERY_TYPE_TIMESTAMP
        poolDescription.queryCount = queryCount

        var pool: VulkanNullable<VkQueryPool> = VK_NULL_HANDLE
        let result = context.functions.vkCreateQueryPool(context.device, &poolDescription, nil, &pool)
        guard result == VK_SUCCESS, let pool = nonNull(pool) else {
            return nil
        }

        self.pool = pool
        self.period = Double(period)
        tickMask = validBits >= 64 ? UInt64.max : (UInt64(1) << UInt64(validBits)) &- 1
        self.context = context
    }

    deinit {
        context.functions.vkDestroyQueryPool(context.device, pool, nil)
    }
}

extension VulkanDevice {
    public var frameTimes: GPUFrameTimes? {
        collectFrameTimes()
        return timer?.times
    }

    /// Resets the slot's two queries and writes the first, before anything else of the frame.
    func writeFrameStart(_ commandBuffer: VkCommandBuffer, slotIndex: Int) {
        guard let timer, let firstQuery = UInt32(exactly: slotIndex * 2) else {
            return
        }

        context.functions.vkCmdResetQueryPool(commandBuffer, timer.pool, firstQuery, 2)
        context.functions.vkCmdWriteTimestamp(commandBuffer, VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT, timer.pool, firstQuery)
    }

    /// Writes the slot's second query once every earlier command of the frame has finished.
    func writeFrameEnd(_ commandBuffer: VkCommandBuffer, slotIndex: Int) {
        guard let timer, let secondQuery = UInt32(exactly: slotIndex * 2 + 1) else {
            return
        }

        let bottom = VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT
        context.functions.vkCmdWriteTimestamp(commandBuffer, bottom, timer.pool, secondQuery)
    }

    /// Adds the times of the slots whose timed frame has finished, oldest first, and marks them read.
    ///
    /// It runs before a slot is recorded again, because recording resets the slot's queries.
    func collectFrameTimes() {
        guard let timer else {
            return
        }

        let finishedIndices = slots.indices.filter { slots[$0].timestampsPending && slots[$0].hasFinished }
        let orderedIndices = finishedIndices.sorted(by: { slots[$0].serial < slots[$1].serial })
        for slotIndex in orderedIndices {
            slots[slotIndex].timestampsPending = false
            guard let firstQuery = UInt32(exactly: slotIndex * 2) else {
                continue
            }

            var ticks: [UInt64] = [0, 0]
            let flags = VkQueryResultFlags(VK_QUERY_RESULT_64_BIT.rawValue)
            let byteCount = 2 * MemoryLayout<UInt64>.stride
            let stride = VkDeviceSize(MemoryLayout<UInt64>.stride)
            let result = context.functions.vkGetQueryPoolResults(
                context.device,
                timer.pool,
                firstQuery,
                2,
                byteCount,
                &ticks,
                stride,
                flags
            )

            let tickCount = (ticks[1] &- ticks[0]) & timer.tickMask
            let duration = (Double(tickCount) * timer.period).rounded()
            guard result == VK_SUCCESS, let nanoseconds = UInt64(exactly: duration) else {
                continue
            }

            timer.times.frameCount += 1
            timer.times.totalNanoseconds &+= nanoseconds
            timer.times.lastFrameNanoseconds = nanoseconds
        }
    }
}
#endif
