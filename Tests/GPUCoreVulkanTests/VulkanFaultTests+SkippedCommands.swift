#if os(Android) || os(Linux)
import CVulkan
import GPUCore
@testable import GPUCoreVulkan
import Testing

extension VulkanFaultTests {
    /// Draws and viewports `VulkanDevice` skips or clamps, seen in what reaches the driver.
    ///
    /// It is nested in `VulkanFaultTests`, so its tests run one at a time with the others that replace functions.
    @Suite struct SkippedCommands {
        @Test func aDrawWithoutItsTexturesIsSkipped() throws {
            let test = try VulkanTestDevice(surfaces: false, replacingFunctions: VulkanFaults.replace)
            let pipeline = try test.makeCopyPipeline(on: test.device, fixedSampler: nil)
            let target = try test.makeColorTarget(width: 2, height: 2)

            try test.device.beginFrame()
            try test.device.beginPass(VulkanTestDevice.pass(into: target, clearColor: nil, area: nil))
            test.device.setPipeline(pipeline)
            test.drawTriangle()

            test.device.endPass()
            try test.device.endFrame()
            #expect(VulkanFaults.state.withLock { $0.drawCount } == 0)
            test.finish()
        }

        /// The fill pipeline reads 8 bytes a vertex from slot 0, so a triangle needs 24 bytes bound there.
        @Test func aDrawReadingPastItsVertexBuffersIsSkipped() throws {
            let test = try VulkanTestDevice(surfaces: false, replacingFunctions: VulkanFaults.replace)
            let target = try test.makeColorTarget(width: 2, height: 2)
            let triangle = try test.makeTriangle(above: -1)
            let pipeline = try test.makeFillPipeline(
                colorFormat: .rgba8Unorm,
                sampleCount: 1,
                colorOutput: .replace,
                stencil: nil
            )

            try test.device.beginFrame()
            try test.device.beginPass(VulkanTestDevice.pass(into: target, clearColor: nil, area: nil))
            test.device.setPipeline(pipeline)
            test.drawTriangle()
            #expect(VulkanFaults.state.withLock { $0.drawCount } == 0)

            test.device.setVertexBuffer(triangle, offset: 8, slot: 0)
            test.drawTriangle()
            #expect(VulkanFaults.state.withLock { $0.drawCount } == 0)

            test.device.draw(vertexCount: 2, instanceCount: 1, firstVertex: 0, firstInstance: 0)
            #expect(VulkanFaults.state.withLock { $0.drawCount } == 1)

            test.device.endPass()
            try test.device.endFrame()
            test.finish()
        }

        /// A vertex buffer slot at or past the device's last binding is refused.
        @Test func aVertexBufferPastTheLastBindingIsRefused() throws {
            let test = try VulkanTestDevice(surfaces: false)
            let target = try test.makeColorTarget(width: 2, height: 2)
            let triangle = try test.makeTriangle(above: -1)
            let pastTheLastBinding = Int(test.device.limits.maxVertexInputBindings)

            try test.device.beginFrame()
            try test.device.beginPass(VulkanTestDevice.pass(into: target, clearColor: nil, area: nil))
            test.device.setVertexBuffer(triangle, offset: 0, slot: pastTheLastBinding)
            #expect(test.device.frame?.pass?.boundByteCounts.isEmpty == true)

            test.device.endPass()
            try test.device.endFrame()
            test.finish()
        }

        /// A viewport without pixels is skipped, and one past the device's limits is clamped to them.
        @Test func anEmptyViewportIsSkippedAndAHugeOneIsClamped() throws {
            let test = try VulkanTestDevice(surfaces: false, replacingFunctions: VulkanFaults.replace)
            let target = try test.makeColorTarget(width: 2, height: 2)
            let huge = 1 << 20

            try test.device.beginFrame()
            try test.device.beginPass(VulkanTestDevice.pass(into: target, clearColor: nil, area: nil))
            let viewportCount = VulkanFaults.state.withLock { $0.viewports.count }
            test.device.setViewport(GPUPixelRectangle(x: 0, y: 0, width: 0, height: 2))
            #expect(VulkanFaults.state.withLock { $0.viewports.count } == viewportCount)

            for offset in [-huge, huge] {
                test.device.setViewport(GPUPixelRectangle(x: offset, y: offset, width: huge, height: huge))
                let viewport = try #require(VulkanFaults.state.withLock { $0.viewports.last })
                Self.expectWithinLimits(viewport, limits: test.device.limits)
            }

            test.device.endPass()
            try test.device.endFrame()
            test.finish()
        }

        /// The viewport's height is negative, so its top edge is at `y + height`.
        private static func expectWithinLimits(_ viewport: VkViewport, limits: VkPhysicalDeviceLimits) {
            let bounds = limits.viewportBoundsRange
            let top = viewport.y + viewport.height
            #expect(viewport.width <= Float(limits.maxViewportDimensions.0))
            #expect(-viewport.height <= Float(limits.maxViewportDimensions.1))

            #expect(viewport.x >= bounds.0 && viewport.x + viewport.width <= bounds.1)
            #expect(top >= bounds.0 && viewport.y <= bounds.1)
        }
    }
}
#endif
