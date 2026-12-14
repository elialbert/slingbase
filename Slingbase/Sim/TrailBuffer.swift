import SlingCore

/// A fixed-capacity ring buffer of past positions (world coordinates) for one
/// body, each tagged with its step, sampled every `sampleInterval` steps.
/// Storage is allocated once; appending overwrites the oldest sample, so
/// trails never churn memory.
///
/// Reference frames (0006): each sample can also keep where every body of
/// the world was at that step (`bodyCount` positions, world coordinates).
/// Re-expressing the trail relative to any body is then exact at draw time,
/// `self[i] − position(ofBody: f, atSample: i)`, with no other history to
/// look up, and it survives rewinds (the context goes with its sample).
/// Chosen over per-frame trails, which would restart empty on every switch;
/// the cost is `capacity × bodyCount` positions per trail (~100 KB in all
/// for the demo system).
struct TrailBuffer: Sendable {
    let capacity: Int
    /// Steps between samples.
    let sampleInterval: Int
    /// Positions of every body kept per sample (0: none).
    let bodyCount: Int
    private var positions: [Vec2]
    private var steps: [Int]
    /// `capacity × bodyCount`, row per slot.
    private var context: [Vec2]
    private var head = 0          // index of the next write
    private(set) var count = 0

    init(capacity: Int, sampleInterval: Int, bodyCount: Int = 0) {
        precondition(capacity > 0 && sampleInterval > 0 && bodyCount >= 0)
        self.capacity = capacity
        self.sampleInterval = sampleInterval
        self.bodyCount = bodyCount
        positions = Array(repeating: .zero, count: capacity)
        steps = Array(repeating: 0, count: capacity)
        context = Array(repeating: .zero, count: capacity * bodyCount)
    }

    /// A buffer sized to cover `seconds` of game time in `capacity` samples.
    init(covering seconds: Double, stepsPerSecond: Double, capacity: Int, bodyCount: Int = 0) {
        let interval = max(1, Int((seconds * stepsPerSecond / Double(capacity)).rounded()))
        self.init(capacity: capacity, sampleInterval: interval, bodyCount: bodyCount)
    }

    /// Appends a sample. `bodies(j)` is body `j`'s position at the same step
    /// (asked for `j` in `0..<bodyCount`).
    mutating func append(_ p: Vec2, step: Int, bodies: (Int) -> Vec2 = { _ in .zero }) {
        positions[head] = p
        steps[head] = step
        let row = head * bodyCount
        for j in 0..<bodyCount { context[row + j] = bodies(j) }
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
    /// Where body `j` was when sample `i` was taken (needs `j < bodyCount`).
    func position(ofBody j: Int, atSample i: Int) -> Vec2 {
        precondition(j >= 0 && j < bodyCount)
        return context[slot(i) * bodyCount + j]
    }

    var last: Vec2? { count > 0 ? self[count - 1] : nil }
}
