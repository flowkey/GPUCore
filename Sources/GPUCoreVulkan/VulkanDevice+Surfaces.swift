#if os(Android) || os(Linux)
import CVulkan
import GPUCore

extension VulkanDevice {
    /// The most surfaces a device keeps swapchains for. Drawing to another retires the least recently drawn.
    static let maximumSwapchainCount = 8

    /// The surface's current extent, in the orientation the client draws. Nil when the swapchain decides it.
    public func pixelSize(of surface: VulkanSurface) -> GPUPixelSize? {
        var capabilities = VkSurfaceCapabilitiesKHR()
        guard
            let getCapabilities = context.instanceFunctions.vkGetPhysicalDeviceSurfaceCapabilitiesKHR,
            getCapabilities(context.physicalDevice, surface.surface, &capabilities) == VK_SUCCESS
        else {
            return nil
        }

        // The largest width means the swapchain decides the extent.
        let extent = capabilities.currentExtent
        if extent.width == UInt32.max {
            return nil
        }

        return GPUPixelSize(width: Int(clamping: extent.width), height: Int(clamping: extent.height))
    }

    /// Submits a frame holding a drawable of `surface` without presenting it, then waits before destroying.
    ///
    /// The index is looked up after the wait, because actions run while waiting may change the swapchains.
    public func releaseSurface(_ surface: VulkanSurface) {
        guard swapchains.contains(where: { $0.surface === surface }) else {
            return
        }

        if frame?.drawable?.swapchain.surface === surface {
            submitAbandonedFrame()
        }

        waitUntilIdle()
        guard let swapchainIndex = swapchains.firstIndex(where: { $0.surface === surface }) else {
            return
        }

        swapchains[swapchainIndex].resources?.destroy(context: context)
        swapchains.remove(at: swapchainIndex)
    }

    /// The next image of the surface's swapchain, which is made or remade first when it doesn't fit.
    ///
    /// The swapchain takes the surface's rotation, so the drawable reports the quarter turns the client draws with.
    public func nextDrawable(of surface: VulkanSurface, size: GPUPixelSize) throws(GPUError) -> VulkanDrawable {
        guard
            let slot = frame?.slot,
            frame?.drawable == nil,
            frame?.pass == nil,
            let width = UInt32(exactly: size.width),
            let height = UInt32(exactly: size.height),
            width > 0,
            height > 0
        else {
            throw .invalidUse
        }

        let swapchain = swapchain(for: surface)
        let sizeChanged = swapchain.requestedWidth != width || swapchain.requestedHeight != height
        if swapchain.resources == nil || swapchain.isOutOfDate || swapchain.extentChanged || sizeChanged {
            try recreate(swapchain, width: width, height: height)
        }

        let imageIndex = try acquire(swapchain, signaling: slot.acquired)
        guard let drawable = VulkanDrawable(swapchain: swapchain, imageIndex: imageIndex) else {
            throw .surfaceUnavailable
        }

        frame?.drawable = drawable
        return drawable
    }

    /// Presents the drawable once its frame's commands have signaled `renderFinished`.
    ///
    /// A swapchain the surface no longer fits is remade before the next acquire.
    func present(_ drawable: VulkanDrawable) throws(GPUError) {
        let swapchain = drawable.swapchain
        guard let queuePresent = context.functions.vkQueuePresentKHR, let resources = swapchain.resources else {
            throw .surfaceUnavailable
        }

        let waitSemaphores: [VulkanNullable<VkSemaphore>] = [drawable.renderFinished]
        let swapchainHandles: [VulkanNullable<VkSwapchainKHR>] = [resources.swapchain]
        let imageIndices = [drawable.imageIndex]
        let result = context.withQueue { queue in
            CVulkanQueuePresent(queuePresent, queue, 1, waitSemaphores, 1, swapchainHandles, imageIndices)
        }

        switch result {
        case VK_SUCCESS: return
        case VK_SUBOPTIMAL_KHR: swapchain.extentChanged = swapchain.surfaceDiffers()
        case VK_ERROR_DEVICE_LOST: throw .deviceLost
        default: swapchain.isOutOfDate = true
        }
    }

    /// The cached swapchain of `surface`, made on first use and moved to the end as the most recently drawn.
    private func swapchain(for surface: VulkanSurface) -> VulkanSwapchain {
        if let swapchainIndex = swapchains.firstIndex(where: { $0.surface === surface }) {
            let swapchain = swapchains.remove(at: swapchainIndex)
            swapchains.append(swapchain)
            return swapchain
        }

        let swapchain = VulkanSwapchain(surface: surface)
        swapchains.append(swapchain)
        if swapchains.count > Self.maximumSwapchainCount, let resources = swapchains.removeFirst().resources {
            retire(resources)
        }

        return swapchain
    }

    private func recreate(_ swapchain: VulkanSwapchain, width: UInt32, height: UInt32) throws(GPUError) {
        let (result, retiredResources) = swapchain.recreate(width: width, height: height)
        if let retiredResources {
            retire(retiredResources)
        }

        if result == VK_ERROR_DEVICE_LOST {
            throw .deviceLost
        }

        if result != VK_SUCCESS {
            throw .surfaceUnavailable
        }
    }

    /// The index of the swapchain's next image, signaling `semaphore` once it is free.
    ///
    /// The acquire responds to each result as follows:
    /// - `OUT_OF_DATE` remakes the swapchain and tries once more.
    /// - `SUBOPTIMAL` draws anyway, and remakes the swapchain before the next acquire when the surface's extent or
    ///   rotation changed.
    private func acquire(_ swapchain: VulkanSwapchain, signaling semaphore: VkSemaphore) throws(GPUError) -> UInt32 {
        for attempt in 0 ..< 2 {
            guard let resources = swapchain.resources, let acquireNext = context.functions.vkAcquireNextImageKHR else {
                throw .surfaceUnavailable
            }

            var imageIndex: UInt32 = 0
            let swapchainHandle = resources.swapchain
            let result = if swapchain.injectedAcquireResults.isEmpty {
                acquireNext(context.device, swapchainHandle, UInt64.max, semaphore, VK_NULL_HANDLE, &imageIndex)
            } else {
                swapchain.injectedAcquireResults.removeFirst()
            }

            switch result {
            case VK_SUCCESS: return imageIndex
            case VK_ERROR_DEVICE_LOST: throw .deviceLost

            case VK_SUBOPTIMAL_KHR:
                swapchain.extentChanged = swapchain.surfaceDiffers()
                return imageIndex

            case VK_ERROR_OUT_OF_DATE_KHR where attempt == 0:
                try recreate(swapchain, width: swapchain.requestedWidth, height: swapchain.requestedHeight)

            default:
                swapchain.isOutOfDate = result == VK_ERROR_OUT_OF_DATE_KHR
                throw .surfaceUnavailable
            }
        }

        throw .surfaceUnavailable
    }

    /// Destroys `resources` one frame after the frame being recorded, since presenting may still wait on their
    /// semaphores after the last frame that used them has finished.
    private func retire(_ resources: VulkanSwapchainResources) {
        retiredSwapchainResources.append((serial: submittedSerial &+ 2, resources: resources))
    }
}
#endif
