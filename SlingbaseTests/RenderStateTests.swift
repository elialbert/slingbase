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

/// 0008: rewind draws between steps; trails sample fixed steps; undo during a
/// rewind hold clears stale trails.
@MainActor
struct RewindPolishTests {
    /// (frame seconds, forward speed-ups): 60 Hz and 120 Hz at 1×, 60 Hz at 16×, 90 Hz at 8×.
    nonisolated static let trailCases: [[Double]] = [[1.0 / 60, 0], [1.0 / 120, 0], [1.0 / 60, 4], [1.0 / 90, 3]]

    /// Every body's position at each step of a plain, never-rewound run.
    static func reference(steps: Int) throws -> [[Vec2]] {
        var w = DemoSystem.makeWorld()
        var states = [w.bodies.map(\.position)]
        for _ in 0..<steps {
            try w.advance(steps: 1)
            states.append(w.bodies.map(\.position))
        }
        return states
    }

    /// Plays forward at `faster` speed-ups over 60 Hz frames until `steps` are reached.
    static func playedClock(faster: Int, steps: Int) -> SimClock {
        var c = SimClock(timeline: Timeline(initial: DemoSystem.makeWorld()))
        for _ in 0..<faster { c.faster() }
        while c.world.step < steps { c.update(frameSeconds: 1.0 / 60) }
        return c
    }

    /// While the rewind is held, bodies are drawn at `alpha` between the
    /// states of steps n − 1 and n (exactly, and strictly inside for a moving
    /// body), whatever speed forward play had selected.
    @Test(arguments: [0, 4])   // 1× and 16×
    func rewindDrawsBetweenSteps(faster: Int) throws {
        var clock = Self.playedClock(faster: faster, steps: 600)
        let states = try Self.reference(steps: clock.world.step)
        let ship = try #require(clock.world.index(of: DemoSystem.shipInner))
        clock.beginRewind()
        var fractional = 0
        for _ in 0..<150 {
            // 1.7 steps of rewind per frame: most frames end between steps.
            clock.update(frameSeconds: 1.7 / (120 * SimClock.rewindMultiplier))
            let n = clock.world.step
            guard n > clock.timeline.earliestStep else { break }
            #expect(clock.previousPositions == states[n - 1])
            #expect(clock.world.bodies.map(\.position) == states[n])
            let alpha = clock.alpha
            #expect(alpha >= 0 && alpha <= 1)
            for i in clock.world.bodies.indices {
                let drawn = Interpolation.lerp(states[n - 1][i], states[n][i], alpha)
                #expect(SystemScene.displayPosition(i, clock) == drawn)
            }
            if alpha > 0.01 && alpha < 0.99 {   // clear of the step states themselves
                fractional += 1
                let a = states[n - 1][ship], b = states[n][ship], d = SystemScene.displayPosition(ship, clock)
                #expect((d - a).length > 0 && (d - b).length > 0)
                #expect(abs((d - a).length + (d - b).length - (b - a).length) < 1e-9)
            }
        }
        #expect(fractional > 50)
    }

    /// Scrubbing back leaves the draw point moving smoothly: no frame moves a
    /// body by more than the steps it rewound plus one.
    @Test func rewindMotionIsContinuousAcrossFrames() throws {
        var clock = Self.playedClock(faster: 0, steps: 600)
        let ship = try #require(clock.world.index(of: DemoSystem.shipInner))
        clock.beginRewind()
        clock.update(frameSeconds: 1.0 / 480)
        var last = SystemScene.displayPosition(ship, clock)
        let perStep = clock.world.bodies[ship].velocity.length * clock.world.config.dt
        for _ in 0..<100 {
            clock.update(frameSeconds: 1.0 / 480)   // 1 step of rewind per frame
            let now = SystemScene.displayPosition(ship, clock)
            #expect((now - last).length < perStep * 1.5)
            last = now
        }
    }

