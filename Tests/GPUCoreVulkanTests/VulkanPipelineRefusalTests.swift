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

    /// Each slot needs a binding, with a sampler, of a texture shaders can sample other than the pass's target. A
    /// refused call also unbinds the textures bound before it.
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

        let fittingBindings = [GPUTextureBinding(texture: image, sampler: sampler)]
        let refusedBindings: [[GPUTextureBinding<VulkanTexture, VulkanSampler>]] = [
            [],
            [GPUTextureBinding(texture: image, sampler: nil)],
            [GPUTextureBinding(texture: attachment, sampler: sampler)],
            [GPUTextureBinding(texture: target, sampler: sampler)],
        ]

        try test.device.beginFrame()
        try test.device.beginPass(VulkanTestDevice.pass(into: target, clearColor: nil, area: nil))
        test.device.setPipeline(pipeline)
        for bindings in refusedBindings {
            test.device.setTextures(fittingBindings)
            #expect(test.device.frame?.pass?.texturesAreBound == true)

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

    /// A pipeline draws only in passes of its color format, sample count and stencil. A refused one unbinds the
    /// pipeline before it, so the draws after it are skipped and the target keeps the last color that was drawn.
    @Test func aPipelineForAnotherPassIsRefused() throws {
        let test = try VulkanTestDevice(surfaces: false)
        let target = try test.makeColorTarget(width: 2, height: 2)
        let triangle = try test.makeTriangle(above: -1)
        let fitting = try test.makeFillPipeline(
            colorFormat: .rgba8Unorm,
            sampleCount: 1,
            colorOutput: .replace,
            stencil: nil
        )

        let refusedPipelines = try [(GPUTextureFormat.rgba8Unorm, 4), (.bgra8Unorm, 1)].map { format, sampleCount in
            try test.makeFillPipeline(
                colorFormat: format,
                sampleCount: sampleCount,
                colorOutput: .replace,
                stencil: nil
            )
        }

        let blue = GPUColor(red: 0, green: 0, blue: 1, alpha: 1)
        try test.device.beginFrame()
        try test.device.beginPass(VulkanTestDevice.pass(into: target, clearColor: blue, area: nil))
        for refused in refusedPipelines {
            test.fill(triangle, with: fitting, color: [1, 0, 0, 1])
            test.fill(triangle, with: refused, color: [0, 1, 0, 1])
            #expect(test.device.frame?.pass?.pipeline == nil)
        }

        test.device.endPass()
        try test.device.endFrame()
        #expect(test.device.readPixels(of: target) == VulkanTestDevice.rows(VulkanTestDevice.red, count: 4))
        test.finish()
    }

    /// Setting a pipeline unbinds the textures, as on Metal and WebGPU, so `setTextures` binds them for it.
    @Test func aPipelineChangeUnbindsTheTextures() throws {
        let test = try VulkanTestDevice(surfaces: false)
        let pipeline = try test.makeCopyPipeline(on: test.device, fixedSampler: nil)
        let target = try test.makeColorTarget(width: 2, height: 2)
        let image = try test.makeColorTarget(width: 2, height: 2)
        let nearest = GPUSamplerDescriptor(filtersLinearly: false, filtersMipmapsLinearly: false)
        let sampler = try #require(test.device.makeSampler(nearest))

        try test.device.beginFrame()
        try test.device.beginPass(VulkanTestDevice.pass(into: target, clearColor: nil, area: nil))
        test.device.setPipeline(pipeline)
        test.device.setTextures([GPUTextureBinding(texture: image, sampler: sampler)])
        #expect(test.device.frame?.pass?.texturesAreBound == true)

        test.device.setPipeline(pipeline)
        #expect(test.device.frame?.pass?.texturesAreBound == false)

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
