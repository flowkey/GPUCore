#if os(Android) || os(Linux)
import CVulkan
import GPUCore

/// `GPUDevice` on Vulkan 1.1, drawing on a `VulkanContext` it shares with any other devices made on it.
///
/// Two frames are in flight. Buffer writes go through staging chunks into device-local buffers, and texture uploads,
/// copies and mipmaps are recorded before the next frame's passes. Every object a frame's commands use is kept alive
/// until that frame has finished, so releasing one never waits.
///
/// Devices on one context share its queue, so one can draw into a texture that another samples. The drawing device's
/// frame must be submitted, with `endFrame`, before the sampling device submits its own. A new texture is ready for
/// other devices once the device that made it has submitted a frame, which readies its layout.
public final class VulkanDevice: GPUDevice {
    public typealias Buffer = VulkanBuffer
    public typealias Texture = VulkanTexture
    public typealias Sampler = VulkanSampler

    public typealias ShaderLibrary = VulkanShaderLibrary
    public typealias Pipeline = VulkanPipeline

    public typealias Surface = VulkanSurface
    public typealias Drawable = VulkanDrawable

    static let framesInFlight = 2

    public let context: VulkanContext
    public let maximumTextureSize: Int
    /// A layout with only the uniform push constants, which every pipeline's layout is compatible with.
    let uniformLayout: VkPipelineLayout
    /// The vertex input and viewport limits that state is checked against.
    let limits: VkPhysicalDeviceLimits

    let slots: [VulkanFrameSlot]
    var slotIndex = 0
    /// Frames submitted so far. The next frame's serial is one more.
    var submittedSerial: UInt64 = 0
    /// The newest serial whose frame has finished on the GPU.
    var finishedSerial: UInt64 = 0

    var frame: VulkanFrame?
    var timer: VulkanFrameTimer?

    var uploads = UploadQueue<VulkanBuffer, VulkanBuffer>()
    /// Texture uploads, copies and mipmaps, recorded in call order before the next frame's passes.
    var pendingCommands: [VulkanPendingCommand] = []
    /// Hardware-buffer textures acquired for the next frame, handed back to their producer at its end.
    var pendingForeignReleases: [VulkanTexture] = []
    var actionsAfterFrames: [(serial: UInt64, action: () -> Void)] = []

    var renderPasses: [VulkanRenderPassKey: VkRenderPass] = [:]
    /// One per surface drawn to, the most recently used last.
    var swapchains: [VulkanSwapchain] = []
    /// Replaced swapchains, destroyed once the frame of their serial has finished.
    var retiredSwapchainResources: [(serial: UInt64, resources: VulkanSwapchainResources)] = []

    /// A device on `context`, which may be shared with other devices. Nil when the device refuses its frame objects.
    public init?(context: VulkanContext) {
        let slots = (0 ..< Self.framesInFlight).compactMap { _ in VulkanFrameSlot(context: context) }
        guard slots.count == Self.framesInFlight, let uniformLayout = context.makePipelineLayout(setLayout: nil) else {
            return nil
        }

        var properties = VkPhysicalDeviceProperties()
        context.instanceFunctions.vkGetPhysicalDeviceProperties(context.physicalDevice, &properties)

        self.context = context
        self.slots = slots
        self.uniformLayout = uniformLayout
        limits = properties.limits
        maximumTextureSize = Int(clamping: properties.limits.maxImageDimension2D)
        timer = VulkanFrameTimer(context: context, slotCount: Self.framesInFlight)
    }

    deinit {
        waitUntilIdle()
        for swapchain in swapchains {
            swapchain.resources?.destroy(context: context)
        }

        for renderPass in renderPasses.values {
            context.functions.vkDestroyRenderPass(context.device, renderPass, nil)
        }

        context.functions.vkDestroyPipelineLayout(context.device, uniformLayout, nil)
    }

    public func afterSubmittedFrames(_ action: @escaping () -> Void) {
        if submittedSerial <= finishedSerial {
            action()
            return
        }

        actionsAfterFrames.append((submittedSerial, action))
    }

    public func waitUntilIdle() {
        for slot in slots {
            _ = slot.waitUntilFinished()
        }

        // Presentation may still wait on the swapchains' semaphores after the frames have finished.
        _ = context.withQueue { context.functions.vkQueueWaitIdle($0) }
        finishFrames(upTo: submittedSerial)
        destroyRetiredSwapchains(upTo: UInt64.max)
        runActionsAfterFinishedFrames()
    }

    /// Lets go of what the frames up to `serial` used.
    func finishFrames(upTo serial: UInt64) {
        finishedSerial = max(finishedSerial, serial)
        collectFrameTimes()

        for slot in slots where slot.serial <= finishedSerial && slot !== frame?.slot {
            slot.recycle()
        }

        uploads.reclaim(finishedSerial: finishedSerial, release: { _ in })
        destroyRetiredSwapchains(upTo: finishedSerial)
    }

    /// Runs the actions waiting for frames that have finished.
    ///
    /// They are taken off the list first, because an action may draw frames of its own and finish more.
    func runActionsAfterFinishedFrames() {
        let readyActions = actionsAfterFrames.filter { $0.serial <= finishedSerial }
        actionsAfterFrames.removeAll(where: { $0.serial <= finishedSerial })
        for readyAction in readyActions {
            readyAction.action()
        }
    }
}

extension VulkanDevice {
    private func destroyRetiredSwapchains(upTo serial: UInt64) {
        for retired in retiredSwapchainResources where retired.serial <= serial {
            retired.resources.destroy(context: context)
        }

        retiredSwapchainResources.removeAll(where: { $0.serial <= serial })
    }
}

/// Commands recorded before the next frame's passes, and the objects they use.
///
/// A frame keeps it until it has finished, and with it everything its closure captured.
final class VulkanPendingCommand {
    let record: (VkCommandBuffer) -> Void

    init(record: @escaping (VkCommandBuffer) -> Void) {
        self.record = record
    }
}
#endif
