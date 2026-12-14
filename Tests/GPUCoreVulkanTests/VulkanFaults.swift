#if os(Android) || os(Linux)
import CVulkan
@testable import GPUCoreVulkan
import Synchronization

/// Device functions that return injected results, or record what the device asked of the driver, around the driver's.
///
/// A replacement is a C function, which can't capture, so the driver's functions, the injected results and the records
/// live here. Only `VulkanFaultTests` uses them, one test at a time.
enum VulkanFaults {
    struct Submission {
        let waitSemaphoreCount: UInt32
        let commandBufferCount: UInt32
    }

    enum Destruction: Equatable {
        case framebuffer(VkFramebuffer)
        case view(VkImageView)
    }

    struct State {
        var waitForFences: PFN_vkWaitForFences?
        var queueSubmit: PFN_vkQueueSubmit?
        var resetCommandPool: PFN_vkResetCommandPool?

        var pipelineBarrier: PFN_vkCmdPipelineBarrier?
        var createRenderPass: PFN_vkCreateRenderPass?
        var draw: PFN_vkCmdDraw?
        var setViewport: PFN_vkCmdSetViewport?
        var createFramebuffer: PFN_vkCreateFramebuffer?
        var destroyFramebuffer: PFN_vkDestroyFramebuffer?
        var destroyImageView: PFN_vkDestroyImageView?

        var waitResults: [VkResult] = []
        var submitResults: [VkResult] = []

        var submissions: [Submission] = []
        var poolResetCount = 0

        var memoryBarrierDestinations: [(stages: UInt32, access: UInt32)] = []
        var multisampledLoadOperations: [VkAttachmentLoadOp] = []
        var drawCount = 0
        var viewports: [VkViewport] = []
        var createdFramebuffers: [VkFramebuffer] = []
        var destructions: [Destruction] = []
    }

    static let state = Mutex(State())

    /// Keeps the driver's functions and puts the replacements in their place, with nothing injected or recorded.
    static func replace(_ functions: inout VulkanFunctions) {
        state.withLock { state in
            state = State()
            state.waitForFences = functions.vkWaitForFences
            state.queueSubmit = functions.vkQueueSubmit
            state.resetCommandPool = functions.vkResetCommandPool

            state.pipelineBarrier = functions.vkCmdPipelineBarrier
            state.createRenderPass = functions.vkCreateRenderPass
            state.draw = functions.vkCmdDraw
            state.setViewport = functions.vkCmdSetViewport
            state.createFramebuffer = functions.vkCreateFramebuffer
            state.destroyFramebuffer = functions.vkDestroyFramebuffer
            state.destroyImageView = functions.vkDestroyImageView
        }

        functions.vkWaitForFences = waitForFences
        functions.vkQueueSubmit = queueSubmit
        functions.vkResetCommandPool = resetCommandPool

        functions.vkCmdPipelineBarrier = pipelineBarrier
        functions.vkCreateRenderPass = createRenderPass
        functions.vkCmdDraw = draw
        functions.vkCmdSetViewport = setViewport
        functions.vkCreateFramebuffer = createFramebuffer
        functions.vkDestroyFramebuffer = destroyFramebuffer
        functions.vkDestroyImageView = destroyImageView
    }

    /// Returns the next injected wait result instead of waiting.
    private static let waitForFences: PFN_vkWaitForFences = { device, fenceCount, fences, waitsForAll, timeout in
        let injectedResult = state.withLock { $0.waitResults.isEmpty ? nil : $0.waitResults.removeFirst() }
        guard let driverWait = state.withLock({ $0.waitForFences }) else {
            return VK_ERROR_INITIALIZATION_FAILED
        }

        return injectedResult ?? driverWait(device, fenceCount, fences, waitsForAll, timeout)
    }

    /// Records each submission, and returns the next injected submit result instead of submitting.
    private static let queueSubmit: PFN_vkQueueSubmit = { queue, submitCount, submits, fence in
        let submission = submits.map {
            Submission(
                waitSemaphoreCount: $0.pointee.waitSemaphoreCount,
                commandBufferCount: $0.pointee.commandBufferCount
            )
        }

        let injectedResult = state.withLock { state in
            if let submission {
                state.submissions.append(submission)
            }

            return state.submitResults.isEmpty ? nil : state.submitResults.removeFirst()
        }

        guard let driverSubmit = state.withLock({ $0.queueSubmit }) else {
            return VK_ERROR_INITIALIZATION_FAILED
        }

        return injectedResult ?? driverSubmit(queue, submitCount, submits, fence)
    }

