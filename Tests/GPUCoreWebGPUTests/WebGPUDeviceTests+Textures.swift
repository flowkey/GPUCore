import CWebGPU
import GPUCore
import GPUCoreWebGPU

/// Texture bindings and their samplers, pixel rows, and borrowed textures.
extension WebGPUDeviceTests {
    static let textureTests = [
        WebGPUDeviceTest(
            name: "aFixedSamplerWinsAndExtraBindingsAreIgnored",
            record: aFixedSamplerWinsAndExtraBindingsAreIgnored
        ),
        WebGPUDeviceTest(name: "aSlotWithoutAnySamplerStaysUnbound", record: aSlotWithoutAnySamplerStaysUnbound),
        WebGPUDeviceTest(name: "thePassTargetIsRefusedAsABinding", record: thePassTargetIsRefusedAsABinding),
        WebGPUDeviceTest(name: "rowsArePaddedByWholePixelsOrDropped", record: rowsArePaddedByWholePixelsOrDropped),
        WebGPUDeviceTest(name: "aBorrowedTextureKeepsTheHostTexture", record: aBorrowedTextureKeepsTheHostTexture),
        WebGPUDeviceTest(name: "aBorrowedTextureMustFitTheBackend", record: aBorrowedTextureMustFitTheBackend),
        WebGPUDeviceTest(
            name: "pixelsForAnOverlyWideBorrowedTextureAreDropped",
            record: pixelsForAnOverlyWideBorrowedTextureAreDropped
        ),
    ]

    static func aFixedSamplerWinsAndExtraBindingsAreIgnored(_ fixture: Fixture) throws(GPUError) -> () -> Void {
        let device = fixture.device
        let image = try required(fixture.makeTexture(size: 2, format: .rgba8Unorm, usage: .sampled), "The image")
        let target = try fixture.requiredTarget(size: 4)
        let blackThenWhite = Fixture.repeated([0, 0, 0, 255, 255, 255, 255, 255], count: 2)
        blackThenWhite.withUnsafeBytes { device.replacePixels(of: image, with: $0, bytesPerRow: 8) }

        let nearestDescriptor = GPUSamplerDescriptor(filtersLinearly: false, filtersMipmapsLinearly: false)
        let linearDescriptor = GPUSamplerDescriptor(filtersLinearly: true, filtersMipmapsLinearly: false)
        let nearest = try required(device.makeSampler(nearestDescriptor), "The nearest sampler")
        let linear = try required(device.makeSampler(linearDescriptor), "The linear sampler")
        let pipeline = try required(fixture.makeSampledPipeline(fixedSampler: nearest), "The pipeline")

        // Linear filtering would blend a quarter of the white texel into the second column.
        let binding = GPUTextureBinding(texture: image, sampler: linear)
        try fixture.drawFrame(into: target, clearColor: Fixture.red, area: nil) {
            device.setPipeline(pipeline)
            device.setTextures([binding, binding])
            device.draw(vertexCount: 3, instanceCount: 1, firstVertex: 0, firstInstance: 0)
        }

        let readback = WebGPUReadback(target)
        return {
            let pixels = readback.pixels
            expect(Fixture.pixel(pixels, x: 1, y: 0, width: 4), equals: [0, 0, 0, 255], "The second column")
            expect(Fixture.pixel(pixels, x: 2, y: 0, width: 4), equals: [255, 255, 255, 255], "The third column")
        }
    }

    static func aSlotWithoutAnySamplerStaysUnbound(_ fixture: Fixture) throws(GPUError) -> () -> Void {
        let device = fixture.device
        let image = try required(fixture.makeTexture(size: 2, format: .rgba8Unorm, usage: .sampled), "The image")
        let target = try fixture.requiredTarget(size: 2)
        let pipeline = try required(fixture.makeSampledPipeline(fixedSampler: nil), "The pipeline")
        try fixture.drawFrame(into: target, clearColor: Fixture.red, area: nil) {
            device.setPipeline(pipeline)
            device.setTextures([GPUTextureBinding(texture: image, sampler: nil)])
            device.draw(vertexCount: 3, instanceCount: 1, firstVertex: 0, firstInstance: 0)
        }

        let readback = WebGPUReadback(target)
        return { expect(readback.pixels, equals: Fixture.repeated([255, 0, 0, 255], count: 4), "The undrawn target") }
    }

    /// Sampling the texture a pass draws into would invalidate the pass, and with it every pass of the frame.
    static func thePassTargetIsRefusedAsABinding(_ fixture: Fixture) throws(GPUError) -> () -> Void {
        let device = fixture.device
        let earlier = try fixture.requiredTarget(size: 2)
        let target = try fixture.requiredTarget(size: 2)

        let samplerDescriptor = GPUSamplerDescriptor(filtersLinearly: false, filtersMipmapsLinearly: false)
        let sampler = try required(device.makeSampler(samplerDescriptor), "The sampler")
        let pipeline = try required(fixture.makeSampledPipeline(fixedSampler: sampler), "The pipeline")

        try device.beginFrame()
        try device.beginPass(Fixture.pass(into: earlier, stencil: nil, clearColor: Fixture.red))
        device.endPass()

        try device.beginPass(Fixture.pass(into: target, stencil: nil, clearColor: Fixture.red))
        device.setPipeline(pipeline)
        device.setTextures([GPUTextureBinding(texture: target, sampler: nil)])
        device.draw(vertexCount: 3, instanceCount: 1, firstVertex: 0, firstInstance: 0)
        device.endPass()

        try device.endFrame()

        let readbacks = [WebGPUReadback(earlier), WebGPUReadback(target)]
        return {
            expect(readbacks[0].pixels, equals: Fixture.repeated([255, 0, 0, 255], count: 4), "The earlier pass")
            expect(readbacks[1].pixels, equals: Fixture.repeated([255, 0, 0, 255], count: 4), "The target")
        }
    }

