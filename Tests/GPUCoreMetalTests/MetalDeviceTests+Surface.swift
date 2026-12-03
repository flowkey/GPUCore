#if canImport(Metal)
import GPUCore
import GPUCoreMetal
import QuartzCore
import Testing

/// Drawables of a `CAMetalLayer`.
extension MetalDeviceTests {
    @Test func aFrameDrawsIntoOneDrawableOfTheAskedSize() throws {
        let fixture = try #require(Fixture())
        let device = fixture.device
        let layer = CAMetalLayer()
        layer.pixelFormat = .rgba16Float

        try device.beginFrame()

        let drawable = try device.nextDrawable(of: layer, size: GPUPixelSize(width: 8, height: 6))
        #expect(drawable.width == 8 && drawable.height == 6)
        #expect(drawable.format == .bgra8Unorm)
        #expect(throws: GPUError.invalidUse) {
            try device.nextDrawable(of: layer, size: GPUPixelSize(width: 8, height: 6))
        }

        let pass = GPURenderPass<MetalTexture, MetalDrawable>(
            target: .drawable(drawable),
            multisampledColor: nil,
            stencil: nil,
            clearColor: Fixture.red,
            area: nil
        )

        try device.beginPass(pass)
        device.endPass()
        try device.endFrame()
        device.releaseSurface(layer)
    }
}
#endif
