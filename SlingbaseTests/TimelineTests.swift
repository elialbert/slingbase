import SlingCore
import Testing
@testable import Slingbase

struct TimelineTests {
    static let ship = BodyID(1)

    static func makeTimeline(_ policy: Timeline.Policy = .init()) -> Timeline {
        Timeline(initial: TimeControlsModel.demoWorld(), policy: policy)
    }

    /// Reference run: one world, impulses scheduled up front, never rewound.
    static func reference(impulses: [Impulse], to step: Int) throws -> World {
        var w = TimeControlsModel.demoWorld()
        for i in impulses { try w.schedule(i) }
        try w.advance(to: step)
        return w
    }

    static let kick = Vec2(0.3, -0.2)

    @Test func advanceMatchesPlainEngine() throws {
        var t = Self.makeTimeline(.init(snapshotInterval: 50))
        t.advance(steps: 333)
        #expect(t.world == (try Self.reference(impulses: [], to: 333)))
    }

    @Test func rewindThenForwardReproducesOriginalStates() throws {
        var t = Self.makeTimeline(.init(snapshotInterval: 50))
        t.advance(steps: 120)
        try t.commit(shipID: Self.ship, deltaV: Self.kick)
        t.advance(steps: 400)
        let original = t.world
        let at300 = try Self.reference(impulses: [Impulse(shipID: Self.ship, deltaV: Self.kick, atStep: 120)], to: 300)

        let ok1 = t.rewind(to: 300); #expect(ok1)
        #expect(t.world == at300)
        let ok2 = t.rewind(to: 60); #expect(ok2)
        t.advance(steps: 520 - 60)
        #expect(t.world == original)
        #expect(t.world.step == 520)
    }

    @Test func rewindRefusedBeforeHistoryOrIntoTheFuture() {
        var t = Self.makeTimeline(.init(snapshotInterval: 10))
        t.advance(steps: 100)
        let before = t.world
        let ok3 = t.rewind(to: -1); #expect(!ok3)
        let ok4 = t.rewind(to: 101); #expect(!ok4)
        #expect(t.world == before)
        let ok5 = t.rewind(to: 100); #expect(ok5)
    }

    @Test func rewindPastOldestKeptSnapshotIsRefused() {
        var t = Self.makeTimeline(.init(snapshotInterval: 10, maxSnapshots: 8, historySteps: 50))
        t.advance(steps: 500)
        #expect(t.earliestStep > 0)
        let before = t.world
        let ok6 = t.rewind(to: 0); #expect(!ok6)
        #expect(t.world == before)
        let ok7 = t.rewind(to: t.earliestStep); #expect(ok7)
    }

    @Test func undoEqualsRunThatNeverHadTheImpulse() throws {
        var t = Self.makeTimeline(.init(snapshotInterval: 50))
        t.advance(steps: 77)
        try t.commit(shipID: Self.ship, deltaV: Self.kick)
        t.advance(steps: 300)
        #expect(t.canUndo)
        let ok8 = t.undo(); #expect(ok8)
        #expect(t.world == (try Self.reference(impulses: [], to: 377)))
        #expect(!t.canUndo)
        let ok9 = t.undo(); #expect(!ok9)
        // And it stays on the clean future.
        t.advance(steps: 100)
        #expect(t.world == (try Self.reference(impulses: [], to: 477)))
    }

    @Test func undoOnlyRemovesTheLastImpulse() throws {
        var t = Self.makeTimeline(.init(snapshotInterval: 50))
        t.advance(steps: 40)
        try t.commit(shipID: Self.ship, deltaV: Self.kick)
        t.advance(steps: 100)
        try t.commit(shipID: Self.ship, deltaV: Vec2(-0.1, 0.1))
        t.advance(steps: 100)
        t.undo()
        let first = Impulse(shipID: Self.ship, deltaV: Self.kick, atStep: 40)
        #expect(t.world == (try Self.reference(impulses: [first], to: 240)))
    }

    @Test func commitAfterRewindReplacesTheOldFuture() throws {
        var t = Self.makeTimeline(.init(snapshotInterval: 50))
        t.advance(steps: 50)
        try t.commit(shipID: Self.ship, deltaV: Self.kick)
        t.advance(steps: 200)
        let ok10 = t.rewind(to: 100); #expect(ok10)
        let other = Vec2(0, 0.25)
        try t.commit(shipID: Self.ship, deltaV: other)
        t.advance(steps: 100)
        let kept = Impulse(shipID: Self.ship, deltaV: Self.kick, atStep: 50)
        let new = Impulse(shipID: Self.ship, deltaV: other, atStep: 100)
        #expect(t.world == (try Self.reference(impulses: [kept, new], to: 200)))
        #expect(t.inputs.count == 2)
    }

