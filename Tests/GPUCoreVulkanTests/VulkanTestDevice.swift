#if os(Android) || os(Linux)
import CVulkan
import GPUCore
@testable import GPUCoreVulkan
import Testing

/// A device on the first usable Vulkan device, and what the tests draw with.
final class VulkanTestDevice {
    static let red: [UInt8] = [255, 0, 0, 255]
    static let green: [UInt8] = [0, 255, 0, 255]
    static let blue: [UInt8] = [0, 0, 255, 255]

    let context: VulkanContext
    let device: VulkanDevice

    convenience init(surfaces: Bool) throws {
        try self.init(surfaces: surfaces, replacingFunctions: { _ in })
    }

    /// Skips the test on a host without a Vulkan loader.
    ///
    /// It fails the test there instead when `GPUCORE_VULKAN_EXPECT_DEVICES` is set. `replacingFunctions` may replace
    /// device functions, to inject faults.
    init(surfaces: Bool, replacingFunctions: (inout VulkanFunctions) -> Void) throws {
        do {
            let options = VulkanContext.Options.fromEnvironment(surfaces: surfaces)
            context = try VulkanContext(options: options, replacingFunctions: replacingFunctions)
        } catch .noLoader {
            #expect(VulkanContextTests.expectedDevices.isEmpty, "no Vulkan loader on this host")
            try Test.cancel("no Vulkan loader on this host")
        }

        device = try #require(VulkanDevice(context: context))
    }

    /// Waits for the device, then requires that validation, when on, reported nothing.
    func finish() {
        device.waitUntilIdle()
        #expect(context.validationLog.messageCount == 0, "\(context.validationLog.messages)")
    }

    func makeTexture(
        width: Int,
        height: Int,
        format: GPUTextureFormat,
        sampleCount: Int,
        usage: GPUTextureUsage
    ) throws -> VulkanTexture {
        let descriptor = GPUTextureDescriptor(
            width: width,
            height: height,
            format: format,
            isMipmapped: false,
            sampleCount: sampleCount,
            usage: usage
        )

        return try #require(device.makeTexture(descriptor))
    }

    /// A texture passes draw into and that is sampled and read back.
    func makeColorTarget(width: Int, height: Int) throws -> VulkanTexture {
        let usage: GPUTextureUsage = [.sampled, .renderTarget]
        return try makeTexture(width: width, height: height, format: .rgba8Unorm, sampleCount: 1, usage: usage)
    }

    static func pass(
        into target: VulkanTexture,
        clearColor: GPUColor?,
        area: GPUPixelRectangle?
    ) -> GPURenderPass<VulkanTexture, VulkanDrawable> {
        GPURenderPass(
            target: .texture(target),
            multisampledColor: nil,
            stencil: nil,
            clearColor: clearColor,
            area: area
        )
    }

    /// A pipeline filling the triangles of a vertex buffer of `float32x2` clip-space positions with a uniform color.
    ///
    /// It draws into targets of `colorFormat`.
    func makeFillPipeline(
        colorFormat: GPUTextureFormat,
        sampleCount: Int,
        colorOutput: GPUColorOutput,
        stencil: GPUStencilState?
    ) throws -> VulkanPipeline {
        let library = VulkanShaderLibrary(
            device: device,
            vertex: VulkanFillShaders.vertex,
            fragment: VulkanFillShaders.fragment
        )

        let position = GPUVertexAttribute(location: 0, format: .float32x2, offset: 0)
        let positions = GPUVertexBufferLayout(stride: 8, stepsPerInstance: false, attributes: [position])
        let descriptor = GPUPipelineDescriptor<VulkanShaderLibrary, VulkanSampler>(
            library: try #require(library),
            vertexFunction: "main",
            fragmentFunction: "main",
            vertexBuffers: [positions],
            textureSlots: [],
            colorFormat: colorFormat,
            sampleCount: sampleCount,
            colorOutput: colorOutput,
            stencil: stencil
        )

        return try #require(device.makePipeline(descriptor))
    }

