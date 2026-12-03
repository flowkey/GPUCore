import GPUCore
import Testing

@Suite struct RetireQueueTests {
    @Test func resourcesWaitForTheirFrameSerial() {
        var queue = RetireQueue<String>()
        queue.retire("first", afterSerial: 1)
        queue.retire("second", afterSerial: 2)
        queue.retire("early", afterSerial: 1)

        var destroyed: [String] = []
        queue.drain(finishedSerial: 0) { destroyed.append($0) }
        #expect(destroyed.isEmpty)

        queue.drain(finishedSerial: 1) { destroyed.append($0) }
        #expect(destroyed == ["first", "early"])
        #expect(queue.count == 1)

        queue.drain(finishedSerial: 5) { destroyed.append($0) }
        #expect(destroyed == ["first", "early", "second"])
        #expect(queue.isEmpty)
    }

    @Test func drainAllDestroysEverything() {
        var queue = RetireQueue<Int>()
        queue.retire(1, afterSerial: 10)
        queue.retire(2, afterSerial: 20)

        var destroyed: [Int] = []
        queue.drainAll { destroyed.append($0) }
        #expect(destroyed == [1, 2])
        #expect(queue.isEmpty)
    }
}
