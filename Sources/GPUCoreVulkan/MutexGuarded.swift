#if os(Android) || os(Linux)
import Synchronization

/// A value shared between threads and mutated only under one mutex.
final class MutexGuarded<Value: Sendable>: Sendable {
    private let guardedValue: Mutex<Value>

    init(_ value: Value) {
        guardedValue = Mutex(value)
    }

    /// Runs `body` with exclusive access to the value.
    func withLock<Result>(_ body: (inout Value) -> sending Result) -> sending Result {
        guardedValue.withLock { body(&$0) }
    }
}
#endif
