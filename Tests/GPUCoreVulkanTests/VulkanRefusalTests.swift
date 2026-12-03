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
}
#endif
