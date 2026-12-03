#if os(Android) || os(Linux)
import GPUCore
@testable import GPUCoreVulkan
import Testing
#if canImport(Android)
import Android
#endif

/// Drawables of an on-screen window on a display turned from its panel, which the swapchain pre-rotates.
///
/// Only an app's window turns, so the tests skip unless `GPUCORE_VULKAN_TEST_WINDOW` names one. They leave red in the
/// top-left quarter and green in the bottom-right quarter of the window, on blue, for a screenshot to check.
@Suite(.serialized) struct VulkanTurnedDrawableTests {
    private static let blue = GPUColor(red: 0, green: 0, blue: 1, alpha: 1)
    private static let green = GPUColor(red: 0, green: 1, blue: 0, alpha: 1)

    @Test func aTurnedDrawableTakesMultisampledPassesWithAreasAndScissors() throws {
        #if os(Android)
        let test = try VulkanTestDevice(surfaces: true)
        let windowVariable = VulkanContextTests.TestEnvironmentVariable.window.rawValue
        let windowAddress = getenv(windowVariable).flatMap { UInt(String(cString: $0)) }
        guard let window = windowAddress.flatMap({ UnsafeMutableRawPointer(bitPattern: $0) }) else {
            try Test.cancel("no on-screen window, as \(windowVariable) isn't set")
        }

        let surface = try #require(VulkanSurface.makeAndroid(context: test.context, window: window))
        let size = try #require(test.device.pixelSize(of: surface))
        try test.device.beginFrame()
        let quarterTurns = try test.device.nextDrawable(of: surface, size: size).quarterTurns
        try test.device.endFrame()

        print("turned drawable: \(size.width)x\(size.height), \(quarterTurns) quarter turns")
        if quarterTurns == 0 {
            test.device.releaseSurface(surface)
            try Test.cancel("the display has the orientation of its panel, so nothing turns")
        }

        for _ in 0 ..< 3 {
            try Self.drawFrame(of: surface, size: size, on: test)
        }

        test.device.releaseSurface(surface)
        test.finish()
        #else
        try Test.cancel("an ANativeWindow exists only on Android")
        #endif
    }

    /// A 4x pass with a stencil, sized for the unturned drawable, that marks the top-left quarter and fills red through
    /// the mark, then a single-sample pass that clears the bottom-right quarter's area to green.
    private static func drawFrame(of surface: VulkanSurface, size: GPUPixelSize, on test: VulkanTestDevice) throws {
        try test.device.beginFrame()
        let drawable = try test.device.nextDrawable(of: surface, size: size)
        #expect([drawable.width, drawable.height] == [size.width, size.height])

        let multisampled = try test.makeTexture(
            width: size.width,
            height: size.height,
            format: drawable.format,
            sampleCount: 4,
            usage: .renderTarget
        )

        let stencil = try test.makeTexture(
            width: size.width,
            height: size.height,
            format: .stencil8,
            sampleCount: 4,
            usage: .renderTarget
        )

        let pass = GPURenderPass<VulkanTexture, VulkanDrawable>(
            target: .drawable(drawable),
            multisampledColor: multisampled,
            stencil: stencil,
            clearColor: blue,
            area: nil
        )

        try test.device.beginPass(pass)
        try fillTopLeftQuarter(size: size, colorFormat: drawable.format, on: test)
        test.device.endPass()

        let bottomRight = GPUPixelRectangle(
            x: size.width / 2,
            y: size.height / 2,
            width: size.width - size.width / 2,
            height: size.height - size.height / 2
        )

        let areaPass = GPURenderPass<VulkanTexture, VulkanDrawable>(
            target: .drawable(drawable),
            multisampledColor: nil,
            stencil: nil,
            clearColor: green,
            area: bottomRight
        )

        try test.device.beginPass(areaPass)
        test.device.endPass()
        try test.device.endFrame()
    }

    /// Marks the scissored top-left quarter in the stencil, then fills everything in red through the mark.
    private static func fillTopLeftQuarter(
        size: GPUPixelSize,
        colorFormat: GPUTextureFormat,
        on test: VulkanTestDevice
    ) throws {
        let stencilStates = VulkanTestDevice.stencilMarking
        let markPipeline = try test.makeFillPipeline(
            colorFormat: colorFormat,
            sampleCount: 4,
            colorOutput: .none,
            stencil: stencilStates.marking
        )

        let fillPipeline = try test.makeFillPipeline(
            colorFormat: colorFormat,
            sampleCount: 4,
            colorOutput: .replace,
            stencil: stencilStates.insideMarkTest
        )

        let triangle = try test.makeTriangle(above: -1)
        test.device.setScissor(GPUPixelRectangle(x: 0, y: 0, width: size.width / 2, height: size.height / 2))
        test.fill(triangle, with: markPipeline, color: [0, 0, 0, 1])

        test.device.setScissor(GPUPixelRectangle(x: 0, y: 0, width: size.width, height: size.height))
        test.fill(triangle, with: fillPipeline, color: [1, 0, 0, 1])
    }
}
#endif
