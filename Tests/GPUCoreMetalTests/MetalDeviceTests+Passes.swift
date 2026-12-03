#if canImport(Metal)
import GPUCore
import GPUCoreMetal
import Testing

/// Passes that sample earlier passes, draw multisampled, and use the stencil.
extension MetalDeviceTests {
    @Test func aLaterPassSamplesWhatAnEarlierOneDrewThroughItsSwizzle() throws {
        let fixture = try #require(Fixture())
        let device = fixture.device
        let usage: GPUTextureUsage = [.sampled, .renderTarget]
        let luminance = try #require(fixture.makeTexture(size: 2, format: .luminanceAlpha8Unorm, usage: usage))
        let target = try #require(fixture.makeTexture(size: 2, format: .rgba8Unorm, usage: usage))

        let samplerDescriptor = GPUSamplerDescriptor(filtersLinearly: false, filtersMipmapsLinearly: false)
        let sampler = try #require(device.makeSampler(samplerDescriptor))
        let pipeline = try #require(
            fixture.makePipeline(
                vertexFunction: "fullScreen",
                fragmentFunction: "sampled",
                vertexBuffers: [],
                textureSlots: [GPUTextureSlot(fixedSampler: sampler)],
                colorOutput: .replace,
                sampleCount: 1,
                stencil: nil
            )
        )

        let luminanceColor = GPUColor(red: 0.4, green: 0.8, blue: 0, alpha: 1)
        try device.beginFrame()

        try device.beginPass(Fixture.pass(into: luminance, stencil: nil, clearColor: luminanceColor))
        device.endPass()

        try device.beginPass(Fixture.pass(into: target, stencil: nil, clearColor: Fixture.transparent))
        device.setPipeline(pipeline)
        device.setTextures([GPUTextureBinding(texture: luminance, sampler: nil)])
        device.draw(vertexCount: 3, instanceCount: 1, firstVertex: 0, firstInstance: 0)
        device.endPass()

        try device.endFrame()

        let pixel = Fixture.pixel(try #require(device.readPixels(of: target)), x: 1, y: 1, width: 2)
        #expect(pixel == [102, 102, 102, 204])
    }

    @Test func aMultisampledPassResolvesIntoItsTarget() throws {
        let fixture = try #require(Fixture())
        let device = fixture.device
        let target = try #require(fixture.makeTexture(size: 4, format: .rgba8Unorm, usage: [.sampled, .renderTarget]))
        let multisampledDescriptor = GPUTextureDescriptor(
            width: 4,
            height: 4,
            format: .rgba8Unorm,
            isMipmapped: false,
            sampleCount: 4,
            usage: .renderTarget
        )

        let stencilDescriptor = GPUTextureDescriptor(
            width: 4,
            height: 4,
            format: .stencil8,
            isMipmapped: false,
            sampleCount: 4,
            usage: .renderTarget
        )

        let multisampled = try #require(device.makeTexture(multisampledDescriptor))
        let stencil = try #require(device.makeTexture(stencilDescriptor))
        let renderPass = GPURenderPass<MetalTexture, MetalDrawable>(
            target: .texture(target),
            multisampledColor: multisampled,
            stencil: stencil,
            clearColor: Fixture.red,
            area: nil
        )

        try device.beginFrame()
        try device.beginPass(renderPass)
        device.endPass()
        try device.endFrame()

        #expect(device.readPixels(of: target) == Fixture.repeated([255, 0, 0, 255], count: 16))
    }
}
#endif
