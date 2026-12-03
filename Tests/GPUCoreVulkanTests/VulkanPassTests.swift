#if os(Android) || os(Linux)
import CVulkan
import GPUCore
@testable import GPUCoreVulkan
import Testing

/// Passes of `VulkanDevice`: their attachments, what they start with, and the rectangles they draw in.
@Suite(.serialized) struct VulkanPassTests {
    private static let blue = GPUColor(red: 0, green: 0, blue: 1, alpha: 1)

    /// A single-sample pass's stencil is the framebuffer's second attachment, after the target.
    @Test func aSingleSamplePassWithAStencilDrawsIntoItsTarget() throws {
        let test = try VulkanTestDevice(surfaces: false)

        let target = try test.makeColorTarget(width: 4, height: 4)
        let stencil = try test.makeTexture(width: 4, height: 4, format: .stencil8, sampleCount: 1, usage: .renderTarget)
        let pass = GPURenderPass<VulkanTexture, VulkanDrawable>(
            target: .texture(target),
            multisampledColor: nil,
            stencil: stencil,
            clearColor: Self.blue,
            area: nil
        )

        try VulkanDeviceTests.drawLeftHalfThroughAStencil(pass, sampleCount: 1, on: test)
        let row = VulkanTestDevice.red + VulkanTestDevice.red + VulkanTestDevice.blue + VulkanTestDevice.blue
        #expect(test.device.readPixels(of: target) == VulkanTestDevice.rows(row, count: 4))
        test.finish()
    }

    /// A multisampled color starts cleared to zero without a clear color, so what isn't drawn resolves to zero.
    @Test func aMultisampledColorWithoutAClearColorStartsAtZero() throws {
        let test = try VulkanTestDevice(surfaces: false)

        let target = try test.makeColorTarget(width: 2, height: 4)
        let multisampled = try test.makeTexture(
            width: 2,
            height: 4,
            format: .rgba8Unorm,
            sampleCount: 4,
            usage: .renderTarget
        )

        let pipeline = try test.makeFillPipeline(
            colorFormat: .rgba8Unorm,
            sampleCount: 4,
            colorOutput: .replace,
            stencil: nil
        )

        let upperHalf = try test.makeTriangle(above: 0)
        let pass = GPURenderPass<VulkanTexture, VulkanDrawable>(
            target: .texture(target),
            multisampledColor: multisampled,
            stencil: nil,
            clearColor: nil,
            area: nil
        )

        try test.device.beginFrame()
        try test.device.beginPass(pass)
        test.fill(upperHalf, with: pipeline, color: [1, 0, 0, 1])
        test.device.endPass()
        try test.device.endFrame()

        let redRows = VulkanTestDevice.rows(VulkanTestDevice.red + VulkanTestDevice.red, count: 2)
        let zeroRows = [UInt8](repeating: 0, count: 16)
        #expect(test.device.readPixels(of: target) == redRows + zeroRows)
        test.finish()
    }

    /// Uploads run before the frame's passes, even passes recorded before the upload was made.
    @Test func pixelsUploadedDuringAFrameAreSampledByItsPasses() throws {
        let test = try VulkanTestDevice(surfaces: false)

        let texture = try test.makeTexture(width: 4, height: 4, format: .rgba8Unorm, sampleCount: 1, usage: .sampled)
        let target = try test.makeColorTarget(width: 4, height: 4)
        let pipeline = try test.makeCopyPipeline(on: test.device, fixedSampler: nil)
        let greenPixels = VulkanTestDevice.rows(VulkanTestDevice.green, count: 16)

        try test.device.beginFrame()
        try test.device.beginPass(VulkanTestDevice.pass(into: target, clearColor: Self.blue, area: nil))
        try VulkanTestDevice.copy(texture, with: pipeline, on: test.device)
        test.device.endPass()

        greenPixels.withUnsafeBytes { test.device.replacePixels(of: texture, with: $0, bytesPerRow: 16) }
        try test.device.endFrame()

        #expect(test.device.readPixels(of: target) == greenPixels)
        test.finish()
    }

    /// A pass loading a texture keeps the pixels uploaded during its frame, which reach the texture before the pass.
    @Test func pixelsUploadedDuringAFrameAreLoadedByItsPasses() throws {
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
        let greenPixels = VulkanTestDevice.rows(VulkanTestDevice.green, count: 16)

        try test.device.beginFrame()
        greenPixels.withUnsafeBytes { test.device.replacePixels(of: target, with: $0, bytesPerRow: 16) }
        try test.device.beginPass(VulkanTestDevice.pass(into: target, clearColor: nil, area: leftHalf))
        test.fill(triangle, with: pipeline, color: [1, 0, 0, 1])
        test.device.endPass()
        try test.device.endFrame()

        let row = VulkanTestDevice.red + VulkanTestDevice.red + VulkanTestDevice.green + VulkanTestDevice.green
        #expect(test.device.readPixels(of: target) == VulkanTestDevice.rows(row, count: 4))
        test.finish()
    }

    /// A scissor outside the area has no pixels, and sits at the area's origin instead of a negative offset.
    @Test func aScissorOutsideTheAreaIsEmptyAtTheAreaOrigin() {
        let area = GPUPixelRectangle(x: 2, y: 1, width: 4, height: 4)
        let pass = VulkanPassState(
            width: 8,
            height: 8,
            quarterTurns: 0,
            area: area,
            renderPassKey: .forPipelines(format: VK_FORMAT_R8G8B8A8_UNORM, isMultisampled: false, hasStencil: false),
            pipeline: nil,
            textureBindings: nil,
            texturesAreBound: false,
            boundByteCounts: [:]
        )

        let scissor = VulkanDevice.scissor(GPUPixelRectangle(x: -10, y: -10, width: 5, height: 5), in: pass)
        #expect([scissor.offset.x, scissor.offset.y] == [2, 1])
        #expect([scissor.extent.width, scissor.extent.height] == [0, 0])
    }

    /// A draw reading past its vertex buffer is skipped, so the target keeps its clear color.
    @Test func aDrawPastTheEndOfItsVertexBufferIsSkipped() throws {
        let test = try VulkanTestDevice(surfaces: false)

        let target = try test.makeColorTarget(width: 2, height: 2)
        let pipeline = try test.makeFillPipeline(
            colorFormat: .rgba8Unorm,
            sampleCount: 1,
            colorOutput: .replace,
            stencil: nil
        )

        let triangle = try test.makeTriangle(above: -1)

        try test.device.beginFrame()
        try test.device.beginPass(VulkanTestDevice.pass(into: target, clearColor: Self.blue, area: nil))
        test.device.setPipeline(pipeline)
        test.device.setVertexBuffer(triangle, offset: 0, slot: 0)
        test.setColor([1, 0, 0, 1])
        test.device.draw(vertexCount: 3, instanceCount: 1, firstVertex: 1, firstInstance: 0)
        test.device.endPass()
        try test.device.endFrame()

        #expect(test.device.readPixels(of: target) == VulkanTestDevice.rows(VulkanTestDevice.blue, count: 4))
        test.finish()
    }
}
#endif
