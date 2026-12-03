#if os(Android) || os(Linux)
import CVulkan
import GPUCore
@testable import GPUCoreVulkan
import Testing

/// The timing and presentation of `VulkanDevice` frames, and how drawables turn.
@Suite(.serialized) struct VulkanFrameTests {
    private static let blue = GPUColor(red: 0, green: 0, blue: 1, alpha: 1)

    @Test func everyFinishedFrameIsTimed() throws {
        let test = try VulkanTestDevice(surfaces: false)

        if test.context.deviceReport.timestampValidBits == 0 {
            try Test.cancel("the graphics queue has no timestamps")
        }

        let target = try test.makeColorTarget(width: 4, height: 4)
        for _ in 0 ..< 3 {
            try test.device.beginFrame()
            try test.device.beginPass(VulkanTestDevice.pass(into: target, clearColor: Self.blue, area: nil))
            test.device.endPass()
            try test.device.endFrame()
        }

        test.device.waitUntilIdle()
        #expect(test.device.frameTimes?.frameCount == 3)
        test.finish()
    }

    /// An action run when a frame begins may draw a frame of its own, before the frame beginning takes its slot.
    @Test func anActionAfterFramesMayDrawAFrame() throws {
        let test = try VulkanTestDevice(surfaces: false)

        let firstTarget = try test.makeColorTarget(width: 2, height: 2)
        let secondTarget = try test.makeColorTarget(width: 2, height: 2)
        let green = GPUColor(red: 0, green: 1, blue: 0, alpha: 1)
        try Self.clear(firstTarget, to: Self.blue, on: test.device)

        var actionDrew = false
        test.device.afterSubmittedFrames {
            actionDrew = (try? Self.clear(secondTarget, to: green, on: test.device)) != nil
        }

        // The submitted frame must have finished for the next frame to run the action.
        for slot in test.device.slots {
            #expect(slot.waitUntilFinished() == VK_SUCCESS)
        }

        try Self.clear(firstTarget, to: green, on: test.device)

        #expect(actionDrew)
        #expect(test.device.readPixels(of: firstTarget) == VulkanTestDevice.rows(VulkanTestDevice.green, count: 4))
        #expect(test.device.readPixels(of: secondTarget) == VulkanTestDevice.rows(VulkanTestDevice.green, count: 4))
        test.finish()
    }

    @Test func aRectangleTurnsClockwiseWithItsTarget() {
        let topRow = GPUPixelRectangle(x: 1, y: 0, width: 2, height: 1)
        let quarter = VulkanDevice.turned(topRow, width: 10, height: 4, quarterTurns: 1)
        let half = VulkanDevice.turned(topRow, width: 10, height: 4, quarterTurns: 2)
        let threeQuarters = VulkanDevice.turned(topRow, width: 10, height: 4, quarterTurns: 3)

        #expect([quarter.offset.x, quarter.offset.y] == [3, 1])
        #expect([quarter.extent.width, quarter.extent.height] == [1, 2])
        #expect([half.offset.x, half.offset.y] == [7, 3])
        #expect([half.extent.width, half.extent.height] == [2, 1])
        #expect([threeQuarters.offset.x, threeQuarters.offset.y] == [0, 7])
    }

    /// Presents to a window an image reader consumes, the way an app presents to its views.
    @Test func aWindowPresentsAndRecreatesItsSwapchain() throws {
        #if os(Android)
        let test = try VulkanTestDevice(surfaces: true)

        let window = try #require(ImageReaderWindow(width: 64, height: 32))
        let surface = try #require(VulkanSurface.makeAndroid(context: test.context, window: window.window))
        #expect(test.device.pixelSize(of: surface) == GPUPixelSize(width: 64, height: 32))
        try Self.exerciseSwapchain(of: surface, on: test, afterEachFrame: { window.consumeLatestImage() })
        withExtendedLifetime(window) {}
        #else
        try Test.cancel("an ANativeWindow exists only on Android")
        #endif
    }

