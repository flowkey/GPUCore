import GPUCore
import GPUCoreWebGPU

/// Pixels, passes and colors the tests compare and draw with.
extension WebGPUTestFixture {
    /// The red, green, blue and alpha bytes of the pixel at `x`, `y` of `pixels` of a `width` pixel wide texture.
    ///
    /// Zero for a pixel outside `pixels`, so a short read fails the test instead of trapping.
    static func pixel(_ pixels: [UInt8], x: Int, y: Int, width: Int) -> [UInt8] {
        let start = (y * width + x) * 4
        guard start >= 0, start + 4 <= pixels.count else {
            return [0, 0, 0, 0]
        }

        return Array(pixels[start ..< start + 4])
    }

    /// `pixel` `count` times, as a readback of a texture of one color.
    static func repeated(_ pixel: [UInt8], count: Int) -> [UInt8] {
        Array([[UInt8]](repeating: pixel, count: count).joined())
    }

    /// A pass into the whole of `target`, with `stencil`.
    static func pass(
        into target: WebGPUTexture,
        stencil: WebGPUTexture?,
        clearColor: GPUColor?
    ) -> GPURenderPass<WebGPUTexture, WebGPUDrawable> {
        GPURenderPass(
            target: .texture(target),
            multisampledColor: nil,
            stencil: stencil,
            clearColor: clearColor,
            area: nil
        )
    }

    static let red = GPUColor(red: 1, green: 0, blue: 0, alpha: 1)
    static let transparent = GPUColor(red: 0, green: 0, blue: 0, alpha: 0)
    /// A triangle over the whole of clip space.
    static let wholeTarget: [Float] = [-1, -1, 3, -1, -1, 3]
}
