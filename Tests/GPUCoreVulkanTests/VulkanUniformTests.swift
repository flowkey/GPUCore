#if os(Android) || os(Linux)
import GPUCore
import GPUCoreVulkan
import Testing

/// What shaders read from the uniform bytes of `VulkanDevice` passes.
@Suite(.serialized) struct VulkanUniformTests {
    /// The fill shader reads a color from bytes 0 to 15, so a 4-byte call leaves green, blue and alpha at zero.
    @Test func theBytesAfterTheGivenOnesReadAsZero() throws {
        let test = try VulkanTestDevice(surfaces: false)
        let pixels = try Self.fill(on: test, firstColor: [1, 1, 1, 1], secondColor: [1])

        #expect(pixels == VulkanTestDevice.rows([255, 0, 0, 0], count: 4))
        test.finish()
    }

    @Test func anEmptyCallZeroesEveryByte() throws {
        let test = try VulkanTestDevice(surfaces: false)
        let pixels = try Self.fill(on: test, firstColor: [1, 1, 1, 1], secondColor: [])

        #expect(pixels == VulkanTestDevice.rows([0, 0, 0, 0], count: 4))
        test.finish()
    }

    /// Sets the uniforms to `firstColor` and then `secondColor`, fills a 2 by 2 target, and reads it back.
    private static func fill(on test: VulkanTestDevice, firstColor: [Float], secondColor: [Float]) throws -> [UInt8]? {
        let target = try test.makeColorTarget(width: 2, height: 2)
        let pipeline = try test.makeFillPipeline(
            colorFormat: .rgba8Unorm,
            sampleCount: 1,
            colorOutput: .replace,
            stencil: nil
        )

        let triangle = try test.makeTriangle(above: -1)
        let blue = GPUColor(red: 0, green: 0, blue: 1, alpha: 1)

        try test.device.beginFrame()
        try test.device.beginPass(VulkanTestDevice.pass(into: target, clearColor: blue, area: nil))

        test.device.setPipeline(pipeline)
        test.device.setVertexBuffer(triangle, offset: 0, slot: 0)
        test.setColor(firstColor)
        test.setColor(secondColor)
        test.drawTriangle()

        test.device.endPass()
        try test.device.endFrame()
        return test.device.readPixels(of: target)
    }
}
#endif