    @Test func invalidImpulseIsRejectedAndNotLogged() {
        var t = Self.makeTimeline()
        var probe = t
        #expect(throws: SimError.unknownBody(BodyID(99))) { try probe.commit(shipID: BodyID(99), deltaV: Self.kick) }
        #expect(t.inputs.isEmpty)
    }

    @Test func snapshotMemoryStaysBounded() {
        let policy = Timeline.Policy(snapshotInterval: 10, maxSnapshots: 16, historySteps: 1_000_000)
        var t = Self.makeTimeline(policy)
        for _ in 0..<200 {
            t.advance(steps: 100)
            #expect(t.snapshots.count <= policy.maxSnapshots)
        }
        #expect(t.step == 20_000)
        #expect(t.earliestStep == 0)
        #expect(zip(t.snapshots, t.snapshots.dropFirst()).allSatisfy { $0.step < $1.step })
        // Thinned history still rewinds exactly.
        let ok11 = t.rewind(to: 12_345); #expect(ok11)
        #expect(t.world.step == 12_345)
    }

    @Test func thinnedRewindIsExact() throws {
        let policy = Timeline.Policy(snapshotInterval: 10, maxSnapshots: 8, historySteps: 1_000_000)
        var t = Self.makeTimeline(policy)
        t.advance(steps: 30)
        try t.commit(shipID: Self.ship, deltaV: Self.kick)
        t.advance(steps: 2000)
        let ok12 = t.rewind(to: 777); #expect(ok12)
        let imp = Impulse(shipID: Self.ship, deltaV: Self.kick, atStep: 30)
        #expect(t.world == (try Self.reference(impulses: [imp], to: 777)))
    }
}

extension TimelineTests {
    @Test func sameStepCommitsAllApplyAndUndoRemovesTheLast() throws {
        var t = Self.makeTimeline(.init(snapshotInterval: 50))
        t.advance(steps: 70)
        let a = Impulse(shipID: Self.ship, deltaV: Self.kick, atStep: 70)
        let b = Impulse(shipID: Self.ship, deltaV: Vec2(0.1, 0.1), atStep: 70)
        try t.commit(shipID: Self.ship, deltaV: a.deltaV)
        try t.commit(shipID: Self.ship, deltaV: b.deltaV)
        #expect(t.inputs == [a, b])
        t.advance(steps: 100)
        #expect(t.world == (try Self.reference(impulses: [a, b], to: 170)))
        let ok = t.undo()
        #expect(ok)
        #expect(t.world == (try Self.reference(impulses: [a], to: 170)))
    }

    @Test func undoAtTheCurrentStepBeforeAdvancing() throws {
        var t = Self.makeTimeline(.init(snapshotInterval: 50))
        t.advance(steps: 70)
        try t.commit(shipID: Self.ship, deltaV: Self.kick)
        try t.commit(shipID: Self.ship, deltaV: Vec2(0.2, 0))
        let ok = t.undo()
        #expect(ok)
        t.advance(steps: 30)
        let a = Impulse(shipID: Self.ship, deltaV: Self.kick, atStep: 70)
        #expect(t.world == (try Self.reference(impulses: [a], to: 100)))
    }

    @Test func sameStepCommitAfterRewindKeepsTheNewOne() throws {
        var t = Self.makeTimeline(.init(snapshotInterval: 50))
        t.advance(steps: 200)
        let r = t.rewind(to: 100)
        #expect(r)
        try t.commit(shipID: Self.ship, deltaV: Self.kick)
        try t.commit(shipID: Self.ship, deltaV: Vec2(0, 0.1))
        #expect(t.inputs.count == 2)
    }

    @Test func defaultPolicyBoundsHistoryAndInputsOverALongSession() throws {
        var t = Self.makeTimeline()   // default policy: 30-minute window
        let window = t.policy.historySteps
        // Two game hours, one impulse every 10 game seconds.
        for _ in 0..<720 {
            t.advance(steps: 1200)
            try t.commit(shipID: Self.ship, deltaV: Vec2(0, 1e-6))
            #expect(t.snapshots.count <= t.policy.maxSnapshots)
            #expect(t.earliestStep >= t.step - window - 1)
            #expect(t.inputs.allSatisfy { $0.atStep >= t.earliestStep })
        }
        #expect(t.inputs.count <= window / 1200 + 1)
        // Rewinding to the oldest kept step still works; before it is refused.
        let before = t.earliestStep - 1
        let refused = t.rewind(to: before)
        #expect(!refused)
        let ok = t.rewind(to: t.earliestStep)
        #expect(ok)
    }

