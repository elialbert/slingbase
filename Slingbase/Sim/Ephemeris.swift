import SlingCore

/// Where the massive bodies (star, planets, moons) will be, step by step,
/// from a little before the current step to past the preview horizon. The
/// renderer uses it to redraw a predicted ship path relative to a planet
/// (0006 reference frames) without touching the preview computation.
///
/// Why this is exact: ships are massless (SlingCore sums accelerations over
/// massive bodies only) and impulses only apply to ships, so the massive
/// bodies' motion doesn't depend on any input. A private copy of the world,
/// stepped ahead with the same step function, gives bit-identical massive
/// positions to the real run at every step, before or after rewind and undo.
/// `sync` still checks that against the world it is given and starts over
/// on any mismatch.
///
/// Render-side only: it owns its own world copy and never touches the
/// authoritative one. Work per frame is capped (`maxStepsPerSync`); in steady
/// play it advances as many steps as the sim did.
struct Ephemeris: Sendable {
    /// Steps kept before the current step: previews are requested from a
    /// world a few frames old, so their first samples are slightly behind.
    static let behind = 600
    /// Steps covered after the current step: the preview horizon plus a
    /// margin, so coverage never runs short between frames at 16×.
    static let ahead = PreviewTuning.horizonSteps + 1_200
    /// Most steps computed per `sync`: a cold start fills the horizon over a
    /// few frames (in a Release build 2 400 steps of the demo system take
    /// ~0.6 ms; a Debug build is ~100× slower).
    static let maxStepsPerSync = 2_400

    /// Stepped ahead without the world's particles (asteroids): they don't
    /// affect the massive bodies, which move bit-identically without them,
    /// and would make each step many times dearer.
    private var probe: World?
    /// Massive body indices in world order, and the column of each body
    /// index (-1 for ships and particles).
    private var massive: [Int] = []
    /// The same bodies' indices in `probe` (which has no particles).
    private var probeMassive: [Int] = []
    private var column: [Int] = []
    /// Ring of rows, one per step, `massive.count` positions each.
    private var rows: [Vec2] = []
    private let capacity = Ephemeris.behind + Ephemeris.ahead + 1
    private var newestSlot = 0
    /// Steps covered: `firstStep ... lastStep` (empty when `count == 0`).
    private(set) var firstStep = 0
    private(set) var count = 0
    var lastStep: Int { firstStep + count - 1 }

    init() {}

    /// Brings coverage up to date with `world` (the authoritative world):
    /// restarts from it when its step is outside the covered range or the
    /// covered positions disagree with it, then computes ahead.
    mutating func sync(to world: World, budget: Int = Ephemeris.maxStepsPerSync) {
        if !agrees(with: world) { reseed(from: world) }
        guard var w = probe else { return }
        probe = nil   // unique while stepping: no copy-on-write
        var left = budget
        while lastStep < world.step + Self.ahead, left > 0 {
            do { _ = try w.advance(steps: 1) } catch { break }
            append(w, indices: probeMassive)
            left -= 1
        }
        probe = w
    }

    /// Whether `index` is a body the ephemeris tracks (a massive one).
    func tracks(_ index: Int) -> Bool { index >= 0 && index < column.count && column[index] >= 0 }

    /// Body `index`'s position at `step`, or nil if not covered or not massive.
    func position(_ index: Int, at step: Int) -> Vec2? {
        guard tracks(index), count > 0, step >= firstStep, step <= lastStep else { return nil }
        let slot = (newestSlot - (lastStep - step) + capacity) % capacity
        return rows[slot * massive.count + column[index]]
    }

    private func agrees(with world: World) -> Bool {
        guard probe != nil, column.count == world.bodies.count else { return false }
        for i in massive {
            guard let p = position(i, at: world.step), p == world.bodies[i].position else { return false }
        }
        return true
    }

    private mutating func reseed(from world: World) {
        let stripped = world.withoutParticles()
        probe = stripped
        massive = world.bodies.indices.filter { world.bodies[$0].kind == .massive }
        probeMassive = stripped.bodies.indices.filter { stripped.bodies[$0].kind == .massive }
        column = Array(repeating: -1, count: world.bodies.count)
        for (c, i) in massive.enumerated() { column[i] = c }
        if rows.count != capacity * massive.count {
            rows = Array(repeating: .zero, count: capacity * massive.count)
        }
        count = 0
        firstStep = world.step
        newestSlot = capacity - 1
        append(world, indices: massive)
    }

    /// Appends a row: `indices` are the massive bodies' indices in `world`.
    private mutating func append(_ world: World, indices: [Int]) {
        newestSlot = (newestSlot + 1) % capacity
        let base = newestSlot * massive.count
        for (c, i) in indices.enumerated() { rows[base + c] = world.bodies[i].position }
        if count == capacity { firstStep += 1 } else { count += 1 }
    }
}
