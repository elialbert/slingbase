import Foundation
import SlingCore
import Synchronization
import Testing
@testable import Slingbase

// MARK: Drag → Δv

struct ThrustMappingTests {
    @Test func zeroAndDeadZoneGiveNoThrust() {
        for style in ThrustStyle.allCases {
            #expect(ThrustMapping.deltaV(forDrag: .zero, style: style) == .zero)
            #expect(ThrustMapping.deltaV(forDrag: Vec2(ThrustMapping.deadZone, 0), style: style) == .zero)
            #expect(ThrustMapping.deltaV(forDrag: Vec2(3, -4), style: style) == .zero)
        }
    }

    @Test func directThrustsAlongTheDragAndSlingshotAgainstIt() {
        let drag = Vec2(60, 80)   // 100 pt, up and to the right
        let direct = ThrustMapping.deltaV(forDrag: drag, style: .direct)
        let sling = ThrustMapping.deltaV(forDrag: drag, style: .slingshot)
        #expect(direct.x > 0 && direct.y > 0)
        #expect(sling == direct * -1)
        // Same direction as the drag: cross product zero (to rounding), dot positive.
        #expect(abs(direct.x * drag.y - direct.y * drag.x) < 1e-9)
        let expected = ThrustMapping.maxDeltaV
            * Foundation.pow((100 - ThrustMapping.deadZone) / ThrustMapping.fullScale, ThrustMapping.exponent)
        #expect(abs(direct.length - expected) < 1e-9)
    }

    @Test func magnitudeGrowsWithDragAndCapsAtMax() {
        var last = 0.0
        for length in stride(from: ThrustMapping.deadZone + 1, through: 400, by: 7) {
            let dv = ThrustMapping.deltaV(forDrag: Vec2(0, -length), style: .direct).length
            // Past the cap the magnitude is constant; |direction·max| can differ in the last ulp.
            #expect(dv >= last - 1e-12)
            #expect(dv <= ThrustMapping.maxDeltaV + 1e-12)
            last = dv
        }
        let full = ThrustMapping.deadZone + ThrustMapping.fullScale
        #expect(abs(ThrustMapping.deltaV(forDrag: Vec2(full, 0), style: .direct).length - ThrustMapping.maxDeltaV) < 1e-12)
        #expect(abs(ThrustMapping.deltaV(forDrag: Vec2(1e9, 0), style: .slingshot).length - ThrustMapping.maxDeltaV) < 1e-9)
    }

    @Test func nonFiniteDragGivesNoThrust() {
        #expect(ThrustMapping.deltaV(forDrag: Vec2(.infinity, 0), style: .direct) == .zero)
        #expect(ThrustMapping.deltaV(forDrag: Vec2(.nan, 1), style: .slingshot) == .zero)
    }
}

// MARK: Preview == commit

@MainActor
struct PreviewCommitTests {
    static let ship = DemoSystem.shipInner

    static func makeTime(policy: Timeline.Policy = .init()) -> TimeControlsModel {
        TimeControlsModel(clock: SimClock(timeline: Timeline(initial: DemoSystem.makeWorld(), policy: policy)))
    }

    /// Plays frames until the clock has advanced at least `steps` steps.
    static func play(_ time: TimeControlsModel, steps: Int, from t0: Double = 100) -> Double {
        var t = t0
        let target = time.clock.world.step + steps
        time.frame(t)
        while time.clock.world.step < target {
            t += 1.0 / 120
            time.frame(t)
        }
        return t
    }

    /// Advances a copy of the clock's timeline (the authoritative run the
    /// clock performs) one step at a time and checks every sample bit for bit.
    static func expectRealRunMatches(_ preview: PreviewResult, timeline: Timeline) {
        var t = timeline
        // Already past the start: replay the committed log from there.
        if let first = preview.steps.first, t.step > first {
            let ok = t.rewind(to: first)
            #expect(ok)
        }
        var checked = 0
        for (k, step) in preview.steps.enumerated() {
            if step > t.step { t.advance(steps: step - t.step) }
            #expect(t.step == step)
            let real = t.world.body(preview.shipID)?.position
            #expect(real == preview.positions[k], "sample \(k) at step \(step)")
            checked += 1
        }
        #expect(checked == preview.steps.count)
        #expect(checked > 100)
    }

    static func waitForPreview(_ c: ImpulseController, _ time: TimeControlsModel) async throws -> PreviewResult {
        let deadline = ContinuousClock.now + .seconds(30)
        while ContinuousClock.now < deadline {
            if let p = c.preview(for: time.clock), p.startStep == time.clock.world.step, p.deltaV == c.deltaV(for: time.clock) {
                // The frame that draws it: this is what a release commits.
                return try #require(c.drawPreview(for: time.clock))
            }
            try await Task.sleep(for: .milliseconds(2))
        }
        Issue.record("no preview before the deadline")
        throw CancellationError()
    }

