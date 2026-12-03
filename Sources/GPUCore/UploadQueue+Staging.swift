extension UploadQueue {
    struct StagingChunk {
        var chunk: Chunk
        var bytes: UnsafeMutableRawPointer
        var capacity: Int
        var usedByteCount: Int

        /// Made for one write larger than `standardChunkByteCount`, and released instead of reused.
        var isDedicated: Bool
        var isFilling: Bool
        /// The serial of the frame that consumes the chunk's bytes. Nil while it is free or still being filled.
        var consumingSerial: UInt64?
    }

    /// A copy from a staging chunk to a buffer.
    struct StagingCopy {
        var chunkIndex: Int
        var sourceOffset: Int
        var destination: Buffer
        var destinationOffset: Int
        var byteCount: Int
    }

    /// Staging offsets stay multiples of 4, which Metal's and Vulkan's buffer copies accept.
    static func alignedUp(_ byteCount: Int) -> Int { (byteCount + 3) & ~3 }

    /// Appends a staging copy, or extends the last one when `copy` continues it in both chunk and buffer.
    mutating func appendStagingCopy(_ copy: StagingCopy) {
        let chunk = chunks[copy.chunkIndex].chunk
        if
            let tail = stagingTail,
            tail.chunkIndex == copy.chunkIndex,
            tail.destination == copy.destination,
            tail.sourceOffset + tail.byteCount == copy.sourceOffset,
            tail.destinationOffset + tail.byteCount == copy.destinationOffset
        {
            let byteCount = tail.byteCount + copy.byteCount
            stagingTail?.byteCount = byteCount
            pendingOperations[pendingOperations.count - 1] = .copyFromStaging(
                chunk: chunk,
                sourceOffset: tail.sourceOffset,
                destination: tail.destination,
                destinationOffset: tail.destinationOffset,
                byteCount: byteCount
            )

            return
        }

        let operation = Operation.copyFromStaging(
            chunk: chunk,
            sourceOffset: copy.sourceOffset,
            destination: copy.destination,
            destinationOffset: copy.destinationOffset,
            byteCount: copy.byteCount
        )

        pendingOperations.append(operation)
        stagingTail = copy
    }

    /// The index of a chunk being filled with room for `byteCount` bytes.
    ///
    /// It is the first of these that fits:
    /// - the chunk being filled
    /// - a free standard chunk
    /// - a new chunk, dedicated when `byteCount` exceeds the standard size
    ///
    /// Nil when `makeChunk` fails or makes a chunk smaller than asked for.
    mutating func fillingChunk(for byteCount: Int, makeChunk: (_ byteCount: Int) -> MappedChunk?) -> Int? {
        let fillingIndex = chunks.firstIndex { $0.isFilling && $0.capacity - $0.usedByteCount >= byteCount }
        if let fillingIndex {
            return fillingIndex
        }

        let isDedicated = byteCount > Self.standardChunkByteCount
        let freeIndex = chunks.firstIndex { !$0.isFilling && $0.consumingSerial == nil }
        if !isDedicated, let freeIndex {
            chunks[freeIndex].isFilling = true
            chunks[freeIndex].usedByteCount = 0
            return freeIndex
        }

        let mappedChunk = makeChunk(max(byteCount, Self.standardChunkByteCount))
        guard let mappedChunk, mappedChunk.capacity >= byteCount else {
            return nil
        }

        let stagingChunk = StagingChunk(
            chunk: mappedChunk.chunk,
            bytes: mappedChunk.bytes,
            capacity: mappedChunk.capacity,
            usedByteCount: 0,
            isDedicated: isDedicated,
            isFilling: true,
            consumingSerial: nil
        )

        chunks.append(stagingChunk)
        return chunks.count - 1
    }

    /// Appends a barrier when an operation depends on an earlier pending one.
    ///
    /// It does when a range in `reading` overlaps a range written by a pending operation since the last barrier, or
    /// when `writing` overlaps a range read or written since then, on the same buffer.
    mutating func separateFromEarlierTransfers(
        reading: [(buffer: Buffer, range: Range<Int>)],
        writing: (buffer: Buffer, range: Range<Int>)
    ) {
        let readsAfterWrite = reading.contains { Self.overlaps($0.range, of: $0.buffer, in: writtenSinceBarrier) }
        let writesAfterWrite = Self.overlaps(writing.range, of: writing.buffer, in: writtenSinceBarrier)
        let writesAfterRead = Self.overlaps(writing.range, of: writing.buffer, in: readSinceBarrier)
        if !readsAfterWrite && !writesAfterWrite && !writesAfterRead {
            return
        }

        pendingOperations.append(.barrier)
        writtenSinceBarrier.removeAll(keepingCapacity: true)
        readSinceBarrier.removeAll(keepingCapacity: true)
        stagingTail = nil
    }

    static func overlaps(_ range: Range<Int>, of buffer: Buffer, in ranges: [Buffer: [Range<Int>]]) -> Bool {
        ranges[buffer]?.contains { $0.overlaps(range) } ?? false
    }

    /// Adds `range` to `buffer`'s ranges, merged with those it touches, so sequential transfers stay one range.
    static func record(_ buffer: Buffer, _ range: Range<Int>, in ranges: inout [Buffer: [Range<Int>]]) {
        let bufferRanges = ranges[buffer] ?? []
        let touching = bufferRanges.filter { $0.upperBound >= range.lowerBound && range.upperBound >= $0.lowerBound }
        let separate = bufferRanges.filter { $0.upperBound < range.lowerBound || range.upperBound < $0.lowerBound }

        let lowerBound = touching.reduce(range.lowerBound) { min($0, $1.lowerBound) }
        let upperBound = touching.reduce(range.upperBound) { max($0, $1.upperBound) }
        ranges[buffer] = separate + [lowerBound ..< upperBound]
    }
}