    /// A buffer of the clip-space positions of a triangle covering the part of clip space above `bottom`.
    func makeTriangle(above bottom: Float) throws -> VulkanBuffer {
        // The hypotenuse crosses x = 1 halfway up, so the triangle reaches y = 1 there.
        let top = 2 - bottom
        let positions: [Float] = [-1, bottom, 3, bottom, -1, top]
        let buffer = try #require(device.makeBuffer(byteCount: 24))
        positions.withUnsafeBytes { device.write($0, to: buffer, at: 0) }
        return buffer
    }

    func setColor(_ color: [Float]) {
        color.withUnsafeBytes { device.setUniformBytes($0) }
    }

    func drawTriangle() {
        device.draw(vertexCount: 3, instanceCount: 1, firstVertex: 0, firstInstance: 0)
    }

    /// Draws `triangle` with `pipeline` in `color`, in the pass being recorded.
    func fill(_ triangle: VulkanBuffer, with pipeline: VulkanPipeline, color: [Float]) {
        device.setPipeline(pipeline)
        device.setVertexBuffer(triangle, offset: 0, slot: 0)
        setColor(color)
        drawTriangle()
    }

    /// A pipeline sampling texture slot 0, with `fixedSampler` fixed into it, over the whole target.
    ///
    /// It has no vertex buffers.
    func makeCopyPipeline(on copyingDevice: VulkanDevice, fixedSampler: VulkanSampler?) throws -> VulkanPipeline {
        // Runtime arrays, as SPIR-V from another compiler comes, where the fill pipeline takes the plugin's.
        let vertexWords = VulkanCopyShaders.vertex.indices.map { VulkanCopyShaders.vertex[$0] }
        let fragmentWords = VulkanCopyShaders.fragment.indices.map { VulkanCopyShaders.fragment[$0] }
        let library = VulkanShaderLibrary(device: copyingDevice, vertex: vertexWords, fragment: fragmentWords)

        let descriptor = GPUPipelineDescriptor<VulkanShaderLibrary, VulkanSampler>(
            library: try #require(library),
            vertexFunction: "main",
            fragmentFunction: "main",
            vertexBuffers: [],
            textureSlots: [GPUTextureSlot(fixedSampler: fixedSampler)],
            colorFormat: .rgba8Unorm,
            sampleCount: 1,
            colorOutput: .replace,
            stencil: nil
        )

        return try #require(copyingDevice.makePipeline(descriptor))
    }

    /// Draws `texture` over the whole pass target with `pipeline` from `makeCopyPipeline`, in the pass being recorded.
    static func copy(_ texture: VulkanTexture, with pipeline: VulkanPipeline, on copyingDevice: VulkanDevice) throws {
        let nearest = GPUSamplerDescriptor(filtersLinearly: false, filtersMipmapsLinearly: false)
        let sampler = try #require(copyingDevice.makeSampler(nearest))
        copyingDevice.setPipeline(pipeline)
        copyingDevice.setTextures([GPUTextureBinding(texture: texture, sampler: sampler)])
        copyingDevice.draw(vertexCount: 3, instanceCount: 1, firstVertex: 0, firstInstance: 0)
    }

    /// The stencil states that mark where a draw covers, and that let draws through only inside the mark.
    static var stencilMarking: (marking: GPUStencilState, insideMarkTest: GPUStencilState) {
        let mark = GPUStencilFace(comparison: .always, passOperation: .incrementWrap)
        let insideMark = GPUStencilFace(comparison: .notEqual, passOperation: .keep)
        let marking = GPUStencilState(writeMask: 0xFF, front: mark, back: mark)
        let insideMarkTest = GPUStencilState(writeMask: 0, front: insideMark, back: insideMark)
        return (marking, insideMarkTest)
    }

    /// `count` rows of the pixels in `row`.
    static func rows(_ row: [UInt8], count: Int) -> [UInt8] {
        Array([[UInt8]](repeating: row, count: count).joined())
    }
}
#endif
