import GPUCore
import GPUCoreWebGPU

/// Draws, writes and copies the device skips, because WebGPU would invalidate the whole pass or frame.
extension WebGPUDeviceTests {
    static let skippedDrawTests = [
        WebGPUDeviceTest(name: "aDrawWithoutAPipelineIsSkipped", record: aDrawWithoutAPipelineIsSkipped),
        WebGPUDeviceTest(
            name: "drawsReadingPastTheirBuffersAreSkipped",
            record: drawsReadingPastTheirBuffersAreSkipped
        ),
        WebGPUDeviceTest(name: "unalignedWritesAndCopiesAreDropped", record: unalignedWritesAndCopiesAreDropped),
    ]

    static func aDrawWithoutAPipelineIsSkipped(_ fixture: Fixture) throws(GPUError) -> () -> Void {
        let target = try fixture.requiredTarget(size: 2)
        try fixture.drawFrame(into: target, clearColor: Fixture.red, area: nil) {
            fixture.device.draw(vertexCount: 3, instanceCount: 1, firstVertex: 0, firstInstance: 0)
        }

        let readback = WebGPUReadback(target)
        return { expect(readback.pixels, equals: Fixture.repeated([255, 0, 0, 255], count: 4), "The undrawn target") }
    }

    static func drawsReadingPastTheirBuffersAreSkipped(_ fixture: Fixture) throws(GPUError) -> () -> Void {
        let device = fixture.device
        let target = try fixture.requiredTarget(size: 2)
        let pipeline = try fixture.requiredColorPipeline(colorOutput: .replace)
        let buffer = try fixture.makeVertexBuffer(Fixture.wholeTarget)

        // Each draw would cover the target in white if it weren't skipped.
        try fixture.drawFrame(into: target, clearColor: Fixture.red, area: nil) {
            device.setPipeline(pipeline)
            setUniformColor(SIMD4(1, 1, 1, 1), on: device)
            device.draw(vertexCount: 3, instanceCount: 1, firstVertex: 0, firstInstance: 0)

            device.setVertexBuffer(buffer, offset: 8, slot: 0)
            device.draw(vertexCount: 3, instanceCount: 1, firstVertex: 0, firstInstance: 0)

            device.setVertexBuffer(buffer, offset: 0, slot: 0)
            device.draw(vertexCount: 3, instanceCount: 1, firstVertex: 1, firstInstance: 0)
            device.draw(vertexCount: 3, instanceCount: 1, firstVertex: Int.max, firstInstance: 0)
            device.draw(vertexCount: 0, instanceCount: 1, firstVertex: 0, firstInstance: 0)
        }

        let readback = WebGPUReadback(target)
        return { expect(readback.pixels, equals: Fixture.repeated([255, 0, 0, 255], count: 4), "The undrawn target") }
    }

    static func unalignedWritesAndCopiesAreDropped(_ fixture: Fixture) throws(GPUError) -> () -> Void {
        let device = fixture.device
        let drawnTarget = try fixture.requiredTarget(size: 2)
        let copiedTarget = try fixture.requiredTarget(size: 2)

        // The unaligned write would move the triangle's corners, and the unaligned copy would fill `copied`.
        let buffer = try fixture.makeVertexBuffer(Fixture.wholeTarget)
        Fixture.wholeTarget.withUnsafeBytes {
            device.write(UnsafeRawBufferPointer(rebasing: $0[0 ..< 6]), to: buffer, at: 2)
        }

        let copied = try fixture.makeVertexBuffer([Float](repeating: 0, count: 6))
        device.copy(buffer, to: copied, byteCount: 22)

        try drawTriangle(of: buffer, into: drawnTarget, color: SIMD4(1, 1, 1, 1), fixture: fixture)
        try drawTriangle(of: copied, into: copiedTarget, color: SIMD4(1, 1, 1, 1), fixture: fixture)
        let readbacks = [WebGPUReadback(drawnTarget), WebGPUReadback(copiedTarget)]
        return {
            expect(readbacks[0].pixels, equals: [UInt8](repeating: 255, count: 16), "Drawn from the written buffer")
            expect(readbacks[1].pixels, equals: [UInt8](repeating: 0, count: 16), "Drawn from the copied buffer")
        }
    }
}
