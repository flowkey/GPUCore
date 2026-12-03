import GPUCore
import GPUCoreWebGPU

/// The device tests the page runs, in order.
enum WebGPUDeviceTests {
    typealias Fixture = WebGPUTestFixture

    static let all = [
        drawingTests,
        orderingTests,
        mipmapTests,
        passTests,
        textureTests,
        refusalTests,
        skippedDrawTests,
        actionTests,
        surfaceTests,
    ].flatMap { $0 }

    static let drawingTests = [
        WebGPUDeviceTest(name: "uploadedPixelsReadBackInEveryFormat", record: uploadedPixelsReadBackInEveryFormat),
        WebGPUDeviceTest(name: "aPassClearsItsTargetForLaterReading", record: aPassClearsItsTargetForLaterReading),
        WebGPUDeviceTest(name: "aScissoredDrawCoversOnlyItsRectangle", record: aScissoredDrawCoversOnlyItsRectangle),
        WebGPUDeviceTest(name: "premultipliedColorBlendsOverTheTarget", record: premultipliedColorBlendsOverTheTarget),
        WebGPUDeviceTest(
            name: "aPassAreaClipsTheScissorButNotTheViewport",
            record: aPassAreaClipsTheScissorButNotTheViewport
        ),
        WebGPUDeviceTest(name: "aLaterPassSamplesWhatAnEarlierOneDrew", record: aLaterPassSamplesWhatAnEarlierOneDrew),
    ]

    static func uploadedPixelsReadBackInEveryFormat(_ fixture: Fixture) throws(GPUError) -> () -> Void {
        let rgba = try required(fixture.makeTexture(size: 2, format: .rgba8Unorm, usage: .sampled), "The RGBA texture")
        let bgra = try required(fixture.makeTexture(size: 2, format: .bgra8Unorm, usage: .sampled), "The BGRA texture")
        let pixels = Fixture.repeated([1, 2, 3, 4], count: 4)
        pixels.withUnsafeBytes { fixture.device.replacePixels(of: rgba, with: $0, bytesPerRow: 8) }
        pixels.withUnsafeBytes { fixture.device.replacePixels(of: bgra, with: $0, bytesPerRow: 8) }

        let readbacks = [WebGPUReadback(rgba), WebGPUReadback(bgra)]
        return {
            expect(readbacks[0].pixels, equals: Fixture.repeated([1, 2, 3, 4], count: 4), "RGBA pixels")
            expect(readbacks[1].pixels, equals: Fixture.repeated([3, 2, 1, 4], count: 4), "BGRA pixels")
        }
    }

    static func aPassClearsItsTargetForLaterReading(_ fixture: Fixture) throws(GPUError) -> () -> Void {
        let target = try fixture.requiredTarget(size: 4)
        try fixture.drawFrame(into: target, clearColor: Fixture.red, area: nil) {}

        let readback = WebGPUReadback(target)
        return { expect(readback.pixels, equals: Fixture.repeated([255, 0, 0, 255], count: 16), "The cleared target") }
    }

    static func aScissoredDrawCoversOnlyItsRectangle(_ fixture: Fixture) throws(GPUError) -> () -> Void {
        let device = fixture.device
        let target = try fixture.requiredTarget(size: 4)
        let pipeline = try fixture.requiredColorPipeline(colorOutput: .replace)
        let buffer = try fixture.makeVertexBuffer(Fixture.wholeTarget)

        try fixture.drawFrame(into: target, clearColor: Fixture.transparent, area: nil) {
            device.setPipeline(pipeline)
            device.setVertexBuffer(buffer, offset: 0, slot: 0)
            setUniformColor(SIMD4(0, 1, 0, 1), on: device)
            device.setScissor(GPUPixelRectangle(x: 0, y: 0, width: 2, height: 4))
            device.draw(vertexCount: 3, instanceCount: 1, firstVertex: 0, firstInstance: 0)
        }

        let readback = WebGPUReadback(target)
        return {
            let pixels = readback.pixels
            expect(Fixture.pixel(pixels, x: 1, y: 3, width: 4), equals: [0, 255, 0, 255], "Inside the scissor")
            expect(Fixture.pixel(pixels, x: 2, y: 0, width: 4), equals: [0, 0, 0, 0], "Outside the scissor")
        }
    }