    static func controller() -> (ImpulseController, Counter) {
        let commits = Counter()
        return (ImpulseController(defaults: nil, onCommit: { commits.value += 1 }), commits)
    }

    @MainActor final class Counter { var value = 0 }

    @Test func committedPathEqualsPreviewExactly() async throws {
        // Snapshot interval 50: the real run crosses several snapshots.
        let time = Self.makeTime(policy: .init(snapshotInterval: 50))
        _ = Self.play(time, steps: 333)
        time.togglePause()  // paused: the preview and the commit are at the same step
        let (c, commits) = Self.controller()
        c.style = .direct
        #expect(c.begin(shipID: Self.ship, in: time.clock.world))
        c.move(to: Vec2(70, 40))
        c.frame(time.clock)
        let preview = try await Self.waitForPreview(c, time)
        #expect(preview.deltaV != .zero)

        let step = time.clock.world.step
        let dv = c.end(time: time)
        #expect(dv == preview.deltaV)
        #expect(commits.value == 1)
        #expect(time.clock.timeline.inputs.last
                == Impulse(shipID: Self.ship, deltaV: preview.deltaV, atStep: step, thrust: ThrustTuning.burn))
        Self.expectRealRunMatches(preview, timeline: time.clock.timeline)
    }

    static func waitForAfterglow(_ c: ImpulseController) async throws -> PreviewResult {
        let deadline = ContinuousClock.now + .seconds(30)
        while ContinuousClock.now < deadline {
            if let glow = c.afterglow { return glow.result }
            try await Task.sleep(for: .milliseconds(2))
        }
        Issue.record("no afterglow before the deadline")
        throw CancellationError()
    }

    /// Regression (PR7 review rounds 1–2, P1): the clock keeps running and
    /// the preview's computation is delayed, so the frames between request and
    /// release show an older preview, and the finger moves again just before
    /// lifting. What was last displayed must be exactly what is committed:
    /// replaying the committed log reproduces every displayed sample.
    @Test func lastDisplayedPathEqualsCommittedReplayWithDelayedComputation() async throws {
        let gate = DelayedCompute()
        let c = ImpulseController(defaults: nil, scheduler: PreviewScheduler(compute: { try gate.run($0) }),
                                  onCommit: {})
        c.style = .direct
        let time = Self.makeTime(policy: .init(snapshotInterval: 50))
        var t = Self.play(time, steps: 130)
        #expect(c.begin(shipID: Self.ship, in: time.clock.world))
        c.move(to: Vec2(60, -70))
        c.frame(time.clock)
        let start = time.clock.world.step
        // Two frames pass while the first preview is still computing.
        while time.clock.world.step < start + 2 {
            t += 1.0 / 120
            time.frame(t)
            c.frame(time.clock)
        }
        #expect(c.preview(for: time.clock) == nil)           // nothing valid yet
        gate.openFirst()
        try await PreviewSchedulerTests.waitUntil("first preview") { c.scheduler.latest?.startStep == start }
        let shown = try #require(c.drawPreview(for: time.clock))  // what the scene draws now
        #expect(shown.applyStep > time.clock.world.step - 1)
        #expect(shown.applyStep >= start + 2)                 // aimed ahead: still valid
        // The finger moves once more and lifts before that vector is computed.
        c.move(to: Vec2(-90, 20))
        let dv = c.end(time: time)
        #expect(dv == shown.deltaV)
        #expect(time.clock.timeline.inputs.last
                == Impulse(shipID: Self.ship, deltaV: shown.deltaV, atStep: shown.applyStep, thrust: ThrustTuning.burn))
        #expect(c.afterglow?.result == shown)
        // Play on past the impulse, then replay the committed log from the
        // preview's start and compare every displayed sample.
        _ = Self.play(time, steps: 30, from: t + 1)
        Self.expectRealRunMatches(shown, timeline: time.clock.timeline)
    }

    /// Once the world has passed a preview's impulse step it is no longer
    /// shown or committed; a release then commits the finger's vector now
    /// and shows that request's own path once computed.
    @Test func previewExpiresOnceTheWorldPassesItsImpulseStep() async throws {
        let time = Self.makeTime()
        var t = Self.play(time, steps: 60)
        let (c, commits) = Self.controller()
        #expect(c.begin(shipID: Self.ship, in: time.clock.world))
        c.move(to: Vec2(0, 120))
        c.frame(time.clock)
        let old = try await Self.waitForPreview(c, time)
        while time.clock.world.step <= old.applyStep {      // no new requests meanwhile
            t += 1.0 / 120
            time.frame(t)
        }
        #expect(c.preview(for: time.clock) == nil)
        time.togglePause()
        let step = time.clock.world.step
        let dv = try #require(c.end(time: time))
        #expect(commits.value == 1)
        #expect(time.clock.timeline.inputs.last
                == Impulse(shipID: Self.ship, deltaV: dv, atStep: step, thrust: ThrustTuning.burn))
        #expect(c.afterglow == nil)                          // never the expired one
        let glow = try await Self.waitForAfterglow(c)
        #expect(glow.startStep == step && glow.applyStep == step && glow.deltaV == dv)
        Self.expectRealRunMatches(glow, timeline: time.clock.timeline)
    }

    /// Regression (PR7 review round 3, P1): a newer result lands after the
    /// scene drew a preview but before the finger lifts. The release commits
    /// the drawn preview, not the newer one nobody saw.
    @Test func resultLandingBetweenDrawAndReleaseIsNotCommitted() async throws {
        let gate = CountingGate()
        let c = ImpulseController(defaults: nil, scheduler: PreviewScheduler(compute: { try gate.run($0) }),
                                  onCommit: {})
        c.style = .direct
        let time = Self.makeTime()
        _ = Self.play(time, steps: 80)
        time.togglePause()
        #expect(c.begin(shipID: Self.ship, in: time.clock.world))
        c.move(to: Vec2(50, 50))
        c.frame(time.clock)
        gate.allow(1)
        let drawnA = try await Self.waitForPreview(c, time)       // drawn by a frame
        c.move(to: Vec2(-80, 140))
        c.frame(time.clock)                                        // B requested…
        gate.allow(2)
        try await PreviewSchedulerTests.waitUntil("B lands") { c.scheduler.latest?.deltaV == c.deltaV(for: time.clock) }
        let b = try #require(c.preview(for: time.clock))           // …valid, but never drawn
        #expect(b.deltaV != drawnA.deltaV)
        let dv = c.end(time: time)
        #expect(dv == drawnA.deltaV)
        #expect(time.clock.timeline.inputs.last
                == Impulse(shipID: Self.ship, deltaV: drawnA.deltaV, atStep: drawnA.applyStep, thrust: ThrustTuning.burn))
        #expect(c.afterglow?.result == drawnA)
        Self.expectRealRunMatches(drawnA, timeline: time.clock.timeline)
    }

    /// Regression (PR7 review round 3, P1): after a rewind the preview leaves
    /// out the abandoned future (a commit drops it), but playback still runs
    /// it until then. Advancing across a logged input between the preview
    /// and the release must invalidate the preview; the release then commits
    /// what really happens and shows that path.
    @Test func crossingALoggedInputAfterRewindInvalidatesThePreview() async throws {
        let time = Self.makeTime(policy: .init(snapshotInterval: 50))
        var t = Self.play(time, steps: 100)
        try time.commit(shipID: Self.ship, deltaV: Vec2(2, -1))       // the logged future, at P
        let p = time.clock.world.step
        t = Self.play(time, steps: 60, from: t + 1.0 / 120)
        // Scrub back to just before P, one step per frame.
        time.beginRewind()
        while time.clock.world.step > p - 2 {
            t += 1.0 / 480
            time.frame(t)
        }
        time.endRewind()
        let start = time.clock.world.step
        #expect(start < p && start >= p - 3)
        let (c, _) = Self.controller()
        c.style = .direct
        #expect(c.begin(shipID: Self.ship, in: time.clock.world))
        c.move(to: Vec2(0, 110))
        c.frame(time.clock)
        let shown = try await Self.waitForPreview(c, time)
        #expect(shown.key.keptInputs.isEmpty)                         // abandoned future left out
        #expect(shown.applyStep > p)                                  // aimed past P
        // Play across P (still before the preview's impulse step), a
        // quarter step per frame so no frame overshoots.
        while time.clock.world.step <= p {
            t += 1.0 / 480
            time.frame(t)
        }
        #expect(time.clock.world.step <= shown.applyStep)
        #expect(c.preview(for: time.clock) == nil)                    // crossed a logged input
        time.togglePause()
        let step = time.clock.world.step
        let dv = try #require(c.end(time: time))
        #expect(time.clock.timeline.inputs.last
                == Impulse(shipID: Self.ship, deltaV: dv, atStep: step, thrust: ThrustTuning.burn))
        #expect(time.clock.timeline.inputs.contains { $0.atStep == p })   // P happened and stays
        let glow = try await Self.waitForAfterglow(c)
        #expect(glow.startStep == step)
        Self.expectRealRunMatches(glow, timeline: time.clock.timeline)
    }

    /// Regression (PR7 review round 4, P1): commit A at step P, rewind to
    /// P − 1, preview (which leaves A out: a commit below the furthest step
    /// would drop it), then play back to P. A commit there keeps A, so the
    /// preview no longer describes the committed run and must be invalid.
    @Test func arrivingAtTheHorizonWithAnUnconsumedInputInvalidatesThePreview() async throws {
        let time = Self.makeTime(policy: .init(snapshotInterval: 50))
        var t = Self.play(time, steps: 100)
        time.togglePause()
        let p = time.clock.world.step
        let a = Impulse(shipID: DemoSystem.shipOuter, deltaV: Vec2(1.5, 0.5), atStep: p)
        try time.commit(shipID: a.shipID, deltaV: a.deltaV)
        time.beginRewind()
        while time.clock.world.step >= p {
            t += 1.0 / 480
            time.frame(t)
        }
        time.endRewind()
        time.togglePause()                                         // running again
        #expect(time.clock.world.step == p - 1)
        let (c, _) = Self.controller()
        c.style = .direct
        #expect(c.begin(shipID: Self.ship, in: time.clock.world))
        c.move(to: Vec2(90, 30))
        c.frame(time.clock)
        let shown = try await Self.waitForPreview(c, time)
        #expect(shown.key.keptInputs.isEmpty && shown.applyStep > p)
        while time.clock.world.step < p {
            t += 1.0 / 480
            time.frame(t)
        }
        #expect(time.clock.world.step == p)
        #expect(time.clock.timeline.inputsKeptByCommit == [a])    // a commit now keeps A
        #expect(c.preview(for: time.clock) == nil)
        time.togglePause()
        let dv = try #require(c.end(time: time))
        #expect(time.clock.timeline.inputs == [a, Impulse(shipID: Self.ship, deltaV: dv, atStep: p, thrust: ThrustTuning.burn)])
        let glow = try await Self.waitForAfterglow(c)
        #expect(glow.key.keptInputs == [a])
        Self.expectRealRunMatches(glow, timeline: time.clock.timeline)
    }

    /// Regression (PR7 review round 4, P2): a pending logged impulse for a
    /// ship that has since crashed must not abort the preview of another
    /// ship (playback skips it; so does prediction).
    @Test func pendingImpulseForACrashedShipDoesNotBreakAnotherShipsPreview() async throws {
        let star = Body.massive(id: BodyID(1), position: .zero, mass: 1000, radius: 5, pinned: true)
        let doomed = Body.ship(id: BodyID(2), position: Vec2(12, 0), velocity: Vec2(-30, 0))
        let orbit = Scenario.circularOrbit(around: star, radius: 100)
        let other = Body.ship(id: BodyID(3), position: orbit.position, velocity: orbit.velocity)
        let world = try World(bodies: [star, doomed, other])
        let time = TimeControlsModel(clock: SimClock(timeline: Timeline(initial: world)))
        try time.commit(shipID: BodyID(2), deltaV: Vec2(0, 5), atStep: 200)    // pending, far ahead
        var t = 10.0
        time.frame(t)
        while ImpulseController.canThrust(BodyID(2), in: time.clock.world) {
            t += 1.0 / 120
            time.frame(t)
        }
        time.togglePause()
        #expect(time.clock.world.step < 200)
        #expect(time.clock.previewBase.inputs.map(\.atStep) == [200])        // still logged
        let (c, _) = Self.controller()
        #expect(c.begin(shipID: BodyID(3), in: time.clock.world))
        c.move(to: Vec2(70, 0))
        c.frame(time.clock)
        let shown = try await Self.waitForPreview(c, time)
        let dv = try #require(c.end(time: time))
        #expect(dv == shown.deltaV)
        Self.expectRealRunMatches(shown, timeline: time.clock.timeline)
    }

    /// Regression (PR7 review round 2, P2): the ship crashes mid-drag. The
    /// interaction ends at once (no preview, no tether), and nothing commits.
    @Test func crashDuringDragCancelsTheInteraction() async throws {
        let star = Body.massive(id: BodyID(1), position: .zero, mass: 1000, radius: 5, pinned: true)
        let ship = Body.ship(id: BodyID(2), position: Vec2(12, 0), velocity: Vec2(-30, 0))
        let time = TimeControlsModel(clock: SimClock(timeline: Timeline(initial: try World(bodies: [star, ship]))))
        let (c, commits) = Self.controller()
        #expect(c.begin(shipID: BodyID(2), in: time.clock.world))
        c.move(to: Vec2(100, 0))
        var t = 50.0
        time.frame(t)
        c.frame(time.clock)
        let deadline = time.clock.world.step + 120
        while ImpulseController.canThrust(BodyID(2), in: time.clock.world), time.clock.world.step < deadline {
            t += 1.0 / 120
            time.frame(t)
            c.frame(time.clock)
        }
        #expect(!ImpulseController.canThrust(BodyID(2), in: time.clock.world))   // it crashed
        #expect(c.drag == nil)
        #expect(c.preview(for: time.clock) == nil)
        #expect(c.end(time: time) == nil)
        #expect(commits.value == 0)
        #expect(time.clock.timeline.inputs.isEmpty)
    }

    @Test func previewIncludesEarlierCommitsAtTheSameStep() throws {
        let time = Self.makeTime()
        _ = Self.play(time, steps: 200)
        time.togglePause()
        try time.commit(shipID: Self.ship, deltaV: Vec2(1.5, -0.5))
        try time.commit(shipID: DemoSystem.shipOuter, deltaV: Vec2(-2, 0))
        let base = time.clock.previewBase
        #expect(base.inputs.count == 2)
        let candidate = Impulse(shipID: Self.ship, deltaV: Vec2(-0.7, 2.2), atStep: base.world.step)
        let preview = try PreviewResult.compute(PreviewRequest(world: base.world, keptInputs: base.inputs,
                                                               candidate: candidate, revision: base.revision,
                                                               horizonSteps: 1_200, sampleEvery: 3))
        try time.commit(shipID: Self.ship, deltaV: candidate.deltaV)
        Self.expectRealRunMatches(preview, timeline: time.clock.timeline)
    }

    @Test func previewAfterRewindIgnoresTheAbandonedFuture() throws {
        let time = Self.makeTime(policy: .init(snapshotInterval: 60))
        _ = Self.play(time, steps: 100)
        try time.commit(shipID: Self.ship, deltaV: Vec2(0, 3))   // at ~100
        let t = Self.play(time, steps: 600, from: 500)
        try time.commit(shipID: Self.ship, deltaV: Vec2(4, 0))   // at ~700: will be abandoned
        let abandonedAt = time.clock.world.step
        _ = Self.play(time, steps: 50, from: t + 1)
        time.jumpBack()                                          // 600 steps back, to ~150
        #expect(time.clock.world.step < abandonedAt && time.clock.world.step > 100)
        let base = time.clock.previewBase
        #expect(base.inputs.isEmpty)
        let candidate = Impulse(shipID: Self.ship, deltaV: Vec2(-1, 1), atStep: base.world.step)
        let preview = try PreviewResult.compute(PreviewRequest(world: base.world, keptInputs: base.inputs,
                                                               candidate: candidate, revision: base.revision,
                                                               horizonSteps: 600, sampleEvery: 5))
        try time.commit(shipID: Self.ship, deltaV: candidate.deltaV)
        Self.expectRealRunMatches(preview, timeline: time.clock.timeline)
    }

    @Test func undoRemovesTheCommittedImpulse() async throws {
        let time = Self.makeTime()
        _ = Self.play(time, steps: 150)
        time.togglePause()
        let before = time.clock.world
        let (c, _) = Self.controller()
        #expect(c.begin(shipID: Self.ship, in: time.clock.world))
        c.move(to: Vec2(-120, 30))
        #expect(c.end(time: time) != nil)
        #expect(time.canUndo)
        time.togglePause()
        let t = Self.play(time, steps: 240)
        var reference = before
        try reference.advance(to: time.clock.world.step)
        #expect(time.clock.world != reference)
        time.undo()
        #expect(time.clock.world == reference)
        #expect(!time.canUndo)
        _ = t
    }

    @Test func zeroLengthAndCancelledDragsCommitNothing() {
        let time = Self.makeTime()
        let (c, commits) = Self.controller()
        #expect(c.begin(shipID: Self.ship, in: time.clock.world))
        c.move(to: Vec2(2, -3))   // inside the dead zone
        #expect(c.end(time: time) == nil)
        #expect(c.begin(shipID: Self.ship, in: time.clock.world))
        c.move(to: Vec2(150, 0))
        c.cancel()
        #expect(c.end(time: time) == nil)
        #expect(commits.value == 0)
        #expect(time.clock.timeline.inputs.isEmpty)
        #expect(c.drag == nil)
    }

    @Test func onlyLiveShipsCanBeAimed() throws {
        let time = Self.makeTime()
        let (c, _) = Self.controller()
        #expect(!c.begin(shipID: DemoSystem.atlas, in: time.clock.world))
        #expect(!c.begin(shipID: BodyID(999), in: time.clock.world))
        let star = Body.massive(id: BodyID(1), position: .zero, mass: 1000, radius: 5, pinned: true)
        let crashed = try World(bodies: [star, .ship(id: BodyID(2), position: Vec2(1, 0))])
        var w = crashed
        try w.advance(steps: 1)
        #expect(!c.begin(shipID: BodyID(2), in: w))
        #expect(c.drag == nil)
    }

    @Test func previewStopsAtACrashAndMarksIt() throws {
        let time = Self.makeTime()
        let base = time.clock.previewBase
        let ship = try #require(base.world.body(Self.ship))
        // Cancel the orbital velocity and push straight at the star.
        let toStar = ship.position * (-1 / ship.position.length)
        let candidate = Impulse(shipID: Self.ship, deltaV: ship.velocity * -1 + toStar * 20, atStep: base.world.step)
        let p = try PreviewResult.compute(PreviewRequest(world: base.world, keptInputs: [], candidate: candidate,
                                                         revision: base.revision))
        let hit = try #require(p.markers.first { $0.kind == .collision })
        #expect(hit.body == DemoSystem.star)
        #expect(p.steps.count < PreviewTuning.horizonSteps / PreviewTuning.sampleEvery + 1)
        #expect(p.steps.last.map { $0 >= hit.step && $0 < hit.step + PreviewTuning.sampleEvery } == true)
        #expect(p.positions.count == p.steps.count)
    }

    @Test func styleIsPersisted() throws {
        let suite = "slingbase.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let a = ImpulseController(defaults: defaults, onCommit: {})
        #expect(a.style == ThrustStyle.defaultStyle)
        a.style = a.style.toggled
        let b = ImpulseController(defaults: defaults, onCommit: {})
        #expect(b.style == a.style)
    }
}

