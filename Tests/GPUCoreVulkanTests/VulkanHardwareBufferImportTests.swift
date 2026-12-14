#if os(Android) || os(Linux)
import CVulkan
import GPUCore
@testable import GPUCoreVulkan
import Testing

/// Textures sharing the memory of an `AHardwareBuffer`, as a video decoder's frames do.
@Suite(.serialized) struct VulkanHardwareBufferImportTests {
    /// Luma 235 over 16, with neutral chroma, reads as gray levels in the range the driver suggests.
    ///
    /// A borrowed texture let go of first leaves the image, its view and its memory to the imported texture.
    @Test(arguments: [false, true])
    func anImportedHardwareBufferIsSampledThroughItsConversion(throughBorrowedTexture: Bool) throws {
        #if os(Android)
        let (test, buffer) = try Self.prepare()
        let sampler = try Self.makeConvertingSampler(for: buffer, on: test)
        let imported = try Self.importTexture(of: buffer, sampler: sampler, on: test)
        _ = try #require(imported.borrowed())
        let texture = throughBorrowedTexture ? try #require(imported.borrowed()) : imported

        let pipeline = try test.makeCopyPipeline(on: test.device, fixedSampler: sampler)
        let target = try test.makeColorTarget(width: 16, height: 16)

        test.device.acquireFromProducer(texture)
        try test.device.beginFrame()
        try test.device.beginPass(VulkanTestDevice.pass(into: target, clearColor: nil, area: nil))

        test.device.setPipeline(pipeline)
        test.device.setTextures([GPUTextureBinding(texture: texture, sampler: nil)])
        test.drawTriangle()

        test.device.endPass()
        try test.device.endFrame()

        // Full range takes luma as it is, and narrow range stretches 16 to 235 over the whole range.
        let isFullRange = sampler.hardwareBufferFormat?.range == VK_SAMPLER_YCBCR_RANGE_ITU_FULL
        let top: [UInt8] = isFullRange ? [235, 235, 235, 255] : [255, 255, 255, 255]
        let bottom: [UInt8] = isFullRange ? [16, 16, 16, 255] : [0, 0, 0, 255]

        let pixels = try #require(test.device.readPixels(of: target))
        let rowByteCount = 16 * 4
        #expect(Self.isClose(pixels.prefix(rowByteCount), to: top), "\(pixels.prefix(rowByteCount))")
        #expect(Self.isClose(pixels.suffix(rowByteCount), to: bottom), "\(pixels.suffix(rowByteCount))")
        withExtendedLifetime((buffer, imported)) {}
        test.finish()
        #else
        try Test.cancel("AHardwareBuffer exists only on Android")
        #endif
    }

    /// A slot that converts YCbCr takes only a view with its conversion, and a slot that doesn't takes none.
    @Test func aBindingIsRefusedBySlotsOfAnotherConversion() throws {
        #if os(Android)
        let (test, buffer) = try Self.prepare()
        let sampler = try Self.makeConvertingSampler(for: buffer, on: test)
        let texture = try Self.importTexture(of: buffer, sampler: sampler, on: test)

        let converting = try test.makeCopyPipeline(on: test.device, fixedSampler: sampler)
        let plain = try test.makeCopyPipeline(on: test.device, fixedSampler: nil)

        let image = try test.makeColorTarget(width: 16, height: 16)
        let target = try test.makeColorTarget(width: 16, height: 16)
        let nearest = GPUSamplerDescriptor(filtersLinearly: false, filtersMipmapsLinearly: false)
        let plainSampler = try #require(test.device.makeSampler(nearest))

        try test.device.beginFrame()
        try test.device.beginPass(VulkanTestDevice.pass(into: target, clearColor: nil, area: nil))

        test.device.setPipeline(plain)
        test.device.setTextures([GPUTextureBinding(texture: texture, sampler: plainSampler)])
        #expect(test.device.frame?.pass?.texturesAreBound == false)

        test.device.setPipeline(converting)
        test.device.setTextures([GPUTextureBinding(texture: texture, sampler: nil)])
        #expect(test.device.frame?.pass?.texturesAreBound == true)

        test.device.setTextures([GPUTextureBinding(texture: image, sampler: plainSampler)])
        #expect(test.device.frame?.pass?.texturesAreBound == false)

        test.device.endPass()
        try test.device.endFrame()
        withExtendedLifetime(buffer) {}
        test.finish()
        #else
        try Test.cancel("AHardwareBuffer exists only on Android")
        #endif
    }

    #if os(Android)
    /// A device that imports hardware buffers, and a 16 by 16 buffer whose top half is white and bottom half black.
    static func prepare() throws -> (VulkanTestDevice, YCbCrHardwareBuffer) {
        let test = try VulkanTestDevice(surfaces: false)
        if test.context.hardwareBuffers == nil {
            try Test.cancel("the device can't import hardware buffers")
        }

        guard let buffer = YCbCrHardwareBuffer(width: 16, height: 16) else {
            try Test.cancel("the allocator has no CPU-writable YCbCr 4:2:0 hardware buffer")
        }

        try #require(buffer.fill(topLuma: 235, bottomLuma: 16))
        return (test, buffer)
    }

    /// A sampler converting with what the driver suggests for `buffer`.
    static func makeConvertingSampler(
        for buffer: YCbCrHardwareBuffer,
        on test: VulkanTestDevice
    ) throws -> VulkanSampler {
        let properties = try #require(VulkanHardwareBufferProperties(of: buffer.buffer, context: test.context))
        print("hardware buffer format: \(properties.format)")
        return try #require(test.device.makeSampler(hardwareBufferFormat: properties.format))
    }

    /// The whole of `buffer` as a texture sampled through `sampler`.
    static func importTexture(
        of buffer: YCbCrHardwareBuffer,
        sampler: VulkanSampler,
        on test: VulkanTestDevice
    ) throws -> VulkanTexture {
        let properties = try #require(VulkanHardwareBufferProperties(of: buffer.buffer, context: test.context))
        return try #require(
            test.context.makeTexture(
                hardwareBuffer: buffer.buffer,
                properties: properties,
                width: 16,
                height: 16,
                sampler: sampler
            )
        )
    }
    #endif

    /// Whether every pixel of `pixels` is within 8 of `color` in each channel.
    private static func isClose(_ pixels: ArraySlice<UInt8>, to color: [UInt8]) -> Bool {
        pixels.indices.allSatisfy { abs(Int(pixels[$0]) - Int(color[($0 - pixels.startIndex) % 4])) <= 8 }
    }
}
#endif
