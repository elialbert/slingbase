import SlingCore

/// A fixed-capacity ring buffer of past positions (world coordinates) for one
/// body, sampled every `sampleInterval` steps. Storage is allocated once;
/// appending overwrites the oldest sample, so trails never churn memory.
struct TrailBuffer: Sendable {
    let capacity: Int
    /// Steps between samples.
    let sampleInterval: Int
    private var storage: [Vec2]
    private var head = 0          // index of the next write
    private(set) var count = 0

    init(capacity: Int, sampleInterval: Int) {
        precondition(capacity > 0 && sampleInterval > 0)
        self.capacity = capacity
        self.sampleInterval = sampleInterval
        storage = Array(repeating: .zero, count: capacity)
    }

    /// A buffer sized to cover `seconds` of game time in `capacity` samples.
    init(covering seconds: Double, stepsPerSecond: Double, capacity: Int) {
        let interval = max(1, Int((seconds * stepsPerSecond / Double(capacity)).rounded()))
        self.init(capacity: capacity, sampleInterval: interval)
    }

    mutating func append(_ p: Vec2) {
        storage[head] = p
        head = (head + 1) % capacity
        count = min(count + 1, capacity)
    }

    mutating func removeAll() {
        head = 0
        count = 0
    }

    /// Sample `i`, oldest first (0 ..< count).
    subscript(i: Int) -> Vec2 {
        precondition(i >= 0 && i < count)
        return storage[(head - count + i + capacity) % capacity]
    }

    var last: Vec2? { count > 0 ? self[count - 1] : nil }
}