    @Test func commitAheadAppliesAtThatStepAndCanBeUndoneBeforeIt() throws {
        var t = Self.makeTimeline(.init(snapshotInterval: 50))
        t.advance(steps: 100)
        try t.commit(shipID: Self.ship, deltaV: Self.kick, atStep: 106)
        #expect(t.canUndo)
        t.advance(steps: 50)
        #expect(t.world == (try Self.reference(impulses: [Impulse(shipID: Self.ship, deltaV: Self.kick, atStep: 106)], to: 150)))
        // Not yet reached: undo takes it back and nothing changed in the world.
        var u = Self.makeTimeline(.init(snapshotInterval: 50))
        u.advance(steps: 100)
        try u.commit(shipID: Self.ship, deltaV: Self.kick, atStep: 104)
        let before = u.world
        let undone = u.undo(); #expect(undone)
        #expect(u.world == before)
        #expect(u.inputs.isEmpty)
        // Past steps are refused.
        var v = u
        #expect(throws: SimError.self) { try v.commit(shipID: Self.ship, deltaV: Self.kick, atStep: 99) }
    }

    /// Regression (PR7 review round 3, P2): undo takes back the latest
    /// commit even when an earlier commit was aimed at a later step.
    @Test func undoFollowsCommitOrderNotStepOrder() throws {
        var t = Self.makeTimeline(.init(snapshotInterval: 50))
        t.advance(steps: 100)
        let a = Impulse(shipID: Self.ship, deltaV: Self.kick, atStep: 106)
        let b = Impulse(shipID: Self.ship, deltaV: Vec2(0, 1), atStep: 100)
        try t.commit(shipID: a.shipID, deltaV: a.deltaV, atStep: a.atStep)
        try t.commit(shipID: b.shipID, deltaV: b.deltaV, atStep: b.atStep)
        #expect(t.inputs == [b, a])                  // step order
        let first = t.undo(); #expect(first)
        #expect(t.inputs == [a])                     // B, the latest commit, went first
        t.advance(steps: 20)
        #expect(t.world == (try Self.reference(impulses: [a], to: 120)))
        let second = t.undo(); #expect(second)
        #expect(t.inputs.isEmpty)
        #expect(t.world == (try Self.reference(impulses: [], to: 120)))
    }

    @Test func commitsStayInStepOrder() throws {
        var t = Self.makeTimeline()
        t.advance(steps: 10)
        try t.commit(shipID: Self.ship, deltaV: Self.kick, atStep: 14)
        try t.commit(shipID: Self.ship, deltaV: Vec2(0, 1), atStep: 10)
        try t.commit(shipID: Self.ship, deltaV: Vec2(1, 0), atStep: 14)
        #expect(t.inputs.map(\.atStep) == [10, 14, 14])
        #expect(t.inputs[1].deltaV == Self.kick)   // same step: commit order
    }
}

struct SimClockTests {
    static func clock() -> SimClock {
        SimClock(timeline: Timeline(initial: TimeControlsModel.demoWorld(), policy: .init(snapshotInterval: 60)))
    }

    @Test func speedMapsToStepsPerSecond() {
        for speed in SimSpeed.allCases {
            var c = Self.clock()
            while c.speed != speed { speed.multiplier > c.speed.multiplier ? c.faster() : c.slower() }
            // 16 frames of 1/64 s = 0.25 s exactly representable.
            for _ in 0..<16 { c.update(frameSeconds: 1.0 / 64) }
            let expected = Int(0.25 * speed.multiplier * 120)
            #expect(abs(c.world.step - expected) <= 1, "\(speed)")
        }
    }

    @Test func speedStepsClampAtEnds() {
        var c = Self.clock()
        for _ in 0..<20 { c.faster() }
        #expect(c.speed == .sixteen)
        for _ in 0..<20 { c.slower() }
        #expect(c.speed == .quarter)
    }

    @Test func pauseStopsSteppingAndResumeContinues() {
        var c = Self.clock()
        c.update(frameSeconds: 0.05)
        let paused = c.world.step
        c.pause()
        for _ in 0..<10 { c.update(frameSeconds: 0.05) }
        #expect(c.world.step == paused)
        c.resume()
        c.update(frameSeconds: 0.05)
        #expect(c.world.step > paused)
    }

