#if os(Android) || os(Linux)
import GPUCore
@testable import GPUCoreVulkan
import Testing

/// Releasing a surface, while a frame holds its drawable or while actions run that change the swapchains.
@Suite(.serialized) struct VulkanSurfaceReleaseTests {
    private static let size = GPUPixelSize(width: 64, height: 32)

    /// The frame holding the surface's drawable is submitted first, so nothing it recorded uses a destroyed image.
    @Test func releasingTheSurfaceOfTheFramesDrawableSubmitsTheFrame() throws {
        #if os(Android)
        let test = try VulkanTestDevice(surfaces: true)
        let window = try #require(ImageReaderWindow(width: 64, height: 32))
        let surface = try #require(VulkanSurface.makeAndroid(context: test.context, window: window.window))

        try test.device.beginFrame()
        _ = try test.device.nextDrawable(of: surface, size: Self.size)
        test.device.releaseSurface(surface)
        #expect(test.device.frame == nil)
        #expect(test.device.swapchains.isEmpty)

        test.finish()
        withExtendedLifetime(window) {}
        #else
        try Test.cancel("an ANativeWindow exists only on Android")
        #endif
    }

    /// Releasing waits for the frames, which runs the actions after them, and an action may release another surface.
    @Test func anActionMayReleaseAnotherSurfaceWhileOneIsReleased() throws {
        #if os(Android)
        let test = try VulkanTestDevice(surfaces: true)
        let windows = try (0 ..< 2).map { _ in try #require(ImageReaderWindow(width: 64, height: 32)) }
        let surfaces = try windows.map {
            try #require(VulkanSurface.makeAndroid(context: test.context, window: $0.window))
        }

        for (surface, window) in zip(surfaces, windows) {
            try test.device.beginFrame()
            _ = try test.device.nextDrawable(of: surface, size: Self.size)
            try test.device.endFrame()
            window.consumeLatestImage()
        }

        test.device.afterSubmittedFrames { test.device.releaseSurface(surfaces[0]) }
        test.device.releaseSurface(surfaces[1])
        #expect(test.device.swapchains.isEmpty)

        test.finish()
        withExtendedLifetime(windows) {}
        #else
        try Test.cancel("an ANativeWindow exists only on Android")
        #endif
    }
}
#endif
