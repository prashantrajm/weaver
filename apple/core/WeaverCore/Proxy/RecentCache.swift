import Foundation

/// Thread-safe cache that keeps the most recently used values.
final class RecentCache<Key: Hashable, Value>: @unchecked Sendable {
    private let capacity: Int
    private let lock = NSLock()
    private var values: [Key: (value: Value, used: UInt64)] = [:]
    private var clock: UInt64 = 0

    init(capacity: Int) { self.capacity = capacity }

    subscript(key: Key) -> Value? {
        get {
            lock.withLock {
                guard let found = values[key] else { return nil }
                clock += 1
                values[key]?.used = clock
                return found.value
            }
        }
        set {
            lock.withLock {
                clock += 1
                values[key] = newValue.map { ($0, clock) }
                if values.count > capacity, let oldest = values.min(by: { $0.value.used < $1.value.used }) {
                    values[oldest.key] = nil
                }
            }
        }
    }

    func removeAll() { lock.withLock { values.removeAll() } }
}