// MARK: Scheduling and stale work

/// A stand-in for the engine run that blocks until released, so tests can
/// hold a computation "in flight".
final class GatedCompute: Sendable {
    private struct State {
        var open = false
        var started: [Int] = []
        var finished: [Int] = []
        var sawCancellation = false
    }
    private let state = Mutex(State())

    var started: [Int] { state.withLock { $0.started } }
    var finished: [Int] { state.withLock { $0.finished } }
    var sawCancellation: Bool { state.withLock { $0.sawCancellation } }
    func open() { state.withLock { $0.open = true } }

    /// Request steps identify requests. Waits (deadline 10 s) for `open()`.
    func run(_ r: PreviewRequest) throws -> PreviewResult {
        state.withLock { $0.started.append(r.candidate.atStep) }
        let deadline = Date().addingTimeInterval(10)
        while !state.withLock({ $0.open }), Date() < deadline {
            if Task.isCancelled {
                state.withLock { $0.sawCancellation = true; $0.finished.append(r.candidate.atStep) }
                throw CancellationError()
            }
            Thread.sleep(forTimeInterval: 0.001)
        }
        state.withLock { $0.finished.append(r.candidate.atStep) }
        return PreviewResult(key: r.key, steps: [r.candidate.atStep], positions: [.zero], markers: [])
    }
}

