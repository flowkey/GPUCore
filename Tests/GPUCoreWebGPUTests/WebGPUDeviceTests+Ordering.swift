import GPUCore
import GPUCoreWebGPU

/// Writes, copies and uniforms, which run in call order before the passes of the next frame that ends.
extension WebGPUDeviceTests {
    static let orderingTests = [
        WebGPUDeviceTest(
            name: "aGrownBufferKeepsTheContentsCopiedIntoIt",
            record: aGrownBufferKeepsTheContentsCopiedIntoIt
        ),
        WebGPUDeviceTest(name: "writesAndCopiesRunInCallOrder", record: writesAndCopiesRunInCallOrder),
        WebGPUDeviceTest(name: "aWriteDuringAFrameRunsBeforeItsPasses", record: aWriteDuringAFrameRunsBeforeItsPasses),
        WebGPUDeviceTest(name: "consecutiveFramesKeepTheirOwnUniforms", record: consecutiveFramesKeepTheirOwnUniforms),
        WebGPUDeviceTest(
            name: "aFrameMayUseMoreUniformsThanOneBlockHolds",
            record: aFrameMayUseMoreUniformsThanOneBlockHolds
        ),
        WebGPUDeviceTest(name: "uniformsAfterTheGivenBytesReadAsZero", record: uniformsAfterTheGivenBytesReadAsZero),
    ]

    /// Draws the triangles of `buffer` over `target` in `color`, in a frame of its own cleared to transparent.
    static func drawTriangle(
        of buffer: WebGPUBuffer,
        into target: WebGPUTexture,
        color: SIMD4<Float>,
        fixture: Fixture
    ) throws(GPUError) {
        let device = fixture.device
        let pipeline = try fixture.requiredColorPipeline(colorOutput: .replace)
        try fixture.drawFrame(into: target, clearColor: Fixture.transparent, area: nil) {
            device.setPipeline(pipeline)
            device.setVertexBuffer(buffer, offset: 0, slot: 0)
            setUniformColor(color, on: device)
            device.draw(vertexCount: 3, instanceCount: 1, firstVertex: 0, firstInstance: 0)
        }
    }

    static func aGrownBufferKeepsTheContentsCopiedIntoIt(_ fixture: Fixture) throws(GPUError) -> () -> Void {
        let device = fixture.device
        let target = try fixture.requiredTarget(size: 2)
        let small = try fixture.makeVertexBuffer(Fixture.wholeTarget)
        let grown = try required(device.makeBuffer(byteCount: 4096), "The grown buffer")
        device.copy(small, to: grown, byteCount: 24)

        try drawTriangle(of: grown, into: target, color: SIMD4(1, 1, 1, 1), fixture: fixture)
        let readback = WebGPUReadback(target)
        return { expect(readback.pixels, equals: [UInt8](repeating: 255, count: 16), "Drawn from the grown buffer") }
    }

    /// A copy sees the writes before it and none after it.
    static func writesAndCopiesRunInCallOrder(_ fixture: Fixture) throws(GPUError) -> () -> Void {
        let device = fixture.device
        let copiedTarget = try fixture.requiredTarget(size: 2)
        let writtenTarget = try fixture.requiredTarget(size: 2)
        let written = try fixture.makeVertexBuffer(Fixture.wholeTarget)
        let copied = try required(device.makeBuffer(byteCount: 24), "The copied buffer")

        let collapsed = [Float](repeating: 0, count: 6)
        device.copy(written, to: copied, byteCount: 24)
        collapsed.withUnsafeBytes { device.write($0, to: written, at: 0) }

        try drawTriangle(of: copied, into: copiedTarget, color: SIMD4(1, 1, 1, 1), fixture: fixture)
        try drawTriangle(of: written, into: writtenTarget, color: SIMD4(1, 1, 1, 1), fixture: fixture)
        let readbacks = [WebGPUReadback(copiedTarget), WebGPUReadback(writtenTarget)]
        return {
            expect(readbacks[0].pixels, equals: [UInt8](repeating: 255, count: 16), "The copy of the first write")
            expect(readbacks[1].pixels, equals: [UInt8](repeating: 0, count: 16), "The second write")
        }
    }

    static func aWriteDuringAFrameRunsBeforeItsPasses(_ fixture: Fixture) throws(GPUError) -> () -> Void {
        let device = fixture.device
        let target = try fixture.requiredTarget(size: 2)
        let pipeline = try fixture.requiredColorPipeline(colorOutput: .replace)
        let buffer = try fixture.makeVertexBuffer([Float](repeating: 0, count: 6))

        try device.beginFrame()
        try device.beginPass(Fixture.pass(into: target, stencil: nil, clearColor: Fixture.transparent))

        device.setPipeline(pipeline)
        device.setVertexBuffer(buffer, offset: 0, slot: 0)
        setUniformColor(SIMD4(1, 1, 1, 1), on: device)
        device.draw(vertexCount: 3, instanceCount: 1, firstVertex: 0, firstInstance: 0)

        device.endPass()
        Fixture.wholeTarget.withUnsafeBytes { device.write($0, to: buffer, at: 0) }
        try device.endFrame()

        let readback = WebGPUReadback(target)
        return { expect(readback.pixels, equals: [UInt8](repeating: 255, count: 16), "Drawn from the later write") }
    }