    /// A drawable no pass drew into is still moved to the layout it presents in.
    @Test func aDrawableNoPassDrewIntoPresents() throws {
        #if os(Android)
        let test = try VulkanTestDevice(surfaces: true)

        let window = try #require(ImageReaderWindow(width: 64, height: 32))
        let surface = try #require(VulkanSurface.makeAndroid(context: test.context, window: window.window))
        let size = GPUPixelSize(width: 64, height: 32)
        for _ in 0 ..< 3 {
            try test.device.beginFrame()
            let drawable = try test.device.nextDrawable(of: surface, size: size)
            try test.device.endFrame()

            #expect(drawable.layout == VK_IMAGE_LAYOUT_PRESENT_SRC_KHR)
            window.consumeLatestImage()
        }

        test.device.releaseSurface(surface)
        test.finish()
        withExtendedLifetime(window) {}
        #else
        try Test.cancel("an ANativeWindow exists only on Android")
        #endif
    }

    /// The same on a headless surface, where the driver has `VK_EXT_headless_surface`.
    @Test func aHeadlessSurfacePresentsAndRecreatesItsSwapchain() throws {
        let test = try VulkanTestDevice(surfaces: true)
        guard let surface = VulkanSurface.makeHeadless(context: test.context) else {
            try Test.cancel("the instance has no VK_EXT_headless_surface")
        }

        try Self.exerciseSwapchain(of: surface, on: test, afterEachFrame: {})
    }

    /// Recreates the swapchain after one `OUT_OF_DATE` and a resize, and recovers after a failed acquire.
    private static func exerciseSwapchain(
        of surface: VulkanSurface,
        on test: VulkanTestDevice,
        afterEachFrame: () -> Void
    ) throws {
        let size = GPUPixelSize(width: 64, height: 32)
        try present(frameCount: 3, of: surface, size: size, on: test.device, afterEachFrame: afterEachFrame)
        let swapchain = try #require(test.device.swapchains.first)
        #expect(swapchain.recreations == 1)

        swapchain.injectedAcquireResults = [VK_ERROR_OUT_OF_DATE_KHR]
        try present(frameCount: 1, of: surface, size: size, on: test.device, afterEachFrame: afterEachFrame)
        #expect(swapchain.recreations == 2)

        swapchain.injectedAcquireResults = [VK_ERROR_OUT_OF_DATE_KHR, VK_ERROR_OUT_OF_DATE_KHR]
        try test.device.beginFrame()
        #expect(throws: GPUError.surfaceUnavailable, performing: {
            try test.device.nextDrawable(of: surface, size: size)
        })

        try test.device.endFrame()
        try present(frameCount: 2, of: surface, size: size, on: test.device, afterEachFrame: afterEachFrame)

        test.device.releaseSurface(surface)
        #expect(test.device.swapchains.isEmpty)
        test.finish()
    }

    /// One frame with one pass that clears `target` to `color`.
    private static func clear(_ target: VulkanTexture, to color: GPUColor, on device: VulkanDevice) throws {
        try device.beginFrame()
        try device.beginPass(VulkanTestDevice.pass(into: target, clearColor: color, area: nil))
        device.endPass()
        try device.endFrame()
    }

    private static func present(
        frameCount: Int,
        of surface: VulkanSurface,
        size: GPUPixelSize,
        on device: VulkanDevice,
        afterEachFrame: () -> Void
    ) throws {
        for _ in 0 ..< frameCount {
            try device.beginFrame()
            let drawable = try device.nextDrawable(of: surface, size: size)
            let pass = GPURenderPass<VulkanTexture, VulkanDrawable>(
                target: .drawable(drawable),
                multisampledColor: nil,
                stencil: nil,
                clearColor: blue,
                area: nil
            )

            try device.beginPass(pass)
            device.endPass()
            try device.endFrame()
            afterEachFrame()
        }
    }
}
#endif
