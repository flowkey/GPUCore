import GPUCore
import GPUCoreWebGPU

/// Mipmap levels, drawn from level 0 after uploads and on request.
extension WebGPUDeviceTests {
    static let mipmapTests = [
        WebGPUDeviceTest(name: "replacedPixelsRegenerateEveryLevel", record: replacedPixelsRegenerateEveryLevel),
        WebGPUDeviceTest(name: "generatedMipmapsFollowWhatAFrameDrew", record: generatedMipmapsFollowWhatAFrameDrew),
    ]

    /// A 4 x 4 texture with three levels.
    static func makeMipmappedTexture(_ fixture: Fixture, usage: GPUTextureUsage) throws(GPUError) -> WebGPUTexture {
        let descriptor = GPUTextureDescriptor(
            width: 4,
            height: 4,
            format: .rgba8Unorm,
            isMipmapped: true,
            sampleCount: 1,
            usage: usage
        )

        return try required(fixture.device.makeTexture(descriptor), "The mipmapped texture")
    }

    /// Draws `texture` into the whole of a 1 x 1 `target`, which samples its last level when filtering mipmaps.
    static func drawShrunk(
        _ texture: WebGPUTexture,
        into target: WebGPUTexture,
        filtersMipmapsLinearly: Bool,
        fixture: Fixture
    ) throws(GPUError) {
        let device = fixture.device
        let descriptor = GPUSamplerDescriptor(filtersLinearly: false, filtersMipmapsLinearly: filtersMipmapsLinearly)
        let sampler = try required(device.makeSampler(descriptor), "The sampler")
        let pipeline = try required(fixture.makeSampledPipeline(fixedSampler: sampler), "The pipeline")
        try fixture.drawFrame(into: target, clearColor: Fixture.transparent, area: nil) {
            device.setPipeline(pipeline)
            device.setTextures([GPUTextureBinding(texture: texture, sampler: nil)])
            device.draw(vertexCount: 3, instanceCount: 1, firstVertex: 0, firstInstance: 0)
        }
    }

    /// The last level of a black and white checkerboard is gray. Level 0 alone, sampled nearest, is black or white.
    static func replacedPixelsRegenerateEveryLevel(_ fixture: Fixture) throws(GPUError) -> () -> Void {
        let texture = try makeMipmappedTexture(fixture, usage: .sampled)
        let blackThenWhite = Fixture.repeated([0, 0, 0, 255, 255, 255, 255, 255], count: 2)
        let whiteThenBlack = Fixture.repeated([255, 255, 255, 255, 0, 0, 0, 255], count: 2)
        let checkerboard = Fixture.repeated(blackThenWhite + whiteThenBlack, count: 2)
        checkerboard.withUnsafeBytes { fixture.device.replacePixels(of: texture, with: $0, bytesPerRow: 16) }

        let mipmapped = try fixture.requiredTarget(size: 1)
        let unmipmapped = try fixture.requiredTarget(size: 1)
        try drawShrunk(texture, into: mipmapped, filtersMipmapsLinearly: true, fixture: fixture)
        try drawShrunk(texture, into: unmipmapped, filtersMipmapsLinearly: false, fixture: fixture)

        let readbacks = [WebGPUReadback(mipmapped), WebGPUReadback(unmipmapped)]
        return {
            let gray = readbacks[0].pixels
            expect(gray[0], in: 126 ... 129, "The last level's red")
            expect(gray[3], in: 255 ... 255, "The last level's alpha")

            let level0 = readbacks[1].pixels
            expect(level0[0] == 0 || level0[0] == 255, "Level 0 sampled nearest is black or white")
        }
    }

    /// Mipmaps generated after a frame are drawn from what that frame drew, not from the uploaded pixels before it.
    static func generatedMipmapsFollowWhatAFrameDrew(_ fixture: Fixture) throws(GPUError) -> () -> Void {
        let device = fixture.device
        let texture = try makeMipmappedTexture(fixture, usage: [.sampled, .renderTarget])
        let red = Fixture.repeated([255, 0, 0, 255], count: 16)
        red.withUnsafeBytes { device.replacePixels(of: texture, with: $0, bytesPerRow: 16) }

        let blue = GPUColor(red: 0, green: 0, blue: 1, alpha: 1)
        try fixture.drawFrame(into: texture, clearColor: blue, area: nil) {}
        device.generateMipmaps(of: texture)

        let target = try fixture.requiredTarget(size: 1)
        try drawShrunk(texture, into: target, filtersMipmapsLinearly: true, fixture: fixture)
        let readback = WebGPUReadback(target)
        return { expect(readback.pixels, equals: [0, 0, 255, 255], "The last level") }
    }
}
