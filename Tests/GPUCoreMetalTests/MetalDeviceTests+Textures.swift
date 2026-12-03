#if canImport(Metal)
import GPUCore
import GPUCoreMetal
import Metal
import Testing

/// Texture bindings and their samplers, pixel rows, and wrapped textures.
extension MetalDeviceTests {
    @Test func aFixedSamplerWinsOverTheBindingsAndExtraBindingsAreIgnored() throws {
        let fixture = try #require(Fixture())
        let device = fixture.device
        let image = try #require(fixture.makeTexture(size: 2, format: .rgba8Unorm, usage: .sampled))
        let target = try #require(fixture.makeTexture(size: 4, format: .rgba8Unorm, usage: [.sampled, .renderTarget]))

        let blackThenWhite = Fixture.repeated([0, 0, 0, 255, 255, 255, 255, 255], count: 2)
        blackThenWhite.withUnsafeBytes { device.replacePixels(of: image, with: $0, bytesPerRow: 8) }

        let nearestDescriptor = GPUSamplerDescriptor(filtersLinearly: false, filtersMipmapsLinearly: false)
        let linearDescriptor = GPUSamplerDescriptor(filtersLinearly: true, filtersMipmapsLinearly: false)
        let nearest = try #require(device.makeSampler(nearestDescriptor))
        let linear = try #require(device.makeSampler(linearDescriptor))
        let pipeline = try #require(fixture.makeSampledPipeline(fixedSampler: nearest))

        // Linear filtering would blend a quarter of the white texel into the second column.
        let binding = GPUTextureBinding(texture: image, sampler: linear)
        try fixture.drawFrame(into: target, clearColor: Fixture.red, area: nil) {
            device.setPipeline(pipeline)
            device.setTextures([binding, binding])
            device.draw(vertexCount: 3, instanceCount: 1, firstVertex: 0, firstInstance: 0)
        }

        let pixels = try #require(device.readPixels(of: target))
        #expect(Fixture.pixel(pixels, x: 1, y: 0, width: 4) == [0, 0, 0, 255])
        #expect(Fixture.pixel(pixels, x: 2, y: 0, width: 4) == [255, 255, 255, 255])
    }

    @Test func aSlotWithoutAnySamplerStaysUnboundAndItsDrawsSkipped() throws {
        let fixture = try #require(Fixture())
        let device = fixture.device
        let image = try #require(fixture.makeTexture(size: 2, format: .rgba8Unorm, usage: .sampled))
        let target = try #require(fixture.makeTexture(size: 2, format: .rgba8Unorm, usage: [.sampled, .renderTarget]))
        let pipeline = try #require(fixture.makeSampledPipeline(fixedSampler: nil))

        try fixture.drawFrame(into: target, clearColor: Fixture.red, area: nil) {
            device.setPipeline(pipeline)
            device.setTextures([GPUTextureBinding(texture: image, sampler: nil)])
            device.draw(vertexCount: 3, instanceCount: 1, firstVertex: 0, firstInstance: 0)
        }

        #expect(device.readPixels(of: target) == Fixture.repeated([255, 0, 0, 255], count: 4))
    }

    @Test func rowsArePaddedByWholePixelsOrDropped() throws {
        let fixture = try #require(Fixture())
        let device = fixture.device
        let texture = try #require(fixture.makeTexture(size: 2, format: .rgba8Unorm, usage: .sampled))

        let paddedRow: [UInt8] = [1, 2, 3, 4, 1, 2, 3, 4, 0, 0, 0, 0]
        let paddedRows = Fixture.repeated(paddedRow, count: 2)
        paddedRows.withUnsafeBytes { device.replacePixels(of: texture, with: $0, bytesPerRow: 12) }
        let partPixelPadding = [UInt8](repeating: 9, count: 20)
        partPixelPadding.withUnsafeBytes { device.replacePixels(of: texture, with: $0, bytesPerRow: 10) }

        #expect(device.readPixels(of: texture) == Fixture.repeated([1, 2, 3, 4], count: 4))
    }

    @Test func aWrappedTextureMustMatchItsFormatAndUsage() throws {
        let fixture = try #require(Fixture())
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm,
            width: 2,
            height: 2,
            mipmapped: false
        )

        descriptor.usage = .shaderRead
        let readable = try #require(fixture.device.device.makeTexture(descriptor: descriptor))
        descriptor.usage = .renderTarget
        let unreadable = try #require(fixture.device.device.makeTexture(descriptor: descriptor))

        #expect(MetalTexture(readable, sampledTexture: readable, format: .rgba8Unorm, isSampled: true) != nil)
        #expect(MetalTexture(readable, sampledTexture: readable, format: .bgra8Unorm, isSampled: true) == nil)
        #expect(MetalTexture(unreadable, sampledTexture: unreadable, format: .rgba8Unorm, isSampled: true) == nil)
    }

    @Test func aWrappedStencilThatIsNoRenderTargetIsRefused() throws {
        let fixture = try #require(Fixture())
        let device = fixture.device
        let target = try #require(fixture.makeTexture(size: 2, format: .rgba8Unorm, usage: [.sampled, .renderTarget]))
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .stencil8,
            width: 2,
            height: 2,
            mipmapped: false
        )

        descriptor.usage = .shaderRead
        descriptor.storageMode = .private
        let metalTexture = try #require(device.device.makeTexture(descriptor: descriptor))

        let unsampled = MetalTexture(metalTexture, sampledTexture: metalTexture, format: .stencil8, isSampled: false)
        let sampled = MetalTexture(metalTexture, sampledTexture: metalTexture, format: .stencil8, isSampled: true)
        let stencil = try #require(unsampled)
        #expect(sampled == nil)

        let pass = Fixture.pass(into: target, stencil: stencil, clearColor: Fixture.red)
        try device.beginFrame()
        #expect(throws: GPUError.invalidUse) { try device.beginPass(pass) }
        try device.endFrame()
    }
}
#endif
