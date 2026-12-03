#if os(Android) || os(Linux)
import GPUCore
@testable import GPUCoreVulkan
import Testing

/// Pipelines and texture bindings `VulkanDevice` refuses, instead of breaking a Vulkan rule.
@Suite(.serialized) struct VulkanPipelineRefusalTests {
    @Test func aPipelineTheDeviceCantDrawWithIsRefused() throws {
        let test = try VulkanTestDevice(surfaces: false)
        let position = GPUVertexAttribute(location: 0, format: .float32x2, offset: 0)
        let positions = GPUVertexBufferLayout(stride: 8, stepsPerInstance: false, attributes: [position])
        let sharedLocation = GPUVertexBufferLayout(stride: 8, stepsPerInstance: false, attributes: [position, position])
        let slot = GPUTextureSlot<VulkanSampler>(fixedSampler: nil)

        let stencilColor = try Self.fillDescriptor(
            on: test,
            colorFormat: .stencil8,
            vertexBuffers: [positions],
            slots: []
        )

        let sharedLocations = try Self.fillDescriptor(
            on: test,
            colorFormat: .rgba8Unorm,
            vertexBuffers: [sharedLocation],
            slots: []
        )

        let seventeenSlots = try Self.fillDescriptor(
            on: test,
            colorFormat: .rgba8Unorm,
            vertexBuffers: [positions],
            slots: Array(repeating: slot, count: 17)
        )

        #expect(test.device.makePipeline(stencilColor) == nil)
        #expect(test.device.makePipeline(sharedLocations) == nil)
        #expect(test.device.makePipeline(seventeenSlots) == nil)
        test.finish()
    }

    /// Each slot needs one binding, with a sampler, of a texture shaders can sample.
    @Test func bindingsThatDontFitTheSlotsAreRefused() throws {
        let test = try VulkanTestDevice(surfaces: false)
        let pipeline = try test.makeCopyPipeline(on: test.device, fixedSampler: nil)
        let target = try test.makeColorTarget(width: 2, height: 2)
        let image = try test.makeColorTarget(width: 2, height: 2)
        let attachment = try test.makeTexture(
            width: 2,
            height: 2,
            format: .rgba8Unorm,
            sampleCount: 1,
            usage: .renderTarget
        )

        let nearest = GPUSamplerDescriptor(filtersLinearly: false, filtersMipmapsLinearly: false)
        let sampler = try #require(test.device.makeSampler(nearest))

        try test.device.beginFrame()
        try test.device.beginPass(VulkanTestDevice.pass(into: target, clearColor: nil, area: nil))
        test.device.setPipeline(pipeline)

        let refusedBindings: [[GPUTextureBinding<VulkanTexture, VulkanSampler>]] = [
            [],
            [GPUTextureBinding(texture: image, sampler: nil)],
            [GPUTextureBinding(texture: attachment, sampler: sampler)],
        ]

        for bindings in refusedBindings {
            test.device.setTextures(bindings)
            #expect(test.device.frame?.pass?.texturesAreBound == false)
        }

        test.device.endPass()
        try test.device.endFrame()
        test.finish()
    }

    /// Bindings beyond the pipeline's slots are ignored, as on Metal and WebGPU.
    @Test func bindingsBeyondTheSlotsAreIgnored() throws {
        let test = try VulkanTestDevice(surfaces: false)
        let pipeline = try test.makeCopyPipeline(on: test.device, fixedSampler: nil)
        let target = try test.makeColorTarget(width: 2, height: 2)

        let red = try test.makeColorTarget(width: 2, height: 2)
        let pixels = VulkanTestDevice.rows(VulkanTestDevice.red, count: 4)
        pixels.withUnsafeBytes { test.device.replacePixels(of: red, with: $0, bytesPerRow: 8) }

        let nearest = GPUSamplerDescriptor(filtersLinearly: false, filtersMipmapsLinearly: false)
        let sampler = try #require(test.device.makeSampler(nearest))

        try test.device.beginFrame()
        try test.device.beginPass(VulkanTestDevice.pass(into: target, clearColor: nil, area: nil))
        test.device.setPipeline(pipeline)
        test.device.setTextures([
            GPUTextureBinding(texture: red, sampler: sampler),
            GPUTextureBinding(texture: target, sampler: nil),
        ])

        #expect(test.device.frame?.pass?.texturesAreBound == true)
        test.drawTriangle()

        test.device.endPass()
        try test.device.endFrame()
        #expect(test.device.readPixels(of: target) == pixels)
        test.finish()
    }

    /// A pipeline draws only in passes of its color format, sample count and stencil.
    @Test func aPipelineForAnotherPassIsRefused() throws {
        let test = try VulkanTestDevice(surfaces: false)
        let target = try test.makeColorTarget(width: 2, height: 2)
        let multisampled = try test.makeFillPipeline(
            colorFormat: .rgba8Unorm,
            sampleCount: 4,
            colorOutput: .replace,
            stencil: nil
        )

        let otherFormat = try test.makeFillPipeline(
            colorFormat: .bgra8Unorm,
            sampleCount: 1,
            colorOutput: .replace,
            stencil: nil
        )

        try test.device.beginFrame()
        try test.device.beginPass(VulkanTestDevice.pass(into: target, clearColor: nil, area: nil))
        test.device.setPipeline(multisampled)
        test.device.setPipeline(otherFormat)
        #expect(test.device.frame?.pass?.pipeline == nil)

        test.device.endPass()
        try test.device.endFrame()
        test.finish()
    }

    /// Each pipeline has a set layout of its own, so switching pipelines binds the textures again.
    @Test func aPipelineWithAnotherSetLayoutBindsTheTexturesAgain() throws {
        let test = try VulkanTestDevice(surfaces: false)
        let first = try test.makeCopyPipeline(on: test.device, fixedSampler: nil)
        let second = try test.makeCopyPipeline(on: test.device, fixedSampler: nil)
        let target = try test.makeColorTarget(width: 2, height: 2)
        let image = try test.makeColorTarget(width: 2, height: 2)
        let nearest = GPUSamplerDescriptor(filtersLinearly: false, filtersMipmapsLinearly: false)
        let sampler = try #require(test.device.makeSampler(nearest))

        try test.device.beginFrame()
        try test.device.beginPass(VulkanTestDevice.pass(into: target, clearColor: nil, area: nil))
        test.device.setPipeline(first)
        test.device.setTextures([GPUTextureBinding(texture: image, sampler: sampler)])
        test.device.setPipeline(second)
        #expect(test.device.frame?.pass?.texturesAreBound == true)
        test.drawTriangle()

        test.device.endPass()
        try test.device.endFrame()
        test.finish()
    }

    /// A descriptor for the fill shaders, which `makePipeline` may refuse.
    private static func fillDescriptor(
        on test: VulkanTestDevice,
        colorFormat: GPUTextureFormat,
        vertexBuffers: [GPUVertexBufferLayout],
        slots: [GPUTextureSlot<VulkanSampler>]
    ) throws -> GPUPipelineDescriptor<VulkanShaderLibrary, VulkanSampler> {
        let library = VulkanShaderLibrary(
            device: test.device,
            vertex: VulkanFillShaders.vertex,
            fragment: VulkanFillShaders.fragment
        )

        return GPUPipelineDescriptor(
            library: try #require(library),
            vertexFunction: "main",
            fragmentFunction: "main",
            vertexBuffers: vertexBuffers,
            textureSlots: slots,
            colorFormat: colorFormat,
            sampleCount: 1,
            colorOutput: .replace,
            stencil: nil
        )
    }
}
#endif