/// The real engine run, held back: the first request waits until
/// `openFirst()`; later ones wait until cancelled (deadline 10 s each).
final class DelayedCompute: Sendable {
    private let state = Mutex((firstOpen: false, calls: 0))
    func openFirst() { state.withLock { $0.firstOpen = true } }

    func run(_ r: PreviewRequest) throws -> PreviewResult {
        let n = state.withLock { s -> Int in s.calls += 1; return s.calls }
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if n == 1, state.withLock({ $0.firstOpen }) { return try PreviewResult.compute(r) }
            if Task.isCancelled { throw CancellationError() }
            Thread.sleep(forTimeInterval: 0.001)
        }
        throw CancellationError()
    }
}

/// The real engine run, released call by call: call n waits until
/// `allow(n)` (deadline 10 s), or throws when cancelled.
final class CountingGate: Sendable {
    private let state = Mutex((allowed: 0, calls: 0))
    func allow(_ n: Int) { state.withLock { $0.allowed = max($0.allowed, n) } }

    func run(_ r: PreviewRequest) throws -> PreviewResult {
        let n = state.withLock { s -> Int in s.calls += 1; return s.calls }
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if state.withLock({ $0.allowed >= n }) { return try PreviewResult.compute(r) }
            if Task.isCancelled { throw CancellationError() }
            Thread.sleep(forTimeInterval: 0.001)
        }
        throw CancellationError()
    }
}

