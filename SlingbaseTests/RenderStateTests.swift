import SlingCore
import Testing
@testable import Slingbase

struct InterpolationTests {
    @Test func endpointsAreExactlyTheStepStates() {
        let a = Vec2(0.1, -321.7), b = Vec2(1234.5678, 9.87654321)
        #expect(Interpolation.lerp(a, b, 0) == a)
        #expect(Interpolation.lerp(a, b, 1) == b)
        let mid = Interpolation.lerp(a, b, 0.5)
        #expect(abs(mid.x - (a.x + b.x) / 2) < 1e-9 && abs(mid.y - (a.y + b.y) / 2) < 1e-9)
    }

    /// The clock's previous positions are exactly the world one step back, so
    /// alpha 0 draws step n − 1 and alpha → 1 draws step n.
    @Test(arguments: [1.0 / 120, 1.0 / 60, 0.05])
    func clockKeepsThePreviousStep(frame: Double) {
        var clock = SimClock(timeline: Timeline(initial: DemoSystem.makeWorld()))
        var reference = DemoSystem.makeWorld()
        for _ in 0..<5 {
            clock.update(frameSeconds: frame)
            let n = clock.world.step
            guard n > 0 else { continue }
            var previous = reference
            _ = try? previous.advance(to: n - 1)
            #expect(clock.previousPositions == previous.bodies.map(\.position))
            reference = previous
            _ = try? reference.advance(to: n)
            #expect(clock.world.bodies.map(\.position) == reference.bodies.map(\.position))
            #expect(clock.alpha >= 0 && clock.alpha < 1)
        }
    }

    @Test func pausingHoldsTheDrawnPosition() {
        var clock = SimClock(timeline: Timeline(initial: DemoSystem.makeWorld()))
        clock.update(frameSeconds: 2.5 / 120)   // two steps and half a step
        let alpha = clock.alpha
        #expect(abs(alpha - 0.5) < 1e-9)
        clock.pause()
        clock.update(frameSeconds: 0.05)
        #expect(clock.alpha == alpha)
    }

    @Test func endRewindWithoutARewindKeepsTheFraction() {
        var clock = SimClock(timeline: Timeline(initial: DemoSystem.makeWorld()))
        clock.update(frameSeconds: 2.5 / 120)
        let alpha = clock.alpha
        clock.endRewind()
        #expect(clock.alpha == alpha)
    }

    /// Paused mid-step, then the app goes to the background
    /// (`interrupt()`): nothing drawn may move.
    @MainActor
    @Test func pausedInterruptionKeepsTheDrawnPosition() {
        let model = TimeControlsModel(clock: SimClock(timeline: Timeline(initial: DemoSystem.makeWorld())))
        model.frame(10)
        model.frame(10 + 2.5 / 120)   // two steps and half a step
        model.togglePause()
        let before = model.clock
        #expect(abs(before.alpha - 0.5) < 1e-9)
        let drawn = before.world.bodies.indices.map { SystemScene.displayPosition($0, before) }
        model.interrupt()
        model.frame(400)               // back from the background, still paused
        model.frame(400 + 1.0 / 60)
        let after = model.clock
        #expect(after.alpha == before.alpha)
        #expect(after.world.step == before.world.step)
        #expect(after.world.bodies.indices.map { SystemScene.displayPosition($0, after) } == drawn)
    }

    @Test func rewindLeavesNothingToBlendFrom() {
        var clock = SimClock(timeline: Timeline(initial: DemoSystem.makeWorld()))
        for _ in 0..<30 { clock.update(frameSeconds: 1.0 / 60) }
        let revision = clock.revision
        clock.jumpBack(seconds: 0.1)
        #expect(clock.revision != revision)
        #expect(clock.previousPositions == clock.world.bodies.map(\.position))
    }
}

