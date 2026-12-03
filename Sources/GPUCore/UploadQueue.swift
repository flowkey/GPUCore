/// The buffer uploads of a backend between two frames.
///
/// Bytes are copied into host-visible staging chunks, and the operations that move them, and grown buffers' old
/// contents, into device-local buffers are kept in call order. At the start of a frame the backend encodes `flush`'s
/// operations before the passes.
///
/// A `barrier` separates an operation from an earlier pending one of the batch that it depends on: a read after a
/// write, a write after a write, or a write after a read of overlapping bytes of one buffer. The backend encodes it as
/// a transfer barrier. A chunk is reused only once the frame that consumed it has finished (`reclaim`).
public struct UploadQueue<Chunk, Buffer: Hashable> {
    /// The smallest staging chunk. A larger write gets a chunk of its own, released once its frame has finished.
    public static var standardChunkBytes: Int { 1 << 20 }
    /// Free standard chunks kept for reuse. Any beyond are released.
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

    /// A staging chunk the backend made, and its mapped bytes.
    public struct MadeChunk {
        public var chunk: Chunk
        public var bytes: UnsafeMutableRawPointer
        public var capacity: Int

        public init(chunk: Chunk, bytes: UnsafeMutableRawPointer, capacity: Int) {
            self.chunk = chunk
            self.bytes = bytes
            self.capacity = capacity
        }
    }

    struct StagingChunk {
        var chunk: Chunk
        var bytes: UnsafeMutableRawPointer
        var capacity: Int
        /// Made for one write larger than `standardChunkBytes`, and released instead of reused.
        var isDedicated: Bool
        var usedBytes: Int
        /// The serial of the frame that consumes the chunk's bytes. Nil while it is free or still being filled.
        var consumingSerial: UInt64?
        var isFilling: Bool
    }

    /// The last pending operation when it is a staging copy, which a contiguous write to its chunk and buffer extends.
    struct StagingTail {
        var chunkIndex: Int
        var sourceOffset: Int
        var destination: Buffer
        var destinationOffset: Int
        var byteCount: Int
    }

    var chunks: [StagingChunk] = []
    var stagingTail: StagingTail?
    var pending: [Operation] = []
    /// Per buffer, the disjoint byte ranges that pending operations since the last barrier write.
    var writtenSinceBarrier: [Buffer: [Range<Int>]] = [:]
    /// Per buffer, the disjoint byte ranges that pending buffer copies since the last barrier read.
    var readSinceBarrier: [Buffer: [Range<Int>]] = [:]

    public init() {}

    public var hasPendingOperations: Bool { !pending.isEmpty }
    public var chunkCount: Int { chunks.count }
    public var chunkBytes: Int { chunks.reduce(0) { $0 + $1.capacity } }

    /// Copies `bytes` into staging and records their copy to `byteOffset` of `buffer`.
    ///
    /// `makeChunk` makes a staging chunk of at least the given size. Returns false when it fails or makes one too
    /// small, and the write is then dropped.
    public mutating func write(
        _ buffer: Buffer,
        byteOffset: Int,
        bytes: UnsafeRawBufferPointer,
        makeChunk: (_ byteCount: Int) -> MadeChunk?
    ) -> Bool {
        let byteCount = bytes.count
        guard byteCount > 0, let sourceBase = bytes.baseAddress else {
            return true
        }

        guard let chunkIndex = fillingChunk(for: byteCount, makeChunk: makeChunk) else {
            return false
        }

        let sourceOffset = chunks[chunkIndex].usedBytes
        (chunks[chunkIndex].bytes + sourceOffset).copyMemory(from: sourceBase, byteCount: byteCount)
        chunks[chunkIndex].usedBytes = Self.alignedUp(sourceOffset + byteCount)

        let writeRange = byteOffset ..< byteOffset + byteCount
        separateFromEarlierTransfers(reading: [], writing: (buffer, writeRange))
        Self.record(buffer, writeRange, in: &writtenSinceBarrier)
        appendStagingCopy(
            StagingTail(
                chunkIndex: chunkIndex,
                sourceOffset: sourceOffset,
                destination: buffer,
                destinationOffset: byteOffset,
                byteCount: byteCount
            )
        )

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
        pending.append(.copyBuffer(source: source, destination: destination, byteCount: byteCount))
        stagingTail = nil
    }

    /// Hands every pending operation to `encode` in order, and marks the chunks they read as consumed by `serial`.
    public mutating func flush(frameSerial serial: UInt64, _ encode: (Operation) -> Void) {
        for operation in pending {
            encode(operation)
        }

        pending.removeAll(keepingCapacity: true)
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
        var freeStandardCount = chunks.count(where: { $0.consumingSerial == nil && !$0.isFilling })
        var keptCount = 0
        for chunkIndex in chunks.indices {
            var staging = chunks[chunkIndex]
            if let serial = staging.consumingSerial, serial <= finishedSerial {
                staging.consumingSerial = nil
                staging.usedBytes = 0
                if staging.isDedicated || freeStandardCount >= Self.keptFreeChunkCount {
                    release(staging.chunk)
                    continue
                }

                freeStandardCount += 1
            }

            chunks[keptCount] = staging
            keptCount += 1
        }

        chunks.removeLast(chunks.count - keptCount)
    }

    /// Releases every chunk and drops the pending operations, for a backend whose device is idle.
    public mutating func releaseAll(_ release: (Chunk) -> Void) {
        for staging in chunks {
            release(staging.chunk)
        }

        chunks.removeAll()
        pending.removeAll()
        writtenSinceBarrier.removeAll()
        readSinceBarrier.removeAll()
        stagingTail = nil
    }
}