    static func rowsArePaddedByWholePixelsOrDropped(_ fixture: Fixture) throws(GPUError) -> () -> Void {
        let device = fixture.device
        let texture = try required(fixture.makeTexture(size: 2, format: .rgba8Unorm, usage: .sampled), "The texture")
        let paddedRows = Fixture.repeated([1, 2, 3, 4, 1, 2, 3, 4, 0, 0, 0, 0], count: 2)
        paddedRows.withUnsafeBytes { device.replacePixels(of: texture, with: $0, bytesPerRow: 12) }

        let partPixelPadding = [UInt8](repeating: 9, count: 20)
        partPixelPadding.withUnsafeBytes { device.replacePixels(of: texture, with: $0, bytesPerRow: 10) }

        let readback = WebGPUReadback(texture)
        return { expect(readback.pixels, equals: Fixture.repeated([1, 2, 3, 4], count: 4), "The padded rows") }
    }

    /// A 2 x 2 RGBA texture as a host makes it, with the usages a sampled render target needs.
    static func makeHostTexture(_ fixture: Fixture) throws(GPUError) -> WGPUTexture {
        let usage = WGPUTextureUsage_RenderAttachment | WGPUTextureUsage_TextureBinding

        var descriptor = WGPUTextureDescriptor()
        descriptor.usage = usage | WGPUTextureUsage_CopySrc | WGPUTextureUsage_CopyDst
        descriptor.dimension = WGPUTextureDimension_2D
        descriptor.size = WGPUExtent3D(width: 2, height: 2, depthOrArrayLayers: 1)
        descriptor.format = WGPUTextureFormat_RGBA8Unorm
        descriptor.mipLevelCount = 1
        descriptor.sampleCount = 1

        return try required(wgpuDeviceCreateTexture(fixture.device.device, &descriptor), "The host texture")
    }

    /// The host lets go of its reference first. The bridge fails the test if the texture is used after its last one.
    static func aBorrowedTextureKeepsTheHostTexture(_ fixture: Fixture) throws(GPUError) -> () -> Void {
        let hostTexture = try makeHostTexture(fixture)
        let borrowed = WebGPUTexture(
            borrowing: hostTexture,
            width: 2,
            height: 2,
            format: .rgba8Unorm,
            usage: [.sampled, .renderTarget]
        )

        wgpuTextureRelease(hostTexture)
        let texture = try required(borrowed, "The borrowed texture")
        try fixture.drawFrame(into: texture, clearColor: Fixture.red, area: nil) {}

        let readback = WebGPUReadback(texture)
        return { expect(readback.pixels, equals: Fixture.repeated([255, 0, 0, 255], count: 4), "The borrowed texture") }
    }

    static func aBorrowedTextureMustFitTheBackend(_ fixture: Fixture) throws(GPUError) -> () -> Void {
        let hostTexture = try makeHostTexture(fixture)
        defer {
            wgpuTextureRelease(hostTexture)
        }

        let alpha = WebGPUTexture(borrowing: hostTexture, width: 2, height: 2, format: .alpha8Unorm, usage: .sampled)
        let empty = WebGPUTexture(borrowing: hostTexture, width: 0, height: 2, format: .rgba8Unorm, usage: .sampled)
        let unused = WebGPUTexture(borrowing: hostTexture, width: 2, height: 2, format: .rgba8Unorm, usage: [])
        let unsampled = WebGPUTexture(
            borrowing: hostTexture,
            width: 2,
            height: 2,
            format: .rgba8Unorm,
            usage: .renderTarget
        )

        let sampledStencil = WebGPUTexture(
            borrowing: hostTexture,
            width: 2,
            height: 2,
            format: .stencil8,
            usage: .sampled
        )

        expect(alpha == nil, "An alpha texture")
        expect(empty == nil, "A texture without width")
        expect(unused == nil, "A texture without usage")
        expect(unsampled == nil, "A color render target that isn't sampled")
        expect(sampledStencil == nil, "A sampled stencil")

        return {}
    }

    /// A row of 600,000,000 RGBA pixels has more bytes than a 32-bit `Int` holds, as on wasm32.
    static func pixelsForAnOverlyWideBorrowedTextureAreDropped(_ fixture: Fixture) throws(GPUError) -> () -> Void {
        let hostTexture = try makeHostTexture(fixture)
        defer {
            wgpuTextureRelease(hostTexture)
        }

        let wide = WebGPUTexture(
            borrowing: hostTexture,
            width: 600_000_000,
            height: 1,
            format: .rgba8Unorm,
            usage: .sampled
        )

        let texture = try required(wide, "The wide texture")
        let pixels = [UInt8](repeating: 1, count: 16)
        pixels.withUnsafeBytes { fixture.device.replacePixels(of: texture, with: $0, bytesPerRow: 8) }
        return {}
    }
}
