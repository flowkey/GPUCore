#if os(Android) || os(Linux)
import CVulkan
import GPUCore
@testable import GPUCoreVulkan
import Testing

/// What `VulkanDevice` does when the driver fails, and what it records where no driver shows a difference.
@Suite(.serialized) struct VulkanFaultTests {
    @Test func aFailedFrameWaitThrowsAndLeavesThePoolAlone() throws {
        let test = try VulkanTestDevice(surfaces: false, replacingFunctions: VulkanFaults.replace)
        VulkanFaults.state.withLock { $0.waitResults = [VK_ERROR_DEVICE_LOST, VK_TIMEOUT] }

        #expect(throws: GPUError.deviceLost, performing: { try test.device.beginFrame() })
        #expect(throws: GPUError.outOfMemory, performing: { try test.device.beginFrame() })
        #expect(VulkanFaults.state.withLock { $0.poolResetCount } == 0)

        try test.device.beginFrame()
        try test.device.endFrame()
        test.finish()
    }

    /// A frame whose submission fails still waits for its drawable's acquire, so the semaphore can be signaled again.
    @Test func aFailedSubmissionStillWaitsForTheAcquire() throws {
        #if os(Android)
        let test = try VulkanTestDevice(surfaces: true, replacingFunctions: VulkanFaults.replace)
        let window = try #require(ImageReaderWindow(width: 64, height: 32))
        let surface = try #require(VulkanSurface.makeAndroid(context: test.context, window: window.window))
        let size = GPUPixelSize(width: 64, height: 32)

        try test.device.beginFrame()
        _ = try test.device.nextDrawable(of: surface, size: size)
        VulkanFaults.state.withLock { $0.submitResults = [VK_ERROR_OUT_OF_DEVICE_MEMORY] }
        #expect(throws: GPUError.outOfMemory, performing: { try test.device.endFrame() })

        let fallback = VulkanFaults.state.withLock { $0.submissions.last }
        #expect(fallback?.commandBufferCount == 0)
        #expect(fallback?.waitSemaphoreCount == 1)

        // Each frame slot's acquire semaphore is signaled again, which validation checks.
        for _ in 0 ..< 4 {
            try test.device.beginFrame()
            _ = try test.device.nextDrawable(of: surface, size: size)
            try test.device.endFrame()
            window.consumeLatestImage()
        }

        test.device.releaseSurface(surface)
        test.finish()
        withExtendedLifetime(window) {}
        #else
        try Test.cancel("an ANativeWindow exists only on Android")
        #endif
    }

    /// Waiting for the queue makes the copy visible to the device only, so read-back needs a barrier to the host.
    @Test func readBackMakesTheCopyVisibleToTheHost() throws {
        let test = try VulkanTestDevice(surfaces: false, replacingFunctions: VulkanFaults.replace)
        let target = try test.makeColorTarget(width: 2, height: 2)
        _ = try #require(test.device.readPixels(of: target))

        let host = VK_PIPELINE_STAGE_HOST_BIT.rawValue
        let hostRead = VK_ACCESS_HOST_READ_BIT.rawValue
        let destinations = VulkanFaults.state.withLock { $0.memoryBarrierDestinations }
        #expect(destinations.contains { $0.stages & host != 0 && $0.access & hostRead != 0 })
        test.finish()
    }

    /// A multisampled color holds nothing between passes, so a pass without a clear color clears it to zero.
    @Test func aMultisampledColorIsAlwaysCleared() throws {
        let test = try VulkanTestDevice(surfaces: false, replacingFunctions: VulkanFaults.replace)
        let target = try test.makeColorTarget(width: 4, height: 4)
        let multisampled = try test.makeTexture(
            width: 4,
            height: 4,
            format: .rgba8Unorm,
            sampleCount: 4,
            usage: .renderTarget
        )

        let pass = GPURenderPass<VulkanTexture, VulkanDrawable>(
            target: .texture(target),
            multisampledColor: multisampled,
            stencil: nil,
            clearColor: nil,
            area: nil
        )

        try test.device.beginFrame()
        try test.device.beginPass(pass)
        test.device.endPass()
        try test.device.endFrame()

        let loadOperations = VulkanFaults.state.withLock { $0.multisampledLoadOperations }
        #expect(loadOperations.isEmpty == false)
        #expect(loadOperations.allSatisfy { $0 == VK_ATTACHMENT_LOAD_OP_CLEAR })
        test.finish()
    }
}
#endif
