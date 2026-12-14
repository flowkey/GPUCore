#if os(Android) || os(Linux)
import CVulkan
import GPUCore
@testable import GPUCoreVulkan
import Testing

extension VulkanFaultTests {
    /// The framebuffers `VulkanDevice` makes and destroys, seen in what reaches the driver.
    ///
    /// It is nested in `VulkanFaultTests`, so its tests run one at a time with the others that replace functions.
    @Suite struct Framebuffers {
        private static let red = GPUColor(red: 1, green: 0, blue: 0, alpha: 1)

        /// Clearing and loading passes have different render passes, which are compatible, so they share one.
        @Test func aTextureKeepsOneFramebufferUntilItIsDestroyed() throws {
            let test = try VulkanTestDevice(surfaces: false, replacingFunctions: VulkanFaults.replace)
            var target: VulkanTexture? = try test.makeColorTarget(width: 2, height: 2)
            let view = try #require(target?.view)

            for clearColor in [Self.red, nil, Self.red] {
                let pass = try VulkanTestDevice.pass(into: #require(target), clearColor: clearColor, area: nil)
                try test.device.beginFrame()
                try test.device.beginPass(pass)
                test.device.endPass()
                try test.device.endFrame()
            }

            test.device.waitUntilIdle()
            let framebuffers = VulkanFaults.state.withLock { $0.createdFramebuffers }
            #expect(framebuffers.count == 1)
            #expect(VulkanFaults.state.withLock { $0.destructions }.isEmpty)

            target = nil
            let destructions = VulkanFaults.state.withLock { $0.destructions }
            #expect(destructions == framebuffers.map { .framebuffer($0) } + [.view(view)])
            test.finish()
        }

        /// The client may make a pass's other attachments for that pass alone, so its framebuffer goes with the frame.
        @Test func aPassWithAMultisampledColorMakesAFramebufferEachFrame() throws {
            let test = try VulkanTestDevice(surfaces: false, replacingFunctions: VulkanFaults.replace)
            let target = try test.makeColorTarget(width: 4, height: 4)
            for _ in 0 ..< 2 {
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
                    clearColor: Self.red,
                    area: nil
                )

                try test.device.beginFrame()
                try test.device.beginPass(pass)
                test.device.endPass()
                try test.device.endFrame()
            }

            test.device.waitUntilIdle()
            let framebuffers = VulkanFaults.state.withLock { $0.createdFramebuffers }
            let destructions = VulkanFaults.state.withLock { $0.destructions }
            #expect(framebuffers.count == 2)
            #expect(framebuffers.allSatisfy { destructions.contains(.framebuffer($0)) })
            test.finish()
        }

        /// Each swapchain image keeps its framebuffer until the swapchain is destroyed, which destroys it first.
        @Test func aDrawableImageKeepsOneFramebufferUntilItsSwapchainIsDestroyed() throws {
            #if os(Android)
            let test = try VulkanTestDevice(surfaces: true, replacingFunctions: VulkanFaults.replace)
            let window = try #require(ImageReaderWindow(width: 64, height: 32))
            let surface = try #require(VulkanSurface.makeAndroid(context: test.context, window: window.window))

            // More frames than the swapchain has images, so every image is drawn into more than once.
            let frameCount = 24
            var imageIndices: Set<UInt32> = []
            for _ in 0 ..< frameCount {
                try imageIndices.insert(Self.drawFrame(into: surface, of: window, on: test))
            }

            let framebuffers = VulkanFaults.state.withLock { $0.createdFramebuffers }
            #expect(imageIndices.count < frameCount)
            #expect(framebuffers.count == imageIndices.count)

            let views = try #require(test.device.swapchains.first?.resources?.views)
            test.device.releaseSurface(surface)
            let destructions = VulkanFaults.state.withLock { $0.destructions }
            let viewDestructions = views.map(VulkanFaults.Destruction.view)
            let firstView = try #require(destructions.firstIndex { viewDestructions.contains($0) })
            #expect(framebuffers.allSatisfy { destructions[..<firstView].contains(.framebuffer($0)) })

            test.finish()
            withExtendedLifetime(window) {}
            #else
            try Test.cancel("an ANativeWindow exists only on Android")
            #endif
        }

        /// Retired resources keep their framebuffers until their frames have finished, then destroy them first.
        @Test func aRecreatedSwapchainDestroysItsFramebuffersBeforeItsViews() throws {
            #if os(Android)
            let test = try VulkanTestDevice(surfaces: true, replacingFunctions: VulkanFaults.replace)
            let window = try #require(ImageReaderWindow(width: 64, height: 32))
            let surface = try #require(VulkanSurface.makeAndroid(context: test.context, window: window.window))

            for _ in 0 ..< 8 {
                try Self.drawFrame(into: surface, of: window, on: test)
            }

            let swapchain = try #require(test.device.swapchains.first)
            let retiredViews = try #require(swapchain.resources?.views)
            let retiredFramebuffers = VulkanFaults.state.withLock { $0.createdFramebuffers }
            swapchain.isOutOfDate = true
            for _ in 0 ..< 8 {
                try Self.drawFrame(into: surface, of: window, on: test)
            }

            #expect(swapchain.recreations == 2)
            let destructions = VulkanFaults.state.withLock { $0.destructions }
            let viewDestructions = retiredViews.map(VulkanFaults.Destruction.view)
            let firstView = try #require(destructions.firstIndex { viewDestructions.contains($0) })
            #expect(retiredFramebuffers.allSatisfy { destructions[..<firstView].contains(.framebuffer($0)) })

            let framebuffers = VulkanFaults.state.withLock { $0.createdFramebuffers }
            #expect(framebuffers.count > retiredFramebuffers.count)

            test.device.releaseSurface(surface)
            test.finish()
            withExtendedLifetime(window) {}
            #else
            try Test.cancel("an ANativeWindow exists only on Android")
            #endif
        }

        #if os(Android)
        /// Clears the surface's next drawable in a frame of its own, and returns the drawable's image index.
        @discardableResult
        private static func drawFrame(
            into surface: VulkanSurface,
            of window: ImageReaderWindow,
            on test: VulkanTestDevice
        ) throws -> UInt32 {
            try test.device.beginFrame()
            let drawable = try test.device.nextDrawable(of: surface, size: GPUPixelSize(width: 64, height: 32))
            let pass = GPURenderPass<VulkanTexture, VulkanDrawable>(
                target: .drawable(drawable),
                multisampledColor: nil,
                stencil: nil,
                clearColor: red,
                area: nil
            )

            try test.device.beginPass(pass)
            test.device.endPass()
            try test.device.endFrame()
            window.consumeLatestImage()
            return drawable.imageIndex
        }
        #endif
    }
}
#endif
