import SlingCore

/// Owns the authoritative `World` for the app and advances it by whole fixed
/// steps from `SimClock`. Keeps the positions of the step before the current
/// one so the renderer can interpolate, and records each body's past trail.
///
/// The renderer reads from here; it never mutates the world. Inputs (0004),
/// time controls (0005) and rewind go through this type.
@MainActor
final class SimDriver {
    private(set) var world: World
    var clock: SimClock
    /// Positions at the step before `world.step` (same indices as `world.bodies`).
    private(set) var previousPositions: [Vec2]
    /// One past trail per body (same indices as `world.bodies`).
    private(set) var trails: [TrailBuffer]

    /// Samples per trail. Fixed, so trail memory never grows.
    static let trailCapacity = 96

    init(world: World, trailSeconds: (BodyID) -> Double, prewarmSeconds: Double = 0) {
        self.world = world
        clock = SimClock(dt: world.config.dt)
        previousPositions = world.bodies.map(\.position)
        let stepsPerSecond = world.config.stepsPerSecond
        trails = world.bodies.map {
            let seconds = trailSeconds($0.id)
            return seconds > 0
                ? TrailBuffer(covering: seconds, stepsPerSecond: stepsPerSecond, capacity: Self.trailCapacity)
                : TrailBuffer(capacity: 1, sampleInterval: Int.max)
        }
        recordTrails()
        // Run ahead so the first frame already has trails and motion.
        let warm = Int((prewarmSeconds * stepsPerSecond).rounded())
        for _ in 0..<warm { stepOnce() }
        previousPositions = world.bodies.map(\.position)
    }

    /// The app's demo system, pre-run so trails are already drawn at launch.
    static func demo() -> SimDriver {
        let longest = DemoSystem.looks.map(\.trailSeconds).max() ?? 0
        return SimDriver(world: DemoSystem.makeWorld(),
                         trailSeconds: { DemoSystem.look($0)?.trailSeconds ?? 0 },
                         prewarmSeconds: longest)
    }

    var step: Int { world.step }
    var alpha: Double { clock.alpha }

    /// Advances by however many steps `realDelta` seconds of display time are
    /// worth (see `SimClock`). Returns the events those steps produced.
    @discardableResult
    func advance(realDelta: Double) -> [Event] {
        let n = clock.steps(forRealDelta: realDelta)
        var events: [Event] = []
        for _ in 0..<n { stepOnce(events: &events) }
        return events
    }

    /// Advances exactly `steps` steps, ignoring the clock (tests, prewarm, catch-up).
    @discardableResult
    func advance(steps: Int) -> [Event] {
        var events: [Event] = []
        for _ in 0..<max(0, steps) { stepOnce(events: &events) }
        return events
    }

    /// Replaces the world (restore / rewind). Interpolation restarts on the new
    /// step; trails are cleared because they described the old timeline.
    func restore(_ newWorld: World) {
        world = newWorld
        previousPositions = newWorld.bodies.map(\.position)
        for i in trails.indices { trails[i].removeAll() }
        clock.resetAccumulator()
        recordTrails()
    }

    /// The display position of body `index`: between the previous and current
    /// step at `alpha`.
    func displayPosition(_ index: Int) -> Vec2 {
        Interpolation.lerp(previousPositions[index], world.bodies[index].position, clock.alpha)
    }

    private func stepOnce() {
        var events: [Event] = []
        stepOnce(events: &events)
    }

    private func stepOnce(events: inout [Event]) {
        // Copy in place: same count, no allocation.
        for i in world.bodies.indices { previousPositions[i] = world.bodies[i].position }
        do {
            events += try world.advance(steps: 1)
        } catch {
            assertionFailure("advance(steps: 1) can't fail: \(error)")
        }
        recordTrails()
    }

    private func recordTrails() {
        let s = world.step
        for i in trails.indices where s % trails[i].sampleInterval == 0 {
            trails[i].append(world.bodies[i].position)
        }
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
