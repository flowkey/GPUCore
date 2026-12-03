#if canImport(Metal)
import GPUCore
import Metal

/// A copy of staged bytes to a buffer, or to whole rows of a texture.
struct MetalStagedCopy {
    var chunk: any MTLBuffer
    var sourceOffset: Int
    var destination: MetalUploadDestination
    var destinationOffset: Int
    var byteCount: Int

    func encode(in encoder: any MTLBlitCommandEncoder) {
        switch destination {
        case .buffer(let buffer):
            encoder.copy(
                from: chunk,
                sourceOffset: sourceOffset,
                to: buffer.buffer,
                destinationOffset: destinationOffset,
                size: byteCount
            )

        case .texture(let texture):
            encodeRows(of: texture, in: encoder)
        }
    }

    /// The rows were staged tightly packed, so the byte offset and count are whole rows.
    private func encodeRows(of texture: MetalTexture, in encoder: any MTLBlitCommandEncoder) {
        let packedBytesPerRow = texture.width * texture.format.bytesPerPixel
        let firstRow = destinationOffset / packedBytesPerRow
        let rowCount = byteCount / packedBytesPerRow

        encoder.copy(
            from: chunk,
            sourceOffset: sourceOffset,
            sourceBytesPerRow: packedBytesPerRow,
            sourceBytesPerImage: byteCount,
            sourceSize: MTLSize(width: texture.width, height: rowCount, depth: 1),
            to: texture.texture,
            destinationSlice: 0,
            destinationLevel: 0,
            destinationOrigin: MTLOrigin(x: 0, y: firstRow, z: 0)
        )
    }
}
#endif