struct TrailBufferTests {
    @Test func keepsTheNewestSamplesInOrder() {
        var t = TrailBuffer(capacity: 4, sampleInterval: 1)
        #expect(t.count == 0 && t.last == nil)
        for i in 0..<10 { t.append(Vec2(Double(i), 0), step: i) }
        #expect(t.count == 4)
        #expect((0..<4).map { t[$0].x } == [6, 7, 8, 9])
        #expect((0..<4).map { t.step(at: $0) } == [6, 7, 8, 9])
        #expect(t.last == Vec2(9, 0))
        t.removeNewer(than: 7)
        #expect((0..<t.count).map { t[$0].x } == [6, 7])
        t.removeAll()
        #expect(t.count == 0)
    }

    @Test func intervalCoversTheRequestedTime() {
        let t = TrailBuffer(covering: 12, stepsPerSecond: 120, capacity: 96)
        #expect(t.sampleInterval == 15)
        #expect(TrailBuffer(covering: 0.001, stepsPerSecond: 120, capacity: 96).sampleInterval == 1)
    }
}

struct TrailRecorderTests {
    /// One body moving along +x at one unit per step; trail every 4 steps.
    static func line(step: Int) throws -> World {
        try World(bodies: [.ship(id: BodyID(1), position: Vec2(Double(step), 0), velocity: .zero)], step: step)
    }

    @Test func samplesLandOnIntervalBoundariesWhateverTheFrameSize() throws {
        // dt = 1/120 and trailSeconds = 4/120: a sample every 4 steps.
        var r = TrailRecorder(world: try Self.line(step: 0)) { _ in 4.0 * 96 / 120 }
        #expect(r.trails[0].sampleInterval == 4)
        for n in [3, 9, 10, 30] { r.observe(try Self.line(step: n), revision: 0) }
        let t = r.trails[0]
        #expect((0..<t.count).map { t.step(at: $0) } == [0, 4, 8, 12, 16, 20, 24, 28])
        // On the chord between frames: here the chord is the exact line.
        #expect((0..<t.count).map { t[$0].x } == [0, 4, 8, 12, 16, 20, 24, 28])
    }

    @Test func rewindTrimsAndUndoClears() throws {
        var r = TrailRecorder(world: try Self.line(step: 0)) { _ in 4.0 * 96 / 120 }
        r.observe(try Self.line(step: 40), revision: 0)
        r.observe(try Self.line(step: 21), revision: 1)    // rewound
        #expect(r.trails[0].step(at: r.trails[0].count - 1) == 20)
        r.observe(try Self.line(step: 21), revision: 2)    // undo: same step, new history
        #expect(r.trails[0].count == 0)
        r.observe(try Self.line(step: 24), revision: 2)
        #expect(r.trails[0].count == 1)
    }

    /// Bodies are drawn between steps n−1 and n, so samples at step n (or
    /// later) are ahead of the marker and must not be drawn.
    @MainActor
    @Test func trailStopsBehindTheDrawnPosition() throws {
        var trail = TrailBuffer(capacity: 8, sampleInterval: 4)
        for s in [0, 4, 8] { trail.append(Vec2(Double(s), 0), step: s) }
        let atEight = SimClock(timeline: Timeline(initial: try Self.line(step: 8)))
        #expect(SystemScene.trailSamplesBehind(trail, atEight) == 2)
        let atNine = SimClock(timeline: Timeline(initial: try Self.line(step: 9)))
        #expect(SystemScene.trailSamplesBehind(trail, atNine) == 3)
    }

    @Test func demoStartHasFullBoundedTrailsEndingAtTheBodies() {
        let start = DemoSystem.prewarmed()
        let withTrails = DemoSystem.looks.filter { $0.trailSeconds > 0 }.count
        #expect(start.trails.trails.filter { $0.count == TrailRecorder.capacity }.count == withTrails)
        for (i, trail) in start.trails.trails.enumerated() {
            #expect(trail.count <= TrailRecorder.capacity)
            guard let last = trail.last else { continue }
            // The newest sample is at most one interval old.
            let b = start.world.bodies[i]
            let reach = b.velocity.length * start.world.config.dt * Double(trail.sampleInterval) * 1.5
            #expect((last - b.position).length <= reach)
        }
    }
}
