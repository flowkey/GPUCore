#if canImport(Metal)
import GPUCore
import Metal

/// Reading textures back, for tests.
extension MetalDevice {
    public func readPixels(of texture: MetalTexture) -> [UInt8]? {
        let (bytesPerRow, rowOverflowed) = texture.width.multipliedReportingOverflow(by: texture.format.bytesPerPixel)
        let (byteCount, imageOverflowed) = bytesPerRow.multipliedReportingOverflow(by: texture.height)
        if rowOverflowed || imageOverflowed || !texture.isSampled {
            return nil
        }

        guard let buffer = device.makeBuffer(length: byteCount, options: .storageModeShared) else {
            return nil
        }

        let sourceTexture = texture.texture
        withTransferEncoder { encoder in
            encoder.copy(
                from: sourceTexture,
                sourceSlice: 0,
                sourceLevel: 0,
                sourceOrigin: MTLOrigin(),
                sourceSize: MTLSize(width: sourceTexture.width, height: sourceTexture.height, depth: 1),
                to: buffer,
                destinationOffset: 0,
                destinationBytesPerRow: bytesPerRow,
                destinationBytesPerImage: byteCount
            )
        }

        let commandBuffer = commitTransfers()
        commandBuffer?.waitUntilCompleted()
        isDeviceLost = isDeviceLost || commandBuffer.map(commandBufferHasFailed) == true
        waitUntilIdle()
        guard commandBuffer?.status == .completed else {
            return nil
        }

        let bytes = UnsafeRawBufferPointer(start: buffer.contents(), count: byteCount)
        return texture.format.rgbaPixels(bytes)
    }
}
#endif
