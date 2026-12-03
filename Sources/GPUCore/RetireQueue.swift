/// Resources a backend has let go of while a submitted frame may still use them.
///
/// Each waits for the serial of the last frame that can use it. Once the device has finished that frame, `drain`
/// hands it back to be destroyed. Frame serials count submissions from 1. A backend retires a resource at the serial
/// of the next frame it will submit, and drains with the newest serial whose fence has signalled.
public struct RetireQueue<Resource> {
    private var entries: [(serial: UInt64, resource: Resource)] = []

    public init() {}

    public var count: Int { entries.count }
    public var isEmpty: Bool { entries.isEmpty }

    /// Keeps `resource` until frame `serial` has finished.
    public mutating func retire(_ resource: Resource, afterSerial serial: UInt64) {
        entries.append((serial, resource))
    }

    /// Hands every resource whose serial is at most `finishedSerial` to `destroy`, oldest first, and forgets it.
    public mutating func drain(finishedSerial: UInt64, _ destroy: (Resource) -> Void) {
        var keptCount = 0
        for entryIndex in entries.indices {
            let entry = entries[entryIndex]
            if entry.serial <= finishedSerial {
                destroy(entry.resource)
            } else {
                entries[keptCount] = entry
                keptCount += 1
            }
        }

        entries.removeLast(entries.count - keptCount)
    }

    /// Hands every resource to `destroy`, for a backend that has waited for its device to go idle.
    public mutating func drainAll(_ destroy: (Resource) -> Void) {
        for entry in entries {
            destroy(entry.resource)
        }

        entries.removeAll()
    }
}
