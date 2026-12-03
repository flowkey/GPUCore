/// The buffer uploads of a backend between two frames.
///
/// Bytes are copied into host-visible staging chunks. The operations that move them into device-local buffers are
/// kept in call order, together with the copies that carry a grown buffer's old contents over. At the start of a
/// frame the backend encodes the operations `flush` hands it, before the passes.
///
/// A `barrier` separates an operation from an earlier pending one of the batch that it depends on. The dependencies
/// are these, on overlapping bytes of one buffer:
/// - a read after a write
/// - a write after a write
/// - a write after a read
///
/// The backend encodes a barrier as a transfer barrier. A chunk is reused only once `reclaim` reports that the frame
/// that consumed it has finished.
public struct UploadQueue<Chunk, Buffer: Hashable> {
    /// The byte count of a standard staging chunk, the smallest there is.
    ///
    /// A larger write gets a chunk of its own, released once its frame has finished.
    public static var standardChunkByteCount: Int { 1 << 20 }
    /// Free standard chunks kept for reuse. Any beyond these are released.
    public static var keptFreeChunkCount: Int { 2 }

    public enum Operation {
        /// Copies `byteCount` bytes at `sourceOffset` of a staging chunk to `destinationOffset` of `destination`.
        case copyFromStaging(
            chunk: Chunk,
            sourceOffset: Int,
            destination: Buffer,
            destinationOffset: Int,
            byteCount: Int
        )

        /// Copies the first `byteCount` bytes of `source` to the start of `destination`.
        case copyBuffer(source: Buffer, destination: Buffer, byteCount: Int)
        /// Every operation before this one must finish its transfer before any after it starts.
        case barrier
    }

    /// A staging chunk and the host address its bytes are mapped at.
    public struct MappedChunk {
        public var chunk: Chunk
        public var bytes: UnsafeMutableRawPointer
        public var capacity: Int

        public init(chunk: Chunk, bytes: UnsafeMutableRawPointer, capacity: Int) {
            self.chunk = chunk
            self.bytes = bytes
            self.capacity = capacity
        }
    }

    var chunks: [StagingChunk] = []
    /// The last pending operation when it is a staging copy, which a contiguous write extends.
    var stagingTail: StagingCopy?
    var pendingOperations: [Operation] = []

    /// Per buffer, the disjoint byte ranges that pending operations since the last barrier write.
    var writtenSinceBarrier: [Buffer: [Range<Int>]] = [:]
    /// Per buffer, the disjoint byte ranges that pending buffer copies since the last barrier read.
    var readSinceBarrier: [Buffer: [Range<Int>]] = [:]

    public init() {}

    public var hasPendingOperations: Bool { !pendingOperations.isEmpty }
    public var chunkCount: Int { chunks.count }
    public var chunkByteCount: Int { chunks.reduce(0) { $0 + $1.capacity } }

    /// Copies `bytes` into staging and records their copy to `byteOffset` of `buffer`.
    ///
    /// `makeChunk` makes a staging chunk of at least the given size. Returns false when it fails or makes one too
    /// small, and the write is then dropped.
    public mutating func write(
        _ buffer: Buffer,
        byteOffset: Int,
        bytes: UnsafeRawBufferPointer,
        makeChunk: (_ byteCount: Int) -> MappedChunk?
    ) -> Bool {
        let byteCount = bytes.count
        guard byteCount > 0, let sourceBase = bytes.baseAddress else {
            return true
        }

        let (writeEnd, overflowed) = byteOffset.addingReportingOverflow(byteCount)
        if byteOffset < 0 || overflowed {
            return false
        }

        guard let chunkIndex = fillingChunk(for: byteCount, makeChunk: makeChunk) else {
            return false
        }

        let sourceOffset = chunks[chunkIndex].usedByteCount
        (chunks[chunkIndex].bytes + sourceOffset).copyMemory(from: sourceBase, byteCount: byteCount)
        chunks[chunkIndex].usedByteCount = Self.alignedUp(sourceOffset + byteCount)

        let writeRange = byteOffset ..< writeEnd
        separateFromEarlierTransfers(reading: [], writing: (buffer, writeRange))
        Self.record(buffer, writeRange, in: &writtenSinceBarrier)

        let copy = StagingCopy(
            chunkIndex: chunkIndex,
            sourceOffset: sourceOffset,
            destination: buffer,
            destinationOffset: byteOffset,
            byteCount: byteCount
        )

        appendStagingCopy(copy)
        return true
    }

    /// Records a copy of the first `byteCount` bytes of `source` to the start of `destination`, as when a buffer grows.
    public mutating func copy(_ source: Buffer, to destination: Buffer, byteCount: Int) {
        if byteCount <= 0 {
            return
        }

        let range = 0 ..< byteCount
        separateFromEarlierTransfers(reading: [(source, range)], writing: (destination, range))
        Self.record(source, range, in: &readSinceBarrier)
        Self.record(destination, range, in: &writtenSinceBarrier)

        pendingOperations.append(.copyBuffer(source: source, destination: destination, byteCount: byteCount))
        stagingTail = nil
    }

    /// Hands every pending operation to `encode` in order, and marks the chunks they read as consumed by `serial`.
    public mutating func flush(frameSerial serial: UInt64, _ encode: (Operation) -> Void) {
        for operation in pendingOperations {
            encode(operation)
        }

        pendingOperations.removeAll(keepingCapacity: true)
        writtenSinceBarrier.removeAll(keepingCapacity: true)
        readSinceBarrier.removeAll(keepingCapacity: true)
        stagingTail = nil

        for chunkIndex in chunks.indices where chunks[chunkIndex].isFilling {
            chunks[chunkIndex].isFilling = false
            chunks[chunkIndex].consumingSerial = serial
        }
    }

    /// Frees the chunks of every frame up to `finishedSerial`.
    ///
    /// Standard chunks become reusable, up to `keptFreeChunkCount` of them. Dedicated and surplus ones go to `release`.
    public mutating func reclaim(finishedSerial: UInt64, release: (Chunk) -> Void) {
        var freeStandardChunkCount = chunks.count(where: { $0.consumingSerial == nil && !$0.isFilling })
        var keptCount = 0
        for chunkIndex in chunks.indices {
            var stagingChunk = chunks[chunkIndex]
            if let serial = stagingChunk.consumingSerial, serial <= finishedSerial {
                stagingChunk.consumingSerial = nil
                stagingChunk.usedByteCount = 0
                if stagingChunk.isDedicated || freeStandardChunkCount >= Self.keptFreeChunkCount {
                    release(stagingChunk.chunk)
                    continue
                }

                freeStandardChunkCount += 1
            }

            chunks[keptCount] = stagingChunk
            keptCount += 1
        }

        chunks.removeLast(chunks.count - keptCount)
    }

    /// Releases every chunk and drops the pending operations, for a backend whose device is idle.
    public mutating func releaseAll(_ release: (Chunk) -> Void) {
        for stagingChunk in chunks {
            release(stagingChunk.chunk)
        }

        chunks.removeAll()
        pendingOperations.removeAll()
        writtenSinceBarrier.removeAll()
        readSinceBarrier.removeAll()
        stagingTail = nil
    }
}