    @Test func highRatesAreCappedPerFrameAndLongFramesClamped() {
        var c = Self.clock()
        for _ in 0..<10 { c.faster() }
        c.update(frameSeconds: 0.1)
        #expect(c.world.step <= SimClock.maxStepsPerFrame)
        var d = Self.clock()
        d.update(frameSeconds: 60)   // e.g. back from the background
        #expect(d.world.step <= Int(SimClock.maxFrameSeconds * 120) + 1)
    }

    @Test func holdingRewindScrubsBackAndStopsAtHistoryStart() {
        var c = Self.clock()
        for _ in 0..<30 { c.update(frameSeconds: 1.0 / 60) }
        let now = c.world.step
        c.beginRewind()
        c.update(frameSeconds: 1.0 / 60)
        #expect(c.world.step < now)
        for _ in 0..<200 { c.update(frameSeconds: 1.0 / 60) }
        #expect(c.world.step == 0)
        c.endRewind()
        c.update(frameSeconds: 1.0 / 60)
        #expect(c.world.step > 0)
    }

    @Test func undoThroughTheClock() throws {
        var c = Self.clock()
        c.update(frameSeconds: 0.05)
        try c.commit(shipID: BodyID(1), deltaV: Vec2(0.5, 0))
        c.update(frameSeconds: 0.05)
        let ok13 = c.undo(); #expect(ok13)
        var ref = TimeControlsModel.demoWorld()
        try ref.advance(to: c.world.step)
        #expect(c.world == ref)
    }

    /// Rewinds for exactly one second of frames and returns the steps scrubbed.
    static func scrubbed(frames: [Double]) -> Int {
        var c = clock()
        c.faster(); c.faster(); c.faster(); c.faster()   // 16×, to build history quickly
        for _ in 0..<40 { c.update(frameSeconds: 0.1) }
        let start = c.world.step
        c.beginRewind()
        for f in frames { c.update(frameSeconds: f) }
        return start - c.world.step
    }

    @Test func rewindSpeedIsIndependentOfFrameRate() {
        // 1 s of rewinding at 4× is 480 steps, however the second is sliced.
        // Binary fractions keep the frame sums exact; ±1 step covers the
        // fractional step left in the accumulator.
        let slicings: [[Double]] = [
            Array(repeating: 1.0 / 30, count: 30),
            Array(repeating: 1.0 / 60, count: 60),
            Array(repeating: 1.0 / 120, count: 120),
            Array(repeating: 1.0 / 128, count: 128),
            // Jitter: uneven frames summing to one second.
            Array(repeating: [1.0 / 32, 1.0 / 128, 1.0 / 64, 1.0 / 128] as [Double], count: 16).flatMap { $0 },
        ]
        for frames in slicings {
            #expect(abs(frames.reduce(0, +) - 1) < 1e-12)
            let steps = Self.scrubbed(frames: frames)
            #expect(abs(steps - 480) <= 1, "\(frames.count) frames scrubbed \(steps)")
        }
    }

    @Test func jumpBackMovesBackByGameSeconds() {
        var c = Self.clock()
        for _ in 0..<60 { c.update(frameSeconds: 1.0 / 60) }
        let now = c.world.step
        c.jumpBack(seconds: 0.25)
        #expect(c.world.step == now - 30)
        c.jumpBack(seconds: 1000)
        #expect(c.world.step == 0)
    }
}

@MainActor
struct TimeControlsModelTests {
    @Test func interruptAndStopClearRewind() {
        let model = TimeControlsModel(clock: SimClock(timeline: Timeline(initial: TimeControlsModel.demoWorld())))
        model.beginRewind()
        #expect(model.clock.isRewinding)
        model.interrupt()   // cancelled touch or backgrounding
        #expect(!model.clock.isRewinding)
        model.beginRewind()
        model.stop()
        #expect(!model.clock.isRewinding)
    }

    @Test func accessibleJumpBackRewinds() {
        let model = TimeControlsModel(clock: SimClock(timeline: Timeline(initial: TimeControlsModel.demoWorld())))
        model.frame(0); model.frame(0.1); model.frame(0.2); model.frame(0.3)
        let now = model.clock.world.step
        #expect(now > 0)
        model.jumpBack()
        #expect(model.clock.world.step < now)
    }
}
