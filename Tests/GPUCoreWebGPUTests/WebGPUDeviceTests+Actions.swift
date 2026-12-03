import GPUCore
import GPUCoreWebGPU

/// Actions that wait for submitted frames, and the canvas's drawables.
extension WebGPUDeviceTests {
    static let actionTests = [
        WebGPUDeviceTest(name: "anActionWithoutFramesRunsAtOnce", record: anActionWithoutFramesRunsAtOnce),
        WebGPUDeviceTest(
            name: "actionsRunOnceTheFramesBeforeThemHaveFinished",
            record: actionsRunOnceTheFramesBeforeThemHaveFinished
        ),
        WebGPUDeviceTest(name: "anActionMayScheduleAnotherAction", record: anActionMayScheduleAnotherAction),
    ]

    static let surfaceTests = [
        WebGPUDeviceTest(name: "aFrameDrawsIntoOneCanvasDrawable", record: aFrameDrawsIntoOneCanvasDrawable),
        WebGPUDeviceTest(
            name: "releasingTheSurfaceKeepsTheFramesOtherPasses",
            record: releasingTheSurfaceKeepsTheFramesOtherPasses
        ),
    ]

    /// A flag an action sets, which the test's checks read.
    final class Flag {
        var isSet = false
    }

    static func anActionWithoutFramesRunsAtOnce(_ fixture: Fixture) throws(GPUError) -> () -> Void {
        let flag = Flag()
        fixture.device.afterSubmittedFrames { flag.isSet = true }
        expect(flag.isSet, "The action ran at once")
        return {}
    }

    static func actionsRunOnceTheFramesBeforeThemHaveFinished(_ fixture: Fixture) throws(GPUError) -> () -> Void {
        let device = fixture.device
        let target = try fixture.requiredTarget(size: 2)
        try fixture.drawFrame(into: target, clearColor: Fixture.red, area: nil) {}

        let flag = Flag()
        device.afterSubmittedFrames { flag.isSet = true }
        expect(!flag.isSet, "The action waits for the frame")
        return {
            device.waitUntilIdle()
            expect(flag.isSet, "The action ran once the frame finished")
            expect(device.frameTimes == nil, "No frame times")
        }
    }

    static func anActionMayScheduleAnotherAction(_ fixture: Fixture) throws(GPUError) -> () -> Void {
        let device = fixture.device
        let target = try fixture.requiredTarget(size: 2)
        try fixture.drawFrame(into: target, clearColor: Fixture.red, area: nil) {}

        let flag = Flag()
        device.afterSubmittedFrames {
            device.afterSubmittedFrames { flag.isSet = true }
        }

        return {
            device.waitUntilIdle()
            expect(flag.isSet, "The later action ran")
        }
    }

    static func makeCanvasSurface() throws(GPUError) -> WebGPUSurface {
        let surface = try required(hostCanvasSurface(), "The canvas surface")
        return WebGPUSurface(surface, pixelSize: GPUPixelSize(width: 8, height: 6))
    }

    static func aFrameDrawsIntoOneCanvasDrawable(_ fixture: Fixture) throws(GPUError) -> () -> Void {
        let device = fixture.device
        let surface = try makeCanvasSurface()
        let size = GPUPixelSize(width: 8, height: 6)
        try device.beginFrame()

        let drawable = try device.nextDrawable(of: surface, size: size)
        expect(drawable.width == 8 && drawable.height == 6, "The drawable's size")
        expect(drawable.format == .bgra8Unorm, "The drawable's format")
        expect(throws: .invalidUse, "A second drawable") { () throws(GPUError) in
            _ = try device.nextDrawable(of: surface, size: size)
        }

        let pass = GPURenderPass<WebGPUTexture, WebGPUDrawable>(
            target: .drawable(drawable),
            multisampledColor: nil,
            stencil: nil,
            clearColor: Fixture.red,
            area: nil
        )

        try device.beginPass(pass)
        device.endPass()
        try device.endFrame()
        device.releaseSurface(surface)
        return {}
    }

    /// Releasing the surface during a frame that drew to it drops the drawable, not the frame's other passes.
    ///
    /// The next frame configures the surface again.
    static func releasingTheSurfaceKeepsTheFramesOtherPasses(_ fixture: Fixture) throws(GPUError) -> () -> Void {
        let device = fixture.device
        let surface = try makeCanvasSurface()
        let target = try fixture.requiredTarget(size: 2)
        let size = GPUPixelSize(width: 8, height: 6)
        try device.beginFrame()

        let drawable = try device.nextDrawable(of: surface, size: size)
        let drawablePass = GPURenderPass<WebGPUTexture, WebGPUDrawable>(
            target: .drawable(drawable),
            multisampledColor: nil,
            stencil: nil,
            clearColor: Fixture.red,
            area: nil
        )

        try device.beginPass(drawablePass)
        device.endPass()
        try device.beginPass(Fixture.pass(into: target, stencil: nil, clearColor: Fixture.red))
        device.endPass()

        device.releaseSurface(surface)
        try device.endFrame()
        let readback = WebGPUReadback(target)

        try device.beginFrame()
        let nextDrawable = try device.nextDrawable(of: surface, size: size)
        expect(nextDrawable.width == 8, "The next frame's drawable")
        try device.endFrame()
        return { expect(readback.pixels, equals: Fixture.repeated([255, 0, 0, 255], count: 4), "The other pass") }
    }
}
