#if canImport(Metal)
import GPUCore
import GPUCoreMetal
import Testing

/// Calls the device refuses or skips, and actions that call back into it.
extension MetalDeviceTests {
    @Test func anActionMayScheduleAnotherAction() throws {
        let fixture = try #require(Fixture())
        let device = fixture.device
        let target = try #require(fixture.makeTexture(size: 2, format: .rgba8Unorm, usage: [.sampled, .renderTarget]))
        try fixture.drawFrame(into: target, clearColor: Fixture.red, area: nil) {}

        var laterActionHasRun = false
        device.afterSubmittedFrames {
            device.afterSubmittedFrames { laterActionHasRun = true }
        }

        device.waitUntilIdle()
        #expect(laterActionHasRun)
    }

    @Test func aMultisampledTextureIsOnlyARenderTarget() throws {
        let fixture = try #require(Fixture())
        let sampled = GPUTextureDescriptor(
            width: 4,
            height: 4,
            format: .rgba8Unorm,
            isMipmapped: false,
            sampleCount: 4,
            usage: [.sampled, .renderTarget]
        )

        #expect(fixture.device.makeTexture(sampled) == nil)
    }

    @Test func attachmentsThatDontFitTheTargetAreRefused() throws {
        let fixture = try #require(Fixture())
        let device = fixture.device
        let target = try #require(fixture.makeTexture(size: 4, format: .rgba8Unorm, usage: [.sampled, .renderTarget]))
        let renderTargetOnly = try #require(fixture.makeTexture(size: 4, format: .rgba8Unorm, usage: .renderTarget))
        let sampledOnly = try #require(fixture.makeTexture(size: 4, format: .rgba8Unorm, usage: .sampled))
        let smallStencil = try #require(fixture.makeTexture(size: 2, format: .stencil8, usage: .renderTarget))

        let otherFormatDescriptor = GPUTextureDescriptor(
            width: 4,
            height: 4,
            format: .bgra8Unorm,
            isMipmapped: false,
            sampleCount: 4,
            usage: .renderTarget
        )

        let otherFormat = try #require(device.makeTexture(otherFormatDescriptor))
        let passes = [
            Fixture.pass(into: renderTargetOnly, stencil: nil, clearColor: Fixture.red),
            Fixture.pass(into: sampledOnly, stencil: nil, clearColor: Fixture.red),
            Fixture.pass(into: target, stencil: smallStencil, clearColor: Fixture.red),
            Fixture.pass(into: target, stencil: target, clearColor: Fixture.red),
            GPURenderPass(
                target: .texture(target),
                multisampledColor: otherFormat,
                stencil: nil,
                clearColor: nil,
                area: nil
            ),
        ]

        try device.beginFrame()
        for pass in passes {
            #expect(throws: GPUError.invalidUse) { try device.beginPass(pass) }
        }

        try device.endFrame()
    }

    @Test func aDrawWithoutAPipelineIsSkipped() throws {
        let fixture = try #require(Fixture())
        let target = try #require(fixture.makeTexture(size: 2, format: .rgba8Unorm, usage: [.sampled, .renderTarget]))
        try fixture.drawFrame(into: target, clearColor: Fixture.red, area: nil) {
            fixture.device.draw(vertexCount: 3, instanceCount: 1, firstVertex: 0, firstInstance: 0)
        }

        #expect(fixture.device.readPixels(of: target) == Fixture.repeated([255, 0, 0, 255], count: 4))
    }

    @Test func drawsReadingPastTheirBuffersAreSkipped() throws {
        let fixture = try #require(Fixture())
        let device = fixture.device
        let target = try #require(fixture.makeTexture(size: 2, format: .rgba8Unorm, usage: [.sampled, .renderTarget]))
        let pipeline = try #require(fixture.makeColorPipeline(colorOutput: .replace, sampleCount: 1, stencil: nil))

        let corners: [Float] = [-1, -1, 3, -1, -1, 3]
        let buffer = try #require(device.makeBuffer(byteCount: 24))
        corners.withUnsafeBytes { device.write($0, to: buffer, at: 0) }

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

        #expect(device.readPixels(of: target) == Fixture.repeated([255, 0, 0, 255], count: 4))
    }

    @Test func unalignedWritesAndCopiesAreDropped() throws {
        let fixture = try #require(Fixture())
        let device = fixture.device
        let target = try #require(fixture.makeTexture(size: 2, format: .rgba8Unorm, usage: [.sampled, .renderTarget]))
        let pipeline = try #require(fixture.makeColorPipeline(colorOutput: .replace, sampleCount: 1, stencil: nil))

        // The unaligned write would move the triangle's corners, and the unaligned copy would fill `copied`.
        let corners: [Float] = [-1, -1, 3, -1, -1, 3]
        let buffer = try #require(device.makeBuffer(byteCount: 24))
        corners.withUnsafeBytes { device.write($0, to: buffer, at: 0) }
        corners.withUnsafeBytes { device.write(UnsafeRawBufferPointer(rebasing: $0[0 ..< 6]), to: buffer, at: 2) }

        let zeros = [UInt8](repeating: 0, count: 24)
        let copied = try #require(device.makeBuffer(byteCount: 24))
        zeros.withUnsafeBytes { device.write($0, to: copied, at: 0) }
        device.copy(buffer, to: copied, byteCount: 22)

        for (vertexBuffer, expectedPixel) in [(buffer, [UInt8](repeating: 255, count: 4)), (copied, [0, 0, 0, 0])] {
            try fixture.drawFrame(into: target, clearColor: Fixture.transparent, area: nil) {
                device.setPipeline(pipeline)
                device.setVertexBuffer(vertexBuffer, offset: 0, slot: 0)
                setUniformColor(SIMD4(1, 1, 1, 1), on: device)
                device.draw(vertexCount: 3, instanceCount: 1, firstVertex: 0, firstInstance: 0)
            }

            #expect(device.readPixels(of: target) == Fixture.repeated(expectedPixel, count: 4))
        }
    }
}
#endif