@MainActor
struct PreviewSchedulerTests {
    static let world = DemoSystem.makeWorld()

    static func request(step: Int, dv: Double = 1) -> PreviewRequest {
        PreviewRequest(world: world, keptInputs: [],
                       candidate: Impulse(shipID: DemoSystem.shipInner, deltaV: Vec2(dv, 0), atStep: step),
                       revision: 0)
    }

    static func waitUntil(_ what: String, _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while !condition() {
            guard ContinuousClock.now < deadline else {
                Issue.record("timed out waiting for \(what)")
                return
            }
            try await Task.sleep(for: .milliseconds(1))
        }
    }

    @Test func newestRequestWinsAndSupersededOnesAreNeverComputed() async throws {
        let gate = GatedCompute()
        let s = PreviewScheduler(compute: { try gate.run($0) })
        var delivered: [Int] = []
        s.onResult = { delivered.append($0.startStep) }
        s.submit(Self.request(step: 1))
        try await Self.waitUntil("first run to start") { gate.started == [1] }
        s.submit(Self.request(step: 2))
        s.submit(Self.request(step: 3))   // replaces 2 in the pending slot
        #expect(s.droppedCount == 1)
        gate.open()
        try await Self.waitUntil("both results") { delivered.count == 2 }
        #expect(delivered == [1, 3])
        #expect(gate.started == [1, 3])
        #expect(s.latest?.startStep == 3)
        #expect(!s.isBusy)
    }

