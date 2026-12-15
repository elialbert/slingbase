import SlingCore

/// Builds each body's past trail by watching the world the clock reports,
/// frame by frame. Render-side only: it reads worlds, never changes them.
///
/// A sample is due whenever the step crosses a multiple of the trail's
/// interval. One frame can take several steps (up to
/// `SimClock.maxStepsPerFrame`); the clock's `StepLog` holds the state after
/// each of them, so samples are the exact step states and the trail is
/// identical at any frame rate and speed. Without a log covering a step
/// (a caller that skipped frames), the sample falls back to the chord
/// between the frame's start and end positions.
///
/// Rewinding drops samples newer than the new step, so the trail shrinks
/// back with time. Undo (same step, different history) clears the trails,
/// including an undo during a rewind hold (`undoCount` tells it apart from
/// the rewind steps).
///
/// Every sample also records where all the bodies were at its step, so a
/// trail can be redrawn relative to any body (0006 reference frames), except
/// trailing particles (asteroids), which can't be frames.
struct TrailRecorder: Sendable {
    /// Samples per trail. Fixed, so trail memory never grows.
    static let capacity = 96

    private(set) var trails: [TrailBuffer]
    private var lastStep: Int
    private var lastPositions: [Vec2]
    private var lastRevision: Int
    private var lastUndoCount: Int

    init(world: World, revision: Int = 0, undoCount: Int = 0, trailSeconds: (BodyID) -> Double) {
        let stepsPerSecond = world.config.stepsPerSecond
        // Context only for bodies up to the last non-particle: particles
        // (asteroids) can't be frames, and the demo system lists them last,
        // so 200 of them add nothing to each sample.
        let bodyCount = (world.bodies.lastIndex { !$0.isParticle } ?? -1) + 1
        trails = world.bodies.map {
            let seconds = trailSeconds($0.id)
            return seconds > 0
                ? TrailBuffer(covering: seconds, stepsPerSecond: stepsPerSecond, capacity: Self.capacity,
                              bodyCount: bodyCount)
                : TrailBuffer(capacity: 1, sampleInterval: Int.max)
        }
        lastStep = world.step
        let positions = world.bodies.map(\.position)
        lastPositions = positions
        lastRevision = revision
        lastUndoCount = undoCount
        for i in trails.indices where trails[i].sampleInterval != Int.max {
            trails[i].append(positions[i], step: lastStep) { positions[$0] }
        }
    }

    /// Takes in the world as of this frame. `revision`, `undoCount` and
    /// `steps` are the clock's.
    mutating func observe(_ world: World, revision: Int, undoCount: Int = 0, steps: StepLog = StepLog()) {
        let n = world.step
        let bodies = world.bodies
        guard bodies.count == lastPositions.count else { return }
        if revision != lastRevision || undoCount != lastUndoCount {
            let undone = undoCount != lastUndoCount
            lastRevision = revision
            lastUndoCount = undoCount
            if n < lastStep, !undone {
                for i in trails.indices { trails[i].removeNewer(than: n) }
            } else {
                for i in trails.indices { trails[i].removeAll() }
            }
        } else if n > lastStep {
            let span = Double(n - lastStep)
            // A copy (no allocation: shared storage), released before
            // `lastPositions` is written below, so that write doesn't copy.
            // The closures can't read `self` while a trail is being mutated.
            do {
                let previous = lastPositions
                for i in trails.indices {
                    let k = trails[i].sampleInterval
                    guard k != Int.max else { continue }
                    // Only the newest `capacity` boundaries can survive.
                    var s = (lastStep / k + 1) * k
                    s = max(s, n - (n % k) - (Self.capacity - 1) * k)
                    while s <= n {
                        if steps.contains(step: s, bodies: bodies.count) {
                            trails[i].append(steps.position(ofBody: i, atStep: s), step: s) {
                                steps.position(ofBody: $0, atStep: s)
                            }
                        } else {
                            let t = Double(s - lastStep) / span
                            trails[i].append(Interpolation.lerp(previous[i], bodies[i].position, t), step: s) {
                                Interpolation.lerp(previous[$0], bodies[$0].position, t)
                            }
                        }
                        s += k
                    }
                }
            }
        }
        lastStep = n
        for i in lastPositions.indices { lastPositions[i] = bodies[i].position }
    }
}

/// Render-side interpolation between two fixed steps.
enum Interpolation {
    /// Exactly `a` at alpha 0 and exactly `b` at alpha 1 (written as a
    /// weighted sum so neither end picks up rounding).
    static func lerp(_ a: Vec2, _ b: Vec2, _ alpha: Double) -> Vec2 {
        let w = 1 - alpha
        return Vec2(a.x * w + b.x * alpha, a.y * w + b.y * alpha)
    }
}

extension DemoSystem {
    /// The world the app opens on and the trails behind it: the demo system
    /// run forward by the longest trail's length, so the first frame already
    /// shows moving bodies with full trails. Rewind can't go before this
    /// world (it starts the timeline), so the prewarm stays out of history.
    static func prewarmed() -> (world: World, trails: TrailRecorder) {
        var world = makeWorld()
        var trails = TrailRecorder(world: world) { look($0)?.trailSeconds ?? 0 }
        let longest = looks.map(\.trailSeconds).max() ?? 0
        let steps = Int((longest * config.stepsPerSecond).rounded())
        for _ in 0..<steps {
            do { try world.advance(steps: 1) } catch { fatalError("advance(steps: 1) can't fail: \(error)") }
            trails.observe(world, revision: 0)
        }
        return (world, trails)
    }
}
