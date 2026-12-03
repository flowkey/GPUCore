import GPUCore
import Testing

/// The native backends' upload ordering, barrier markers and staging reuse, against fake chunks in heap memory.
@Suite struct UploadQueueTests {
    typealias Queue = UploadQueue<Int, String>

    /// Staging chunks numbered in creation order, each backed by heap memory the test frees at the end.
    final class FakeStaging {
        var memory: [UnsafeMutableRawPointer] = []
        var releasedChunks: [Int] = []

        /// Bytes added to every chunk beyond the size asked for, as a backend rounding up to its granularity does.
        var extraCapacity = 0

        func makeChunk(_ byteCount: Int) -> Queue.MappedChunk? {
            let capacity = byteCount + extraCapacity
            let bytes = UnsafeMutableRawPointer.allocate(byteCount: capacity, alignment: 16)
            memory.append(bytes)
            return Queue.MappedChunk(chunk: memory.count - 1, bytes: bytes, capacity: capacity)
        }

        deinit {
            for bytes in memory {
                bytes.deallocate()
            }
        }
    }

    /// A readable form of an operation.
    ///
    /// - "s<chunk>@<source>-><buffer>@<offset>+<count>" for a staging copy
    /// - "c<source>-><destination>+<count>" for a buffer copy
    /// - "|" for a barrier
    static func describe(_ operation: Queue.Operation) -> String {
        switch operation {
        case .copyFromStaging(let chunk, let sourceOffset, let destination, let destinationOffset, let byteCount):
            "s\(chunk)@\(sourceOffset)->\(destination)@\(destinationOffset)+\(byteCount)"

        case .copyBuffer(let source, let destination, let byteCount): "c\(source)->\(destination)+\(byteCount)"
        case .barrier: "|"
        }
    }

    static func write(_ queue: inout Queue, _ staging: FakeStaging, _ buffer: String, at offset: Int, count: Int) {
        let bytes = [UInt8](repeating: UInt8(truncatingIfNeeded: offset), count: count)
        let written = bytes.withUnsafeBytes {
            queue.write(buffer, byteOffset: offset, bytes: $0, makeChunk: staging.makeChunk)
        }

        #expect(written)
    }

    static func flush(_ queue: inout Queue, serial: UInt64) -> [String] {
        var described: [String] = []
        queue.flush(frameSerial: serial) { described.append(describe($0)) }
        return described
    }

    @Test func operationsKeepCallOrderAndContiguousWritesMerge() {
        let staging = FakeStaging()
        var queue = Queue()

        Self.write(&queue, staging, "a", at: 0, count: 64)
        // Continues the last copy, so the two merge.
        Self.write(&queue, staging, "a", at: 64, count: 32)
        Self.write(&queue, staging, "b", at: 0, count: 16)
        // Reads b's pending write, so a barrier comes first.
        queue.copy("b", to: "c", byteCount: 128)

        #expect(Self.flush(&queue, serial: 1) == ["s0@0->a@0+96", "s0@96->b@0+16", "|", "cb->c+128"])
        #expect(!queue.hasPendingOperations)
        #expect(Self.flush(&queue, serial: 2).isEmpty)
    }

    @Test func overlappingWritesToOneBufferAreSeparated() {
        let staging = FakeStaging()
        var queue = Queue()

        Self.write(&queue, staging, "a", at: 0, count: 64)
        // Another buffer, and a disjoint range of the same buffer, need no barrier.
        Self.write(&queue, staging, "b", at: 32, count: 64)
        Self.write(&queue, staging, "a", at: 128, count: 16)
        // Overlaps a@0..<64, so a barrier comes first.
        Self.write(&queue, staging, "a", at: 48, count: 32)
        // Overlaps only writes from before the barrier, so no second barrier.
        Self.write(&queue, staging, "a", at: 0, count: 4)

        let expected = [
            "s0@0->a@0+64", "s0@64->b@32+64", "s0@128->a@128+16", "|", "s0@144->a@48+32", "s0@176->a@0+4",
        ]

        #expect(Self.flush(&queue, serial: 1) == expected)
    }

