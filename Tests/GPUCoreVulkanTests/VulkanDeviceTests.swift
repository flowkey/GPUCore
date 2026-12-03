#if os(Android) || os(Linux)
import CVulkan
import GPUCore
@testable import GPUCoreVulkan
import Testing

/// `VulkanDevice` drawing into textures and reading them back, on the first usable device.
@Suite(.serialized) struct VulkanDeviceTests {
    private static let blue = GPUColor(red: 0, green: 0, blue: 1, alpha: 1)

    @Test func uploadedRowsReadBackWithoutTheirPadding() throws {
        let test = try VulkanTestDevice(surfaces: false)

        let texture = try test.makeTexture(width: 2, height: 2, format: .rgba8Unorm, sampleCount: 1, usage: .sampled)
        let paddedRows: [UInt8] = [1, 2, 3, 4, 5, 6, 7, 8, 0, 0, 9, 10, 11, 12, 13, 14, 15, 16, 0, 0]
        paddedRows.withUnsafeBytes { test.device.replacePixels(of: texture, with: $0, bytesPerRow: 10) }

        #expect(test.device.readPixels(of: texture) == Array(1 ... 16))
        test.finish()
    }

    @Test func aPassThatLoadsDrawsOnlyInsideItsArea() throws {
        let test = try VulkanTestDevice(surfaces: false)

        let target = try test.makeColorTarget(width: 4, height: 4)
        let pipeline = try test.makeFillPipeline(
            colorFormat: .rgba8Unorm,
            sampleCount: 1,
            colorOutput: .replace,
            stencil: nil
        )

        let triangle = try test.makeTriangle(above: -1)
        let leftHalf = GPUPixelRectangle(x: 0, y: 0, width: 2, height: 4)

        try test.device.beginFrame()
        try test.device.beginPass(VulkanTestDevice.pass(into: target, clearColor: Self.blue, area: nil))
        test.device.endPass()

        try test.device.beginPass(VulkanTestDevice.pass(into: target, clearColor: nil, area: leftHalf))
        test.fill(triangle, with: pipeline, color: [1, 0, 0, 1])
        test.device.endPass()
        try test.device.endFrame()

        let row = VulkanTestDevice.red + VulkanTestDevice.red + VulkanTestDevice.blue + VulkanTestDevice.blue
        #expect(test.device.readPixels(of: target) == VulkanTestDevice.rows(row, count: 4))
        test.finish()
    }

    /// Clip space has y up, so the upper half of clip space covers the target's first rows.
    @Test func theUpperHalfOfClipSpaceIsTheTopOfTheTarget() throws {
        let test = try VulkanTestDevice(surfaces: false)

        let target = try test.makeColorTarget(width: 2, height: 4)
        let pipeline = try test.makeFillPipeline(
            colorFormat: .rgba8Unorm,
            sampleCount: 1,
            colorOutput: .replace,
            stencil: nil
        )

        let upperHalf = try test.makeTriangle(above: 0)

        try test.device.beginFrame()
        try test.device.beginPass(VulkanTestDevice.pass(into: target, clearColor: Self.blue, area: nil))
        test.fill(upperHalf, with: pipeline, color: [1, 0, 0, 1])
        test.device.endPass()
        try test.device.endFrame()

        let redRows = VulkanTestDevice.rows(VulkanTestDevice.red + VulkanTestDevice.red, count: 2)
        let blueRows = VulkanTestDevice.rows(VulkanTestDevice.blue + VulkanTestDevice.blue, count: 2)
        #expect(test.device.readPixels(of: target) == redRows + blueRows)
        test.finish()
    }

    @Test func aSecondDeviceOnTheContextSamplesWhatTheFirstDrew() throws {
        let test = try VulkanTestDevice(surfaces: false)

        let secondDevice = try #require(VulkanDevice(context: test.context))
        let drawn = try test.makeColorTarget(width: 4, height: 4)
        let usage: GPUTextureUsage = [.sampled, .renderTarget]
        let descriptor = GPUTextureDescriptor(
            width: 4,
            height: 4,
            format: .rgba8Unorm,
            isMipmapped: false,
            sampleCount: 1,
            usage: usage
        )

        let copy = try #require(secondDevice.makeTexture(descriptor))
        let green = GPUColor(red: 0, green: 1, blue: 0, alpha: 1)

        try test.device.beginFrame()
        try test.device.beginPass(VulkanTestDevice.pass(into: drawn, clearColor: green, area: nil))
        test.device.endPass()
        try test.device.endFrame()

        let pipeline = try test.makeCopyPipeline(on: secondDevice, fixedSampler: nil)
        try secondDevice.beginFrame()
        try secondDevice.beginPass(VulkanTestDevice.pass(into: copy, clearColor: Self.blue, area: nil))
        try VulkanTestDevice.copy(drawn, with: pipeline, on: secondDevice)
        secondDevice.endPass()
        try secondDevice.endFrame()

        #expect(secondDevice.readPixels(of: copy) == VulkanTestDevice.rows(VulkanTestDevice.green, count: 16))
        secondDevice.waitUntilIdle()
        test.finish()
    }

    /// The stencil of the scissored left half lets only the left half of the second draw through.
    @Test func aMultisampledPassWithAStencilResolvesIntoItsTarget() throws {
        let test = try VulkanTestDevice(surfaces: false)

        let target = try test.makeColorTarget(width: 4, height: 4)
        let multisampled = try test.makeTexture(
            width: 4,
            height: 4,
            format: .rgba8Unorm,
            sampleCount: 4,
            usage: .renderTarget
        )

        let stencil = try test.makeTexture(width: 4, height: 4, format: .stencil8, sampleCount: 4, usage: .renderTarget)
        let pass = GPURenderPass<VulkanTexture, VulkanDrawable>(
            target: .texture(target),
            multisampledColor: multisampled,
            stencil: stencil,
            clearColor: Self.blue,
            area: nil
        )

        try Self.drawLeftHalfThroughAStencil(pass, sampleCount: 4, on: test)
        let row = VulkanTestDevice.red + VulkanTestDevice.red + VulkanTestDevice.blue + VulkanTestDevice.blue
        #expect(test.device.readPixels(of: target) == VulkanTestDevice.rows(row, count: 4))
        test.finish()
    }

    /// Marks the scissored left half in the stencil, then fills the whole target in red through the mark, in a frame.
    static func drawLeftHalfThroughAStencil(
        _ pass: GPURenderPass<VulkanTexture, VulkanDrawable>,
        sampleCount: Int,
        on test: VulkanTestDevice
    ) throws {
        let stencilStates = VulkanTestDevice.stencilMarking
        let markPipeline = try test.makeFillPipeline(
            colorFormat: .rgba8Unorm,
            sampleCount: sampleCount,
            colorOutput: .none,
            stencil: stencilStates.marking
        )

        let fillPipeline = try test.makeFillPipeline(
            colorFormat: .rgba8Unorm,
            sampleCount: sampleCount,
            colorOutput: .replace,
            stencil: stencilStates.insideMarkTest
        )

        let triangle = try test.makeTriangle(above: -1)
        try test.device.beginFrame()
        try test.device.beginPass(pass)

        test.device.setScissor(GPUPixelRectangle(x: 0, y: 0, width: 2, height: 4))
        test.fill(triangle, with: markPipeline, color: [0, 0, 0, 1])

        test.device.setScissor(GPUPixelRectangle(x: 0, y: 0, width: 4, height: 4))
        test.fill(triangle, with: fillPipeline, color: [1, 0, 0, 1])

        test.device.endPass()
        try test.device.endFrame()
    }
}
#endif
