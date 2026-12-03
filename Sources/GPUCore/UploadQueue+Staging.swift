extension UploadQueue {
    /// Staging offsets stay multiples of 4, which Metal's and Vulkan's buffer copies accept.
    static func alignedUp(_ byteCount: Int) -> Int { (byteCount + 3) & ~3 }

    /// Appends a staging copy, or extends the last one when `copy` continues it in both chunk and buffer.
    mutating func appendStagingCopy(_ copy: StagingTail) {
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
            pending[pending.count - 1] = .copyFromStaging(
                chunk: chunk,
                sourceOffset: tail.sourceOffset,
                destination: tail.destination,
                destinationOffset: tail.destinationOffset,
                byteCount: byteCount
            )

            return
        }

        pending.append(
            .copyFromStaging(
                chunk: chunk,
                sourceOffset: copy.sourceOffset,
                destination: copy.destination,
                destinationOffset: copy.destinationOffset,
                byteCount: copy.byteCount
            )
        )

        stagingTail = copy
    }

    /// The index of a chunk being filled with room for `byteCount` bytes.
    ///
    /// That is the filling one, a free standard one, or a new one, dedicated when `byteCount` exceeds the standard
    /// size. Nil when `makeChunk` fails or makes a chunk smaller than asked for.
    mutating func fillingChunk(for byteCount: Int, makeChunk: (_ byteCount: Int) -> MadeChunk?) -> Int? {
        if let filling = chunks.firstIndex(where: { $0.isFilling && $0.capacity - $0.usedBytes >= byteCount }) {
            return filling
        }

        let isDedicated = byteCount > Self.standardChunkBytes
        let free = chunks.firstIndex { !$0.isFilling && $0.consumingSerial == nil }
        if !isDedicated, let free {
            chunks[free].isFilling = true
            chunks[free].usedBytes = 0
            return free
        }

        guard let made = makeChunk(max(byteCount, Self.standardChunkBytes)), made.capacity >= byteCount else {
            return nil
        }

        let staging = StagingChunk(
            chunk: made.chunk,
            bytes: made.bytes,
            capacity: made.capacity,
            isDedicated: isDedicated,
            usedBytes: 0,
            consumingSerial: nil,
            isFilling: true
        )

        chunks.append(staging)
        return chunks.count - 1
    }

    /// Appends a barrier when an operation depends on an earlier pending one.
    ///
    /// That is when a range in `reading` overlaps one a pending operation since the last barrier writes on the same
    /// buffer, or `writing` overlaps one it reads or writes.
    mutating func separateFromEarlierTransfers(
        reading: [(buffer: Buffer, range: Range<Int>)],
        writing: (buffer: Buffer, range: Range<Int>)
    ) {
        let readsAfterWrite = reading.contains { Self.overlaps(writtenSinceBarrier, $0.buffer, $0.range) }
        let writesAfterWrite = Self.overlaps(writtenSinceBarrier, writing.buffer, writing.range)
        let writesAfterRead = Self.overlaps(readSinceBarrier, writing.buffer, writing.range)
        if !readsAfterWrite && !writesAfterWrite && !writesAfterRead {
            return
        }

        pending.append(.barrier)
        writtenSinceBarrier.removeAll(keepingCapacity: true)
        readSinceBarrier.removeAll(keepingCapacity: true)
        stagingTail = nil
    }

    static func overlaps(_ ranges: [Buffer: [Range<Int>]], _ buffer: Buffer, _ range: Range<Int>) -> Bool {
        ranges[buffer]?.contains { $0.overlaps(range) } ?? false
    }

    /// Adds `range` to `buffer`'s ranges, merged with those it touches, so sequential transfers stay one range.
    static func record(_ buffer: Buffer, _ range: Range<Int>, in ranges: inout [Buffer: [Range<Int>]]) {
        let existing = ranges[buffer] ?? []
        let touching = existing.filter { $0.upperBound >= range.lowerBound && range.upperBound >= $0.lowerBound }
        let separate = existing.filter { $0.upperBound < range.lowerBound || range.upperBound < $0.lowerBound }
        let lowerBound = touching.reduce(range.lowerBound) { min($0, $1.lowerBound) }
        let upperBound = touching.reduce(range.upperBound) { max($0, $1.upperBound) }
        ranges[buffer] = separate + [lowerBound ..< upperBound]
    }
}