    @Test func cancelStopsTheRunAndDropsItsResult() async throws {
        let gate = GatedCompute()
        let s = PreviewScheduler(compute: { try gate.run($0) })
        var delivered = 0
        s.onResult = { _ in delivered += 1 }
        s.submit(Self.request(step: 7))
        try await Self.waitUntil("run to start") { gate.started == [7] }
        s.submit(Self.request(step: 8))   // pending
        s.cancel()
        #expect(s.latest == nil)
        #expect(!s.isBusy)
        try await Self.waitUntil("cancelled run to stop") { gate.finished == [7] }
        #expect(gate.sawCancellation)
        // A fresh request after the cancel still works, and nothing stale lands.
        gate.open()
        s.submit(Self.request(step: 9))
        try await Self.waitUntil("fresh result") { s.latest != nil }
        #expect(s.latest?.startStep == 9)
        #expect(delivered == 1)
        #expect(gate.started == [7, 9])   // 8 was never computed
    }

    @Test func identicalRequestIsNotRecomputed() async throws {
        let gate = GatedCompute()
        gate.open()
        let s = PreviewScheduler(compute: { try gate.run($0) })
        s.submit(Self.request(step: 4))
        try await Self.waitUntil("result") { s.latest != nil }
        s.submit(Self.request(step: 4))
        #expect(!s.isBusy)
        s.submit(Self.request(step: 4, dv: 2))
        try await Self.waitUntil("second result") { s.computedCount == 2 }
        #expect(gate.started == [4, 4])
    }