    /// Trail samples are the exact step states however the frames slice time.
    @Test(arguments: RewindPolishTests.trailCases)
    func trailsAreBitIdenticalAtAnyFrameRateAndSpeed(_ c: [Double]) throws {
        let frame = c[0], faster = Int(c[1])
        let states = try Self.reference(steps: 4_000)
        var clock = SimClock(timeline: Timeline(initial: DemoSystem.makeWorld()))
        for _ in 0..<faster { clock.faster() }
        var recorder = TrailRecorder(world: clock.world) { DemoSystem.look($0)?.trailSeconds ?? 0 }
        while clock.world.step < 3_000 {
            clock.update(frameSeconds: frame)
            recorder.observe(clock.world, revision: clock.revision, undoCount: clock.undoCount, steps: clock.stepLog)
        }
        var checked = 0
        for (i, trail) in recorder.trails.enumerated() where trail.sampleInterval != Int.max {
            for k in 0..<trail.count {
                let s = trail.step(at: k)
                #expect(trail[k] == states[s][i])
                for j in 0..<trail.bodyCount { #expect(trail.position(ofBody: j, atSample: k) == states[s][j]) }
                #expect(s % trail.sampleInterval == 0)
                checked += 1
            }
        }
        #expect(checked > 100)
    }

    /// Undo while the rewind is held (undo and rewind steps seen in one
    /// observation) clears the trails, as a plain undo does; nothing stale is left.
    @Test func undoDuringARewindHoldClearsTrails() throws {
        var clock = SimClock(timeline: Timeline(initial: DemoSystem.makeWorld()))
        var recorder = TrailRecorder(world: clock.world) { DemoSystem.look($0)?.trailSeconds ?? 0 }
        func observe() {
            recorder.observe(clock.world, revision: clock.revision, undoCount: clock.undoCount, steps: clock.stepLog)
        }
        // Real history for the trails, then a commit to undo.
        while clock.world.step < 300 { clock.update(frameSeconds: 1.0 / 60); observe() }
        try clock.commit(shipID: DemoSystem.shipInner, deltaV: Vec2(0.2, 0))
        while clock.world.step < 360 { clock.update(frameSeconds: 1.0 / 60); observe() }
        #expect(recorder.trails.contains { $0.count > 0 })

        clock.beginRewind()
        clock.update(frameSeconds: 1.0 / 60)          // rewind steps...
        let undone = clock.undo()                      // ...and an undo, before the next observation
        #expect(undone)
        observe()
        #expect(recorder.trails.allSatisfy { $0.count == 0 })

        // Rewinding on keeps them empty; playing forward regrows exact trails.
        clock.update(frameSeconds: 1.0 / 60); observe()
        #expect(recorder.trails.allSatisfy { $0.count == 0 })
        clock.endRewind()
        let resumedFrom = clock.world.step
        while clock.world.step < resumedFrom + 400 { clock.update(frameSeconds: 1.0 / 60); observe() }
        for trail in recorder.trails where trail.count > 0 {
            #expect((0..<trail.count).allSatisfy { trail.step(at: $0) > resumedFrom })
        }
    }

    // MARK: Drawn state across hold boundaries

    static func drawn(_ clock: SimClock) -> [Vec2] {
        clock.world.bodies.indices.map { SystemScene.displayPosition($0, clock) }
    }

    static func expectSame(_ a: [Vec2], _ b: [Vec2], _ what: String) {
        #expect(a.count == b.count, Comment(rawValue: what))
        for (p, q) in zip(a, b) { #expect((p - q).length < 1e-9, Comment(rawValue: what)) }
    }

    /// Pressing and releasing the rewind control moves nothing on screen, at
    /// any point in a step, playing or paused, and at the history's ends.
    @Test(arguments: [false, true])
    func beginAndEndRewindKeepTheDrawnPositions(paused: Bool) throws {
        var clock = Self.playedClock(faster: 0, steps: 400)
        clock.update(frameSeconds: 2.5 / 120)            // ends mid-step
        if paused { clock.pause() }
        #expect(clock.alpha > 0.05 && clock.alpha < 0.95)
        let before = Self.drawn(clock)
        clock.beginRewind()
        Self.expectSame(before, Self.drawn(clock), "just after beginRewind")

        // Rewind frames that end mid-step; release after each.
        for k in 0..<12 {
            clock.update(frameSeconds: (1.3 + 0.37 * Double(k % 3)) / (120 * SimClock.rewindMultiplier))
            let held = Self.drawn(clock)
            var released = clock
            released.endRewind()
            Self.expectSame(held, Self.drawn(released), "just after endRewind (frame \(k))")
        }
        let held = Self.drawn(clock)
        clock.endRewind()
        Self.expectSame(held, Self.drawn(clock), "after endRewind")

        // Playing on from the release continues from the same drawn point.
        clock.resume()
        let step = clock.world.step
        clock.update(frameSeconds: 1.0 / 120)
        #expect(clock.world.step <= step + 2)
    }

    /// With nothing to blend from (just after a jump back) both boundaries
    /// leave the drawn state alone too.
    @Test func beginAndEndRewindAfterAJumpKeepTheDrawnPositions() throws {
        var clock = Self.playedClock(faster: 0, steps: 600)
        clock.jumpBack(seconds: 1)
        let before = Self.drawn(clock)
        clock.beginRewind()
        Self.expectSame(before, Self.drawn(clock), "begin after jump")
        let held = Self.drawn(clock)
        clock.endRewind()
        Self.expectSame(held, Self.drawn(clock), "end after jump")
    }
}