    private static let resetCommandPool: PFN_vkResetCommandPool = { device, pool, flags in
        let driverReset = state.withLock { state in
            state.poolResetCount &+= 1
            return state.resetCommandPool
        }

        return driverReset?(device, pool, flags) ?? VK_ERROR_INITIALIZATION_FAILED
    }

    /// Records the destination of each memory barrier.
    private static let pipelineBarrier: PFN_vkCmdPipelineBarrier = {
        commandBuffer, sourceStages, destinationStages, dependencies, memoryBarrierCount, memoryBarriers,
        bufferBarrierCount, bufferBarriers, imageBarrierCount, imageBarriers in
        let barriers = UnsafeBufferPointer(start: memoryBarriers, count: Int(clamping: memoryBarrierCount))
        let destinations = barriers.map { (stages: destinationStages, access: $0.dstAccessMask) }
        let driverBarrier = state.withLock { state in
            state.memoryBarrierDestinations.append(contentsOf: destinations)
            return state.pipelineBarrier
        }

        driverBarrier?(
            commandBuffer,
            sourceStages,
            destinationStages,
            dependencies,
            memoryBarrierCount,
            memoryBarriers,
            bufferBarrierCount,
            bufferBarriers,
            imageBarrierCount,
            imageBarriers
        )
    }

    /// Records the load operation of each multisampled attachment.
    private static let createRenderPass: PFN_vkCreateRenderPass = { device, description, allocator, renderPass in
        let attachmentCount = Int(clamping: description?.pointee.attachmentCount ?? 0)
        let attachments = UnsafeBufferPointer(start: description?.pointee.pAttachments, count: attachmentCount)
        let multisampled = attachments.filter { $0.samples == VK_SAMPLE_COUNT_4_BIT }
        let driverCreate = state.withLock { state in
            state.multisampledLoadOperations.append(contentsOf: multisampled.map { $0.loadOp })
            return state.createRenderPass
        }

        return driverCreate?(device, description, allocator, renderPass) ?? VK_ERROR_INITIALIZATION_FAILED
    }

    private static let draw: PFN_vkCmdDraw = { commandBuffer, vertexCount, instanceCount, firstVertex, firstInstance in
        let driverDraw = state.withLock { state in
            state.drawCount &+= 1
            return state.draw
        }

        driverDraw?(commandBuffer, vertexCount, instanceCount, firstVertex, firstInstance)
    }

    private static let setViewport: PFN_vkCmdSetViewport = {
        commandBuffer, firstViewport, viewportCount, viewportPointer in
        let viewports = UnsafeBufferPointer(start: viewportPointer, count: Int(clamping: viewportCount))
        let driverSetViewport = state.withLock { state in
            state.viewports.append(contentsOf: viewports)
            return state.setViewport
        }

        driverSetViewport?(commandBuffer, firstViewport, viewportCount, viewportPointer)
    }

    private static let createFramebuffer: PFN_vkCreateFramebuffer = { device, description, allocator, framebuffer in
        guard let driverCreate = state.withLock({ $0.createFramebuffer }) else {
            return VK_ERROR_INITIALIZATION_FAILED
        }

        let result = driverCreate(device, description, allocator, framebuffer)
        if result == VK_SUCCESS, let created = framebuffer?.pointee {
            state.withLock { $0.createdFramebuffers.append(created) }
        }

        return result
    }

    private static let destroyFramebuffer: PFN_vkDestroyFramebuffer = { device, framebuffer, allocator in
        let driverDestroy = state.withLock { state in
            state.destructions.append(.framebuffer(framebuffer))
            return state.destroyFramebuffer
        }

        driverDestroy?(device, framebuffer, allocator)
    }

    private static let destroyImageView: PFN_vkDestroyImageView = { device, view, allocator in
        let driverDestroy = state.withLock { state in
            state.destructions.append(.view(view))
            return state.destroyImageView
        }

        driverDestroy?(device, view, allocator)
    }
}
#endif