    @Test func aGrowthCopyWaitsForWritesToItsDestination() {
        let staging = FakeStaging()
        var queue = Queue()

        Self.write(&queue, staging, "new", at: 0, count: 16)
        queue.copy("old", to: "new", byteCount: 64)
        // Overwrites part of the copy, so a barrier comes first.
        Self.write(&queue, staging, "new", at: 32, count: 16)

        #expect(Self.flush(&queue, serial: 1) == ["s0@0->new@0+16", "|", "cold->new+64", "|", "s0@16->new@32+16"])
    }

    @Test func aWriteWaitsForACopyReadingItsRange() {
        let staging = FakeStaging()
        var queue = Queue()

        queue.copy("old", to: "new", byteCount: 64)
        // Outside the copied range, so no barrier.
        Self.write(&queue, staging, "old", at: 64, count: 16)
        // Overwrites what the copy reads, so a barrier comes first.
        Self.write(&queue, staging, "old", at: 0, count: 16)

        #expect(Self.flush(&queue, serial: 1) == ["cold->new+64", "s0@0->old@64+16", "|", "s0@16->old@0+16"])
    }

    @Test func chunksAreReusedOnlyAfterTheirFrameCompletes() {
        let staging = FakeStaging()
        var queue = Queue()

        Self.write(&queue, staging, "a", at: 0, count: 1024)
        _ = Self.flush(&queue, serial: 1)

        // Frame 1 is in flight, so this write needs a second chunk.
        Self.write(&queue, staging, "a", at: 0, count: 1024)
        #expect(Self.flush(&queue, serial: 2) == ["s1@0->a@0+1024"])

        // Once frame 1 has finished, chunk 0 is free again.
        queue.reclaim(finishedSerial: 1, release: { staging.releasedChunks.append($0) })
        Self.write(&queue, staging, "a", at: 0, count: 1024)
        #expect(Self.flush(&queue, serial: 3) == ["s0@0->a@0+1024"])
        #expect(queue.chunkCount == 2)
        #expect(staging.releasedChunks.isEmpty)
    }

    @Test func aLargeWriteGetsADedicatedChunkReleasedAfterItsFrame() {
        let staging = FakeStaging()
        var queue = Queue()
        let largeByteCount = Queue.standardChunkByteCount + 4

        Self.write(&queue, staging, "a", at: 0, count: 16)
        Self.write(&queue, staging, "a", at: 16, count: largeByteCount)
        #expect(Self.flush(&queue, serial: 1) == ["s0@0->a@0+16", "s1@0->a@16+\(largeByteCount)"])
        #expect(queue.chunkByteCount == Queue.standardChunkByteCount + largeByteCount)

        queue.reclaim(finishedSerial: 0, release: { staging.releasedChunks.append($0) })
        #expect(staging.releasedChunks.isEmpty)

        queue.reclaim(finishedSerial: 1, release: { staging.releasedChunks.append($0) })
        #expect(staging.releasedChunks == [1])
        #expect(queue.chunkCount == 1)
    }

    @Test func aStandardChunkLargerThanAskedForIsStillReused() {
        let staging = FakeStaging()
        staging.extraCapacity = 4096
        var queue = Queue()

        Self.write(&queue, staging, "a", at: 0, count: 16)
        _ = Self.flush(&queue, serial: 1)

        queue.reclaim(finishedSerial: 1, release: { staging.releasedChunks.append($0) })
        #expect(staging.releasedChunks.isEmpty)

        Self.write(&queue, staging, "a", at: 0, count: 16)
        #expect(Self.flush(&queue, serial: 2) == ["s0@0->a@0+16"])
        #expect(queue.chunkCount == 1)
    }

    @Test func aFailedChunkDropsTheWrite() {
        var queue = Queue()
        let written = [UInt8](repeating: 1, count: 8).withUnsafeBytes {
            queue.write("a", byteOffset: 0, bytes: $0, makeChunk: { _ in nil })
        }

        #expect(!written)
        #expect(!queue.hasPendingOperations)
    }

    @Test func stagedBytesAreTheCallersBytes() throws {
        let staging = FakeStaging()
        var queue = Queue()

        let bytes: [UInt8] = [1, 2, 3, 4, 5, 6, 7, 8]
        let written = bytes.withUnsafeBytes { queue.write("a", byteOffset: 0, bytes: $0, makeChunk: staging.makeChunk) }
        #expect(written)

        let chunkMemory = try #require(staging.memory.first)
        let staged = bytes.indices.map { chunkMemory.load(fromByteOffset: $0, as: UInt8.self) }
        #expect(staged == bytes)
    }
}
