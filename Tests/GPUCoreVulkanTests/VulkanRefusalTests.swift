#if os(Android) || os(Linux)
import GPUCore
@testable import GPUCoreVulkan
import Testing

/// Inputs `VulkanDevice` refuses, instead of trapping or breaking a Vulkan rule.
@Suite(.serialized) struct VulkanRefusalTests {
    /// A texture that is only a render target is an attachment each pass clears and discards, so no pass targets it.
    @Test func aPassRefusesATargetThatIsntAlsoSampled() throws {
        let test = try VulkanTestDevice(surfaces: false)
        let attachment = try test.makeTexture(
            width: 4,
            height: 4,
            format: .rgba8Unorm,
            sampleCount: 1,
            usage: .renderTarget
        )

        try test.device.beginFrame()
        #expect(throws: GPUError.invalidUse, performing: {
            try test.device.beginPass(VulkanTestDevice.pass(into: attachment, clearColor: nil, area: nil))
        })

        try test.device.endFrame()
        test.finish()
    }

    /// Only render targets are multisampled, and only sampled textures have mips or a swizzled format.
    @Test func aTextureNoUsageAllowsIsRefused() throws {
        let test = try VulkanTestDevice(surfaces: false)
        let refusedDescriptors = [
            Self.descriptor(format: .rgba8Unorm, isMipmapped: false, sampleCount: 4, usage: .sampled),
            Self.descriptor(format: .rgba8Unorm, isMipmapped: false, sampleCount: 1, usage: []),
            Self.descriptor(format: .rgba8Unorm, isMipmapped: true, sampleCount: 1, usage: [.sampled, .renderTarget]),
            Self.descriptor(format: .rgba8Unorm, isMipmapped: true, sampleCount: 1, usage: .renderTarget),
            Self.descriptor(format: .alpha8Unorm, isMipmapped: false, sampleCount: 1, usage: .renderTarget),
            Self.descriptor(format: .luminanceAlpha8Unorm, isMipmapped: false, sampleCount: 1, usage: .renderTarget),
        ]

        for descriptor in refusedDescriptors {
            #expect(test.device.makeTexture(descriptor) == nil, "\(descriptor)")
        }

        test.finish()
    }

    @Test func aCopyOntoItselfIsRefused() throws {
        let test = try VulkanTestDevice(surfaces: false)
        let buffer = try #require(test.device.makeBuffer(byteCount: 16))
        let texture = try test.makeColorTarget(width: 2, height: 2)
        let pendingCommandCount = test.device.pendingCommands.count

        test.device.copy(buffer, to: buffer, byteCount: 16)
        test.device.copy(texture, to: texture)
        #expect(test.device.uploads.hasPendingOperations == false)
        #expect(test.device.pendingCommands.count == pendingCommandCount)
        test.finish()
    }

    /// A borrowed image may report any size, so a byte count that doesn't fit an `Int` is refused, not trapped on.
    @Test func aBorrowedTextureTooLargeToCountIsRefused() throws {
        let test = try VulkanTestDevice(surfaces: false)
        let texture = try test.makeColorTarget(width: 2, height: 2)
        let borrowed = VulkanTexture(
            borrowing: texture.image,
            view: texture.view,
            format: .rgba8Unorm,
            width: Int.max / 2,
            height: 2,
            usage: .sampled,
            layout: texture.layout,
            context: test.context
        )

        let pendingCommandCount = test.device.pendingCommands.count
        let pixels = [UInt8](repeating: 0, count: 16)
        pixels.withUnsafeBytes { test.device.replacePixels(of: borrowed, with: $0, bytesPerRow: 8) }
        #expect(test.device.pendingCommands.count == pendingCommandCount)
        #expect(test.device.readPixels(of: borrowed) == nil)
        test.finish()
    }

    private static func descriptor(
        format: GPUTextureFormat,
        isMipmapped: Bool,
        sampleCount: Int,
        usage: GPUTextureUsage
    ) -> GPUTextureDescriptor {
        GPUTextureDescriptor(
            width: 4,
            height: 4,
            format: format,
            isMipmapped: isMipmapped,
            sampleCount: sampleCount,
            usage: usage
        )
    }
}
#endif