    static func premultipliedColorBlendsOverTheTarget(_ fixture: Fixture) throws(GPUError) -> () -> Void {
        let device = fixture.device
        let target = try fixture.requiredTarget(size: 2)
        let pipeline = try fixture.requiredColorPipeline(colorOutput: .premultipliedOver)
        let buffer = try fixture.makeVertexBuffer(Fixture.wholeTarget)

        try fixture.drawFrame(into: target, clearColor: Fixture.red, area: nil) {
            device.setPipeline(pipeline)
            device.setVertexBuffer(buffer, offset: 0, slot: 0)
            setUniformColor(SIMD4(0, 0, 0.5, 0.5), on: device)
            device.draw(vertexCount: 3, instanceCount: 1, firstVertex: 0, firstInstance: 0)
        }

        let readback = WebGPUReadback(target)
        return {
            let pixel = Fixture.pixel(readback.pixels, x: 0, y: 0, width: 2)
            expect(pixel[0], in: 127 ... 128, "Red")
            expect(pixel[2], in: 127 ... 128, "Blue")
            expect(pixel[3], in: 255 ... 255, "Alpha")
        }
    }

    static func aPassAreaClipsTheScissorButNotTheViewport(_ fixture: Fixture) throws(GPUError) -> () -> Void {
        let device = fixture.device
        let target = try fixture.requiredTarget(size: 4)
        let pipeline = try fixture.requiredColorPipeline(colorOutput: .replace)

        // Two triangles over the right half of clip space, then a triangle over all of it.
        let buffer = try fixture.makeVertexBuffer([0, -1, 1, -1, 0, 1, 1, -1, 1, 1, 0, 1, -1, -1, 3, -1, -1, 3])
        try fixture.drawFrame(into: target, clearColor: Fixture.red, area: nil) {}

        let leftHalf = GPUPixelRectangle(x: 0, y: 0, width: 2, height: 4)
        try fixture.drawFrame(into: target, clearColor: nil, area: leftHalf) {
            device.setPipeline(pipeline)
            device.setVertexBuffer(buffer, offset: 0, slot: 0)
            setUniformColor(SIMD4(0, 0, 1, 1), on: device)
            device.draw(vertexCount: 6, instanceCount: 1, firstVertex: 0, firstInstance: 0)

            device.setScissor(GPUPixelRectangle(x: 0, y: 0, width: 4, height: 1))
            setUniformColor(SIMD4(0, 1, 0, 1), on: device)
            device.draw(vertexCount: 3, instanceCount: 1, firstVertex: 6, firstInstance: 0)
        }

        let readback = WebGPUReadback(target)
        return {
            let pixels = readback.pixels
            expect(Fixture.pixel(pixels, x: 1, y: 0, width: 4), equals: [0, 255, 0, 255], "Inside area and scissor")
            expect(Fixture.pixel(pixels, x: 1, y: 2, width: 4), equals: [255, 0, 0, 255], "Below the scissor")
            expect(Fixture.pixel(pixels, x: 2, y: 0, width: 4), equals: [255, 0, 0, 255], "Right of the area")
            expect(Fixture.pixel(pixels, x: 3, y: 3, width: 4), equals: [255, 0, 0, 255], "Right half of the viewport")
        }
    }

    static func aLaterPassSamplesWhatAnEarlierOneDrew(_ fixture: Fixture) throws(GPUError) -> () -> Void {
        let device = fixture.device
        let usage: GPUTextureUsage = [.sampled, .renderTarget]
        let drawn = try required(fixture.makeTexture(size: 2, format: .rgba8Unorm, usage: usage), "The drawn texture")
        let target = try required(fixture.makeTexture(size: 2, format: .rgba8Unorm, usage: usage), "The target")

        let samplerDescriptor = GPUSamplerDescriptor(filtersLinearly: false, filtersMipmapsLinearly: false)
        let sampler = try required(device.makeSampler(samplerDescriptor), "The sampler")
        let pipeline = try required(fixture.makeSampledPipeline(fixedSampler: sampler), "The pipeline")

        try device.beginFrame()
        let drawnColor = GPUColor(red: 0.4, green: 0.8, blue: 0, alpha: 1)
        try device.beginPass(Fixture.pass(into: drawn, stencil: nil, clearColor: drawnColor))
        device.endPass()

        try device.beginPass(Fixture.pass(into: target, stencil: nil, clearColor: Fixture.transparent))
        device.setPipeline(pipeline)
        device.setTextures([GPUTextureBinding(texture: drawn, sampler: nil)])
        device.draw(vertexCount: 3, instanceCount: 1, firstVertex: 0, firstInstance: 0)
        device.endPass()

        try device.endFrame()

        let readback = WebGPUReadback(target)
        return { expect(Fixture.pixel(readback.pixels, x: 1, y: 1, width: 2), equals: [102, 204, 0, 255], "Sampled") }
    }
}
