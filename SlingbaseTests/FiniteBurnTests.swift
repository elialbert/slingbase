import Foundation
import SlingCore
import Testing
@testable import Slingbase

/// Finite burns in the app (ticket 0013): the one-burn-at-a-time policy, the
/// timeline's rewind and undo mid-burn, the preview of the burn arc and the
/// gesture's commit path.
@MainActor
struct FiniteBurnTests {
    static let ship = DemoSystem.shipInner
    static let other = DemoSystem.shipOuter
    static let burn = ThrustTuning.burn
    static let dt = DemoSystem.config.dt

    /// Steps a burn of `deltaV` lasts at the app's acceleration.
    static func steps(_ deltaV: Vec2) -> Int {
        Impulse(shipID: ship, deltaV: deltaV, atStep: 0, thrust: burn).burnSteps(dt: dt)
    }

    // MARK: Overlap policy (timeline)

    @Test func pendingBurnBlocksEveryLaterCommitForThatShip() throws {
        var tl = Timeline(initial: DemoSystem.makeWorld())
        tl.advance(steps: 10)
        let dv = Vec2(3, 0)
        // Aimed ahead, like a release during the preview lead: not in the
        // world yet, only in the log.
        try tl.commit(shipID: Self.ship, deltaV: dv, atStep: 15, thrust: Self.burn)
        let end = 15 + Self.steps(dv)
        #expect(tl.world.activeBurn(for: Self.ship) == nil)
        #expect(tl.burnEnd(for: Self.ship) == end)
        // Pending / pending: before it, inside it, or queued after it.
        for at in [10, 20, end, end + 100] {
            #expect(throws: SimError.burnOverlap(Self.ship)) {
                try tl.commit(shipID: Self.ship, deltaV: Vec2(0, 1), atStep: at, thrust: Self.burn)
            }
        }
        // An instant impulse for that ship waits too; another ship doesn't.
        #expect(throws: SimError.burnOverlap(Self.ship)) { try tl.commit(shipID: Self.ship, deltaV: Vec2(0, 1)) }
        try tl.commit(shipID: Self.other, deltaV: Vec2(0, 1), thrust: Self.burn)
        #expect(tl.inputs.count == 2)
    }

    @Test func activeBurnBlocksCommitsUntilItEnds() throws {
        var tl = Timeline(initial: DemoSystem.makeWorld())
        let dv = Vec2(-2, 2)
        try tl.commit(shipID: Self.ship, deltaV: dv, thrust: Self.burn)
        let end = Self.steps(dv)
        tl.advance(steps: 20)
        // Pending / active.
        #expect(tl.world.activeBurn(for: Self.ship)?.endStep == end)
        #expect(throws: SimError.burnOverlap(Self.ship)) {
            try tl.commit(shipID: Self.ship, deltaV: Vec2(1, 0), thrust: Self.burn)
        }
        tl.advance(steps: end - 1 - tl.step)
        #expect(throws: SimError.burnOverlap(Self.ship)) {
            try tl.commit(shipID: Self.ship, deltaV: Vec2(1, 0), thrust: Self.burn)
        }
        tl.advance(steps: 1)
        #expect(tl.world.activeBurn(for: Self.ship) == nil)
        #expect(tl.burnEnd(for: Self.ship) == nil)
        try tl.commit(shipID: Self.ship, deltaV: Vec2(1, 0), thrust: Self.burn)
    }

    // MARK: Rewind and undo mid-burn

    @Test func rewindAndUndoMidBurnAreExact() throws {
        let initial = DemoSystem.makeWorld()
        var tl = Timeline(initial: initial, policy: .init(snapshotInterval: 50))
        tl.advance(steps: 20)
        let dv = Vec2(0, -12)
        try tl.commit(shipID: Self.ship, deltaV: dv, thrust: Self.burn)
        let end = 20 + Self.steps(dv)
        tl.advance(steps: end + 200 - tl.step)
        let final = tl.world

        // The engine run with the same burn, stopped mid-burn.
        let mid = 20 + (end - 20) / 2 + 7   // not on a snapshot boundary
        let burnInput = Impulse(shipID: Self.ship, deltaV: dv, atStep: 20, thrust: Self.burn)
        let reference = try World.replay(from: initial, inputs: [burnInput], to: mid)
        #expect(reference.activeBurn(for: Self.ship) != nil)

        // Rewind into the burn: exactly the mid-burn state, then the same future.
        let ok1 = tl.rewind(to: mid)
        #expect(ok1)
        #expect(tl.world == reference)
        tl.advance(steps: final.step - mid)
        #expect(tl.world == final)

        // Undo from mid-burn: the run that never burned.
        let ok2 = tl.rewind(to: mid)
        #expect(ok2)
        let ok3 = tl.undo()
        #expect(ok3)
        #expect(tl.world == (try World.replay(from: initial, inputs: [], to: mid)))
        #expect(tl.world.activeBurns.isEmpty)
    }

    @Test func undoWhileBurningLive() throws {
        let initial = DemoSystem.makeWorld()
        var tl = Timeline(initial: initial, policy: .init(snapshotInterval: 40))
        tl.advance(steps: 33)
        try tl.commit(shipID: Self.ship, deltaV: Vec2(9, 4), thrust: Self.burn)
        tl.advance(steps: 61)   // crosses a snapshot mid-burn
        #expect(tl.world.activeBurn(for: Self.ship) != nil)
        let ok4 = tl.undo()
        #expect(ok4)
        #expect(tl.world == (try World.replay(from: initial, inputs: [], to: 94)))
    }

    @Test func commitAfterRewindIntoABurnKeepsTheStartedBurn() throws {
        let initial = DemoSystem.makeWorld()
        var tl = Timeline(initial: initial, policy: .init(snapshotInterval: 50))
        let dv = Vec2(6, 0)
        try tl.commit(shipID: Self.ship, deltaV: dv, thrust: Self.burn)
        tl.advance(steps: 300)
        let rewound = tl.rewind(to: 40)                           // mid-burn (it lasts 90 steps)
        #expect(rewound)
        // Same ship: its burn is running in the world, so the commit is refused.
        #expect(throws: SimError.burnOverlap(Self.ship)) {
            try tl.commit(shipID: Self.ship, deltaV: Vec2(0, 1), thrust: Self.burn)
        }
        // Another ship: the alternative future; the started burn carries on.
        try tl.commit(shipID: Self.other, deltaV: Vec2(0, 1), thrust: Self.burn)
        tl.advance(steps: 260)
        let inputs = [Impulse(shipID: Self.ship, deltaV: dv, atStep: 0, thrust: Self.burn),
                      Impulse(shipID: Self.other, deltaV: Vec2(0, 1), atStep: 40, thrust: Self.burn)]
        #expect(tl.world == (try World.replay(from: initial, inputs: inputs, to: 300)))
    }

    // MARK: Pause and speed changes

    @Test func pauseAndSpeedChangesDuringABurnDontChangeIt() throws {
        let initial = DemoSystem.makeWorld()
        let time = TimeControlsModel(clock: SimClock(timeline: Timeline(initial: initial)))
        let dv = Vec2(-5, 11)
        try time.commit(shipID: Self.ship, deltaV: dv, atStep: 3, thrust: Self.burn)
        var t = 1.0
        time.frame(t)
        func frames(_ n: Int) { for _ in 0..<n { t += 1.0 / 60; time.frame(t) } }
        frames(10)
        time.faster(); time.faster()          // 4×
        frames(7)
        time.togglePause()
        frames(20)                            // paused mid-burn: nothing moves
        let paused = time.clock.world
        #expect(paused.activeBurn(for: Self.ship) != nil)
        frames(5)
        #expect(time.clock.world == paused)
        time.togglePause()
        time.slower(); time.slower(); time.slower()   // ½×
        frames(40)
        time.faster(); time.faster(); time.faster(); time.faster()  // 8×
        frames(30)
        let step = time.clock.world.step
        #expect(step > 3 + Self.steps(dv))    // the burn is over
        let burnInput = Impulse(shipID: Self.ship, deltaV: dv, atStep: 3, thrust: Self.burn)
        #expect(time.clock.world == (try World.replay(from: initial, inputs: [burnInput], to: step)))
    }

    // MARK: Preview and gesture

    @Test func previewDrawsTheBurnArcAndMatchesTheCommittedRun() async throws {
        let time = PreviewCommitTests.makeTime(policy: .init(snapshotInterval: 50))
        _ = PreviewCommitTests.play(time, steps: 120)
        time.togglePause()
        let (c, commits) = PreviewCommitTests.controller()
        c.style = .direct
        #expect(c.thrust == Self.burn)                            // the app default
        #expect(c.begin(shipID: Self.ship, in: time.clock.world))
        c.move(to: Vec2(-40, 100))                                // Δv ≈ 7: ~0.9 s of thrust
        c.frame(time.clock)
        let preview = try await PreviewCommitTests.waitForPreview(c, time)
        let n = Self.steps(preview.deltaV)
        #expect(n > 60)                                           // a burn worth watching
        #expect(preview.burns == [preview.applyStep..<(preview.applyStep + n)])
        #expect(!c.isBlocked(preview, time.clock))
        let step = time.clock.world.step
        #expect(c.end(time: time) == preview.deltaV)
        #expect(commits.value == 1)
        #expect(time.clock.timeline.inputs
                == [Impulse(shipID: Self.ship, deltaV: preview.deltaV, atStep: step, thrust: Self.burn)])
        // Every sample, burn arc included, is what the real run does.
        PreviewCommitTests.expectRealRunMatches(preview, timeline: time.clock.timeline)
    }

    @Test func releasesDuringABurnCommitNothingAndThePreviewWaitsForItsEnd() async throws {
        let time = PreviewCommitTests.makeTime()
        var t = PreviewCommitTests.play(time, steps: 60)
        time.togglePause()
        let (c, commits) = PreviewCommitTests.controller()
        c.style = .direct

        // First release: a burn at the paused step.
        #expect(c.begin(shipID: Self.ship, in: time.clock.world))
        c.move(to: Vec2(120, 0))
        c.frame(time.clock)
        let first = try await PreviewCommitTests.waitForPreview(c, time)
        #expect(c.end(time: time) != nil)
        let end = first.applyStep + Self.steps(first.deltaV)

        // Second drag, still paused: the preview starts where the first burn
        // ends, is blocked, and releasing commits nothing.
        #expect(c.begin(shipID: Self.ship, in: time.clock.world))
        c.move(to: Vec2(0, 100))
        c.frame(time.clock)
        let blocked = try await PreviewCommitTests.waitForPreview(c, time)
        #expect(blocked.applyStep == end)
        #expect(blocked.burns.first == first.applyStep..<end)     // the pending burn, drawn too
        #expect(c.isBlocked(blocked, time.clock))
        #expect(c.end(time: time) == nil)
        #expect(commits.value == 1)
        #expect(time.clock.timeline.inputs.count == 1)

        // Mid-burn: run to 3 steps before its end, aim again (paused: no lead).
        time.togglePause()
        while time.clock.world.step < end - 3 { t += 1.0 / 480; time.frame(t) }
        time.togglePause()
        #expect(time.clock.world.activeBurn(for: Self.ship) != nil)
        #expect(c.begin(shipID: Self.ship, in: time.clock.world))
        c.move(to: Vec2(0, 100))
        c.frame(time.clock)
        let waiting = try await PreviewCommitTests.waitForPreview(c, time)
        #expect(waiting.applyStep == end && c.isBlocked(waiting, time.clock))
        #expect(c.request(for: time.clock)?.candidate.atStep == end)
        // Hold the finger while the burn finishes; then the same preview is
        // committable and a release commits it at exactly its start step.
        time.togglePause()
        while time.clock.world.step < end { t += 1.0 / 480; time.frame(t) }
        time.togglePause()
        #expect(time.clock.world.step == end)
        let shown = try #require(c.drawPreview(for: time.clock))
        #expect(shown == waiting && !c.isBlocked(shown, time.clock))
        #expect(c.end(time: time) == shown.deltaV)
        #expect(commits.value == 2)
        #expect(time.clock.timeline.inputs.last
                == Impulse(shipID: Self.ship, deltaV: shown.deltaV, atStep: shown.applyStep, thrust: Self.burn))
        #expect(time.clock.timeline.inputs.last?.atStep == shown.applyStep)
        PreviewCommitTests.expectRealRunMatches(shown, timeline: time.clock.timeline)
    }

    @Test func instantThrustIsStillAvailable() async throws {
        let time = PreviewCommitTests.makeTime()
        time.togglePause()
        let (c, _) = PreviewCommitTests.controller()
        c.thrust = .instant
        #expect(c.begin(shipID: Self.ship, in: time.clock.world))
        c.move(to: Vec2(80, 0))
        c.frame(time.clock)
        let preview = try await PreviewCommitTests.waitForPreview(c, time)
        #expect(preview.burns.isEmpty)
        #expect(c.end(time: time) != nil)
        #expect(time.clock.timeline.inputs.first?.thrust == .instant)
        PreviewCommitTests.expectRealRunMatches(preview, timeline: time.clock.timeline)
    }

    @Test func burnStepsMatchTheTunedDurations() {
        // The report's figures: ~0.8 s for an Atlas transfer from the inner
        // orbit (Δv ≈ 6.3), 3 s for the largest drag.
        #expect(Self.steps(Vec2(6.3, 0)) == 95)
        #expect(Self.steps(Vec2(ThrustMapping.maxDeltaV, 0)) == 360)
    }

    // MARK: Rendering

    @Test func burnArcDotsAreDrawnDistinctly() {
        let renderer = PredictionRenderer()
        let straight = PredictionRendererTests.straightPath(count: 200, stepLength: 0.5)
        var result = straight
        result.burns = [10..<60]
        let cam = Camera(center: Vec2(50, 0), scale: 4)
        renderer.update(path: .init(result: result, currentStep: 0, head: cam.worldToScreen(.zero)), tether: nil,
                        viewSize: CGSize(width: 400, height: 800)) { p, _ in cam.worldToScreen(p) }
        // 50 steps × 0.5 units × 4 pt = 100 pt of burn arc at 7 pt spacing.
        #expect(renderer.burnDotCount >= 13 && renderer.burnDotCount <= 15)
        #expect(renderer.visibleDotCount > renderer.burnDotCount)
        renderer.update(path: .init(result: straight, currentStep: 0, head: cam.worldToScreen(.zero)), tether: nil,
                        viewSize: CGSize(width: 400, height: 800)) { p, _ in cam.worldToScreen(p) }
        #expect(renderer.burnDotCount == 0)
    }

    @Test func burningShipShowsExhaustAcrossAFrameSwitch() throws {
        let scene = SystemSceneTests.makeScene()
        var t = 10.0
        scene.update(t)
        let dv = Vec2(0, 4)
        try scene.time.commit(shipID: Self.ship, deltaV: dv, thrust: Self.burn)
        let end = scene.time.clock.world.step + Self.steps(dv)
        #expect(!scene.exhaustVisibleForTesting(Self.ship))
        while scene.time.clock.world.activeBurn(for: Self.ship) == nil { t += 1.0 / 120; scene.update(t) }
        #expect(scene.exhaustVisibleForTesting(Self.ship))
        #expect(!scene.exhaustVisibleForTesting(Self.other))
        // A frame switch mid-burn changes only the view.
        scene.switchFrame(to: Self.ship, animated: false)
        t += 1.0 / 120
        scene.update(t)
        #expect(scene.exhaustVisibleForTesting(Self.ship))
        while scene.time.clock.world.step < end { t += 1.0 / 120; scene.update(t) }
        #expect(scene.time.clock.world.step == end)
        #expect(!scene.exhaustVisibleForTesting(Self.ship))
    }
}
