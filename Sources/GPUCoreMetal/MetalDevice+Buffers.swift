#if canImport(Metal)
import GPUCore
import Metal

/// Buffers, and the command buffer that carries every transfer.
extension MetalDevice {
    public func makeBuffer(byteCount: Int) -> MetalBuffer? {
        guard byteCount > 0, let buffer = device.makeBuffer(length: byteCount, options: .storageModePrivate) else {
            return nil
        }

        return MetalBuffer(buffer)
    }

    /// Drops a write whose offset or byte count isn't a multiple of 4, as the contract allows.
    public func write(_ bytes: UnsafeRawBufferPointer, to buffer: MetalBuffer, at byteOffset: Int) {
        let (writeEnd, overflowed) = byteOffset.addingReportingOverflow(bytes.count)
        let isAligned = byteOffset % 4 == 0 && bytes.count % 4 == 0
        if byteOffset < 0 || overflowed || writeEnd > buffer.byteCount || !isAligned {
            return
        }

        _ = uploads.write(
            .buffer(buffer),
            byteOffset: byteOffset,
            bytes: bytes,
            makeChunk: { makeStagingChunk(byteCount: $0) }
        )
    }

    /// A shared buffer the CPU writes staged bytes into.
    func makeStagingChunk(byteCount: Int) -> UploadQueue<any MTLBuffer, MetalUploadDestination>.MappedChunk? {
        guard let chunk = device.makeBuffer(length: byteCount, options: .storageModeShared) else {
            return nil
        }

        return UploadQueue.MappedChunk(chunk: chunk, bytes: chunk.contents(), capacity: chunk.length)
    }

    /// Drops a copy whose byte count isn't a multiple of 4, which Metal's buffer copies need.
    public func copy(_ source: MetalBuffer, to destination: MetalBuffer, byteCount: Int) {
        let fitsBoth = byteCount <= source.byteCount && byteCount <= destination.byteCount
        guard byteCount > 0, byteCount % 4 == 0, fitsBoth else {
            return
        }

        uploads.copy(.buffer(source), to: .buffer(destination), byteCount: byteCount)
    }

    /// Runs `encode` in a blit encoder of its own in the transfer command buffer, after the pending uploads.
    func withTransferEncoder(_ encode: (any MTLBlitCommandEncoder) -> Void) {
        encodeUploads()
        guard let encoder = makeTransferEncoder() else {
            return
        }

        encode(encoder)
        encoder.endEncoding()
    }

    private func makeTransferEncoder() -> (any MTLBlitCommandEncoder)? {
        if transferCommandBuffer == nil {
            transferCommandBuffer = queue.makeCommandBuffer()
        }

        return transferCommandBuffer?.makeBlitCommandEncoder()
    }

    /// Encodes the pending buffer uploads and commits the transfers, and returns their command buffer.
    @discardableResult
    func commitTransfers() -> (any MTLCommandBuffer)? {
        encodeUploads()
        let commandBuffer = transferCommandBuffer
        commandBuffer?.commit()
        transferCommandBuffer = nil
        return commandBuffer
    }

    /// A barrier ends the blit encoder, so the transfers after it start once those before it have finished.
    ///
    /// The uploads stay pending when there is no encoder to encode them in.
    private func encodeUploads() {
        guard uploads.hasPendingOperations, let firstEncoder = makeTransferEncoder() else {
            return
        }

        var encoder: (any MTLBlitCommandEncoder)? = firstEncoder
        uploads.flush(frameSerial: submittedSerial &+ 1) { operation in
            switch operation {
            case .copyFromStaging(let chunk, let sourceOffset, let destination, let destinationOffset, let byteCount):
                let stagedCopy = MetalStagedCopy(
                    chunk: chunk,
                    sourceOffset: sourceOffset,
                    destination: destination,
                    destinationOffset: destinationOffset,
                    byteCount: byteCount
                )

                if let encoder {
                    stagedCopy.encode(in: encoder)
                }

            case .copyBuffer(.buffer(let source), .buffer(let destination), let byteCount):
                encoder?.copy(
                    from: source.buffer,
                    sourceOffset: 0,
                    to: destination.buffer,
                    destinationOffset: 0,
                    size: byteCount
                )

            case .copyBuffer:
                break

            case .barrier:
                encoder?.endEncoding()
                encoder = makeTransferEncoder()
            }
        }

        encoder?.endEncoding()
    }
}
#endif
