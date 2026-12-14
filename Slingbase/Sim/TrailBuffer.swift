import SlingCore

/// A fixed-capacity ring buffer of past positions (world coordinates) for one
/// body, each tagged with its step, sampled every `sampleInterval` steps.
/// Storage is allocated once; appending overwrites the oldest sample, so
/// trails never churn memory.
struct TrailBuffer: Sendable {
    let capacity: Int
    /// Steps between samples.
    let sampleInterval: Int
    private var positions: [Vec2]
    private var steps: [Int]
    private var head = 0          // index of the next write
    private(set) var count = 0

    init(capacity: Int, sampleInterval: Int) {
        precondition(capacity > 0 && sampleInterval > 0)
        self.capacity = capacity
        self.sampleInterval = sampleInterval
        positions = Array(repeating: .zero, count: capacity)
        steps = Array(repeating: 0, count: capacity)
    }

    /// A buffer sized to cover `seconds` of game time in `capacity` samples.
    init(covering seconds: Double, stepsPerSecond: Double, capacity: Int) {
        let interval = max(1, Int((seconds * stepsPerSecond / Double(capacity)).rounded()))
        self.init(capacity: capacity, sampleInterval: interval)
    }

    mutating func append(_ p: Vec2, step: Int) {
        positions[head] = p
        steps[head] = step
        head = (head + 1) % capacity
        count = min(count + 1, capacity)
    }

    mutating func removeAll() {
        head = 0
        count = 0
    }

    /// Drops samples taken after `step` (the world was rewound past them).
    mutating func removeNewer(than step: Int) {
        while count > 0, steps[(head - 1 + capacity) % capacity] > step {
            head = (head - 1 + capacity) % capacity
            count -= 1
        }
    }

    private func slot(_ i: Int) -> Int {
        precondition(i >= 0 && i < count)
        return (head - count + i + capacity) % capacity
    }

    /// Sample `i`, oldest first (0 ..< count).
    subscript(i: Int) -> Vec2 { positions[slot(i)] }
    /// The step sample `i` was taken at.
    func step(at i: Int) -> Int { steps[slot(i)] }

    var last: Vec2? { count > 0 ? self[count - 1] : nil }
}