    @Test func staleRevisionIsNotShown() async throws {
        let time = PreviewCommitTests.makeTime()
        _ = PreviewCommitTests.play(time, steps: 400)
        let c = ImpulseController(defaults: nil, onCommit: {})
        #expect(c.begin(shipID: DemoSystem.shipInner, in: time.clock.world))
        c.move(to: Vec2(80, 0))
        c.frame(time.clock)
        try await Self.waitUntil("preview") { c.scheduler.latest != nil }
        #expect(c.preview(for: time.clock) != nil)
        time.jumpBack()   // rewind bumps the revision
        #expect(c.preview(for: time.clock) == nil)
    }
}

// MARK: Scene

@MainActor
struct ImpulseSceneTests {
    @Test func dragOnSelectedShipAimsElsewherePans() throws {
        let scene = SystemSceneTests.makeScene()
        scene.renderForTesting()
        let world = scene.time.clock.world
        let i = try #require(world.index(of: DemoSystem.shipInner))
        let ship = scene.screenPositionsForTesting[i]
        #expect(!scene.grabsSelectedShip(at: ship))      // nothing selected yet
        scene.select(DemoSystem.shipInner)
        #expect(scene.grabsSelectedShip(at: ship + Vec2(20, -15)))
        #expect(!scene.grabsSelectedShip(at: ship + Vec2(120, 0)))
        scene.select(DemoSystem.atlas)                    // planets can't be thrust
        let j = try #require(world.index(of: DemoSystem.atlas))
        #expect(!scene.grabsSelectedShip(at: scene.screenPositionsForTesting[j]))
    }

    /// Regression (PR7 review P2): the touch-down decision wins when known;
    /// a fresh hit test is only the fallback when there was none.
    @Test func touchDownDecisionWinsOverTheStartPoint() throws {
        let scene = SystemSceneTests.makeScene()
        scene.renderForTesting()
        scene.select(DemoSystem.shipInner)
        let i = try #require(scene.time.clock.world.index(of: DemoSystem.shipInner))
        let ship = scene.screenPositionsForTesting[i]
        let far = ship + Vec2(200, 0)
        scene.noteTouchDown(at: far)                         // touched empty space…
        #expect(!scene.dragAimsImpulse(startingAt: ship))    // …so it pans, even if the ship is at the start now
        scene.noteTouchDown(at: ship)                        // touched the ship…
        #expect(scene.dragAimsImpulse(startingAt: far))      // …so it aims, even if the ship moved away
        // Unknown (no touch-down seen; the last decision was consumed): hit test.
        #expect(scene.dragAimsImpulse(startingAt: ship))
        #expect(!scene.dragAimsImpulse(startingAt: far))
    }

