import GPUCore
import Testing

/// The native backends' upload ordering, barrier markers and staging reuse, against fake chunks (plain heap memory).
@Suite struct UploadQueueTests {
    typealias Queue = UploadQueue<Int, String>

    /// Fake staging: chunk numbers in creation order, each backed by heap memory the test frees at the end.
    final class FakeStaging {
        var memory: [UnsafeMutableRawPointer] = []
        var released: [Int] = []
        /// Bytes added to every chunk beyond the size asked for, as a backend rounding up to its granularity does.
        var extraCapacity = 0

        func make(_ byteCount: Int) -> Queue.MadeChunk? {
            let capacity = byteCount + extraCapacity
            let bytes = UnsafeMutableRawPointer.allocate(byteCount: capacity, alignment: 16)
            memory.append(bytes)
            return Queue.MadeChunk(chunk: memory.count - 1, bytes: bytes, capacity: capacity)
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
            queue.write(buffer, byteOffset: offset, bytes: $0, makeChunk: staging.make)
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
        Self.write(&queue, staging, "a", at: 64, count: 32)   // continues the last copy: merged
        Self.write(&queue, staging, "b", at: 0, count: 16)
        queue.copy("b", to: "c", byteCount: 128)              // reads b's pending write: barrier first
        #expect(Self.flush(&queue, serial: 1) == ["s0@0->a@0+96", "s0@96->b@0+16", "|", "cb->c+128"])
        #expect(!queue.hasPendingOperations)
        #expect(Self.flush(&queue, serial: 2).isEmpty)
    }

    @Test func overlappingWritesToOneBufferAreSeparated() {
        let staging = FakeStaging()
        var queue = Queue()
        Self.write(&queue, staging, "a", at: 0, count: 64)
        Self.write(&queue, staging, "b", at: 32, count: 64)   // another buffer: no barrier
        Self.write(&queue, staging, "a", at: 128, count: 16)  // same buffer, disjoint: no barrier
        Self.write(&queue, staging, "a", at: 48, count: 32)   // overlaps a@0..<64: barrier
        Self.write(&queue, staging, "a", at: 0, count: 4)     // written before the barrier only: no second barrier
        #expect(Self.flush(&queue, serial: 1) == [
            "s0@0->a@0+64", "s0@64->b@32+64", "s0@128->a@128+16", "|", "s0@144->a@48+32", "s0@176->a@0+4",
        ])
    }

    @Test func aGrowthCopyWaitsForWritesToItsDestination() {
        let staging = FakeStaging()
        var queue = Queue()
        Self.write(&queue, staging, "new", at: 0, count: 16)
        queue.copy("old", to: "new", byteCount: 64)
        Self.write(&queue, staging, "new", at: 32, count: 16)  // overwrites part of the copy: barrier
        #expect(Self.flush(&queue, serial: 1) == ["s0@0->new@0+16", "|", "cold->new+64", "|", "s0@16->new@32+16"])
    }

    @Test func aWriteWaitsForACopyReadingItsRange() {
        let staging = FakeStaging()
        var queue = Queue()
        queue.copy("old", to: "new", byteCount: 64)
        Self.write(&queue, staging, "old", at: 64, count: 16)  // outside the copied range: no barrier
        Self.write(&queue, staging, "old", at: 0, count: 16)   // overwrites what the copy reads: barrier
        #expect(Self.flush(&queue, serial: 1) == ["cold->new+64", "s0@0->old@64+16", "|", "s0@16->old@0+16"])
    }

    @Test func chunksAreReusedOnlyAfterTheirFrameCompletes() {
        let staging = FakeStaging()
        var queue = Queue()
        Self.write(&queue, staging, "a", at: 0, count: 1024)
        _ = Self.flush(&queue, serial: 1)
        Self.write(&queue, staging, "a", at: 0, count: 1024)  // frame 1 is in flight: a second chunk
        #expect(Self.flush(&queue, serial: 2) == ["s1@0->a@0+1024"])
        queue.reclaim(finishedSerial: 1) { staging.released.append($0) }
        Self.write(&queue, staging, "a", at: 0, count: 1024)  // chunk 0 is free again
        #expect(Self.flush(&queue, serial: 3) == ["s0@0->a@0+1024"])
        #expect(queue.chunkCount == 2)
        #expect(staging.released.isEmpty)
    }

    @Test func aLargeWriteGetsADedicatedChunkReleasedAfterItsFrame() {
        let staging = FakeStaging()
        var queue = Queue()
        let large = Queue.standardChunkBytes + 4
        Self.write(&queue, staging, "a", at: 0, count: 16)
        Self.write(&queue, staging, "a", at: 16, count: large)
        #expect(Self.flush(&queue, serial: 1) == ["s0@0->a@0+16", "s1@0->a@16+\(large)"])
        #expect(queue.chunkBytes == Queue.standardChunkBytes + large)
        queue.reclaim(finishedSerial: 0) { staging.released.append($0) }
        #expect(staging.released.isEmpty)
        queue.reclaim(finishedSerial: 1) { staging.released.append($0) }
        #expect(staging.released == [1])
        #expect(queue.chunkCount == 1)
    }

    @Test func aStandardChunkLargerThanAskedForIsStillReused() {
        let staging = FakeStaging()
        staging.extraCapacity = 4096
        var queue = Queue()
        Self.write(&queue, staging, "a", at: 0, count: 16)
        _ = Self.flush(&queue, serial: 1)
        queue.reclaim(finishedSerial: 1) { staging.released.append($0) }
        #expect(staging.released.isEmpty)
        Self.write(&queue, staging, "a", at: 0, count: 16)
        #expect(Self.flush(&queue, serial: 2) == ["s0@0->a@0+16"])
        #expect(queue.chunkCount == 1)
    }

    @Test func aFailedChunkDropsTheWrite() {
        var queue = Queue()
        let written = [UInt8](repeating: 1, count: 8).withUnsafeBytes { bytes in
            queue.write("a", byteOffset: 0, bytes: bytes) { _ in nil }
        }
        #expect(!written)
        #expect(!queue.hasPendingOperations)
    }

    @Test func stagedBytesAreTheCallersBytes() {
        let staging = FakeStaging()
        var queue = Queue()
        let bytes: [UInt8] = [1, 2, 3, 4, 5, 6, 7, 8]
        _ = bytes.withUnsafeBytes { queue.write("a", byteOffset: 0, bytes: $0, makeChunk: staging.make) }
        let staged = (0..<8).map { staging.memory[0].load(fromByteOffset: $0, as: UInt8.self) }
        #expect(staged == bytes)
    }
}