    /// The second frame's uniforms are written before it is submitted, after the first frame was.
    static func consecutiveFramesKeepTheirOwnUniforms(_ fixture: Fixture) throws(GPUError) -> () -> Void {
        let first = try fixture.requiredTarget(size: 2)
        let second = try fixture.requiredTarget(size: 2)
        let buffer = try fixture.makeVertexBuffer(Fixture.wholeTarget)
        try drawTriangle(of: buffer, into: first, color: SIMD4(0, 1, 0, 1), fixture: fixture)
        try drawTriangle(of: buffer, into: second, color: SIMD4(0, 0, 1, 1), fixture: fixture)

        let readbacks = [WebGPUReadback(first), WebGPUReadback(second)]
        return {
            expect(readbacks[0].pixels, equals: Fixture.repeated([0, 255, 0, 255], count: 4), "The first frame")
            expect(readbacks[1].pixels, equals: Fixture.repeated([0, 0, 255, 255], count: 4), "The second frame")
        }
    }

    /// 300 draws, more than the 256 slots of a uniform block, each in its own column color.
    static func aFrameMayUseMoreUniformsThanOneBlockHolds(_ fixture: Fixture) throws(GPUError) -> () -> Void {
        let device = fixture.device
        let target = try fixture.requiredTarget(size: 4)
        let pipeline = try fixture.requiredColorPipeline(colorOutput: .replace)
        let buffer = try fixture.makeVertexBuffer(Fixture.wholeTarget)

        try fixture.drawFrame(into: target, clearColor: Fixture.transparent, area: nil) {
            device.setPipeline(pipeline)
            device.setVertexBuffer(buffer, offset: 0, slot: 0)
            for drawIndex in 0 ..< 300 {
                let column = drawIndex % 4
                device.setScissor(GPUPixelRectangle(x: column, y: 0, width: 1, height: 4))
                setUniformColor(SIMD4(Float(column) / 3, Float(drawIndex) / 299, 0, 1), on: device)
                device.draw(vertexCount: 3, instanceCount: 1, firstVertex: 0, firstInstance: 0)
            }
        }

        let readback = WebGPUReadback(target)
        return {
            let pixels = readback.pixels
            expect(Fixture.pixel(pixels, x: 0, y: 0, width: 4), equals: [0, 252, 0, 255], "Column 0, draw 296")
            expect(Fixture.pixel(pixels, x: 3, y: 3, width: 4), equals: [255, 255, 0, 255], "Column 3, draw 299")
        }
    }

    /// The second frame reuses the uniform slots the first filled with white, with fewer bytes and then none.
    static func uniformsAfterTheGivenBytesReadAsZero(_ fixture: Fixture) throws(GPUError) -> () -> Void {
        let device = fixture.device
        let target = try fixture.requiredTarget(size: 2)
        let pipeline = try fixture.requiredColorPipeline(colorOutput: .replace)
        let buffer = try fixture.makeVertexBuffer(Fixture.wholeTarget)

        let drawColumn = { (column: Int) in
            device.setScissor(GPUPixelRectangle(x: column, y: 0, width: 1, height: 2))
            device.draw(vertexCount: 3, instanceCount: 1, firstVertex: 0, firstInstance: 0)
        }

        try fixture.drawFrame(into: target, clearColor: Fixture.red, area: nil) {
            device.setPipeline(pipeline)
            device.setVertexBuffer(buffer, offset: 0, slot: 0)
            for column in 0 ..< 2 {
                setUniformColor(SIMD4(1, 1, 1, 1), on: device)
                drawColumn(column)
            }
        }

        let whiteReadback = WebGPUReadback(target)
        let green: [Float] = [0, 1]
        try fixture.drawFrame(into: target, clearColor: Fixture.red, area: nil) {
            device.setPipeline(pipeline)
            device.setVertexBuffer(buffer, offset: 0, slot: 0)
            green.withUnsafeBytes { device.setUniformBytes($0) }
            drawColumn(0)

            device.setUniformBytes(UnsafeRawBufferPointer(start: nil, count: 0))
            drawColumn(1)
        }

        let readbacks = [whiteReadback, WebGPUReadback(target)]
        return {
            let pixels = readbacks[1].pixels
            expect(readbacks[0].pixels, equals: [UInt8](repeating: 255, count: 16), "The first frame")
            expect(Fixture.pixel(pixels, x: 0, y: 0, width: 2), equals: [0, 255, 0, 0], "Two floats")
            expect(Fixture.pixel(pixels, x: 1, y: 0, width: 2), equals: [0, 0, 0, 0], "No bytes")
        }
    }
}