    @Test func previewIsDrawnFromTheShipWhileAiming() async throws {
        let scene = SystemSceneTests.makeScene()
        scene.update(10)
        scene.select(DemoSystem.shipInner)
        scene.time.togglePause()
        #expect(scene.impulse.begin(shipID: DemoSystem.shipInner, in: scene.time.clock.world))
        scene.impulse.move(to: Vec2(0, 90))
        scene.update(10 + 1.0 / 120)   // submits the preview request
        try await PreviewSchedulerTests.waitUntil("preview") { scene.impulse.scheduler.latest != nil }
        scene.update(10 + 2.0 / 120)
        let dots = scene.predictionDotsForTesting
        #expect(dots.count > 20)
        let i = try #require(scene.time.clock.world.index(of: DemoSystem.shipInner))
        let ship = scene.screenPositionsForTesting[i]
        #expect(dots.first.map { ($0 - ship).length < 2 * PredictionRenderer.Look.dotSpacing } == true)
        // Selecting something else abandons the drag and the preview.
        scene.select(DemoSystem.atlas)
        #expect(scene.impulse.drag == nil)
        scene.update(10 + 3.0 / 120)
        #expect(scene.predictionDotsForTesting.isEmpty)
    }
}

// MARK: Renderer bounds

@MainActor
struct PredictionRendererTests {
    /// A straight path along +x: `count` samples `stepLength` world units apart.
    static func straightPath(count: Int, stepLength: Double) -> PreviewResult {
        let key = PreviewKey(candidate: Impulse(shipID: BodyID(1), deltaV: .zero, atStep: 0), keptInputs: [],
                             revision: 0, inputVersion: 0, horizonSteps: count - 1, sampleEvery: 1)
        return PreviewResult(key: key, steps: Array(0..<count),
                             positions: (0..<count).map { Vec2(Double($0) * stepLength, 0) }, markers: [])
    }

    /// Regression (PR7 review P2): huge off-screen spans cost nothing per dot,
    /// and the dots that are drawn stay on the path's spacing rhythm.
    @Test func offScreenSpansAreClippedAndKeepTheRhythm() {
        let renderer = PredictionRenderer()
        let spacing = PredictionRenderer.Look.dotSpacing
        // Zoomed far in: each segment is 10 000 points long, the view 400 wide.
        let cam = Camera(center: Vec2(25_000 / 80.0, 0), scale: 80)
        let result = Self.straightPath(count: 40, stepLength: 125)
        let clock = ContinuousClock()
        let elapsed = clock.measure {
            renderer.update(path: .init(result: result, currentStep: 0, head: cam.worldToScreen(.zero)), tether: nil,
                            viewSize: CGSize(width: 400, height: 800)) { p, _ in cam.worldToScreen(p) }
        }
        let dots = renderer.dotPositions
        let halfW = 200 + PredictionRenderer.Look.cullMargin
        #expect(!dots.isEmpty)
        #expect(Double(dots.count) <= (2 * halfW) / spacing + 1)
        #expect(dots.allSatisfy { abs($0.x) <= halfW + 1e-6 && abs($0.y) < 1e-6 })
        // On the rhythm: distance from the head is spacing/2 + n·spacing.
        let head = cam.worldToScreen(.zero)
        for p in dots {
            let along = (p.x - head.x - spacing / 2) / spacing
            #expect(abs(along - along.rounded()) < 1e-6)
        }
        // Without clipping this walk would visit ~57 000 dots; it must be quick.
        #expect(elapsed < .milliseconds(50))
    }

    @Test func clipKeepsOnlyTheVisibleSpan() {
        let span = PredictionRenderer.clip(Vec2(-300, 0), Vec2(600, 0), halfW: 100, halfH: 100)
        #expect(span.map { abs($0.0 - 1.0 / 3) < 1e-12 && abs($0.1 - 2.0 / 3) < 1e-12 } == true)
        #expect(PredictionRenderer.clip(Vec2(-300, 150), Vec2(600, 0), halfW: 100, halfH: 100) == nil)
        #expect(PredictionRenderer.clip(Vec2(0, 0), Vec2(10, 10), halfW: 100, halfH: 100).map { $0 == (0, 1) } == true)
    }
}
