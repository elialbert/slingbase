import Foundation
import SlingCore
import Testing
@testable import Slingbase

/// The per-ship Δv budget (ticket 0014): remaining fuel is a pure function of
/// the committed input log, reserved in full at commit.
@MainActor
struct FuelTests {
    static let ship = DemoSystem.shipInner
    static let other = DemoSystem.shipOuter
    static let burn = ThrustTuning.burn
    static let budget = FuelTuning.budget
    static let tol = 1e-9

    static func timeline(policy: Timeline.Policy = .init()) -> Timeline {
        Timeline(initial: DemoSystem.makeWorld(), policy: policy)
    }

    // MARK: Spending and reservation

    @Test func everyShipStartsWithTheFullBudgetAndSpendsIndependently() throws {
        var tl = Self.timeline()
        #expect(tl.fuelRemaining(for: Self.ship) == Self.budget)
        #expect(tl.fuelRemaining(for: Self.other) == Self.budget)
        try tl.commit(shipID: Self.ship, deltaV: Vec2(3, 4), thrust: Self.burn)   // |Δv| = 5
        #expect(abs(tl.fuelRemaining(for: Self.ship) - (Self.budget - 5)) < Self.tol)
        #expect(tl.fuelRemaining(for: Self.other) == Self.budget)
    }

    @Test func pendingBurnReservesItsWholeDeltaVAtCommit() throws {
        var tl = Self.timeline()
        tl.advance(steps: 10)
        try tl.commit(shipID: Self.ship, deltaV: Vec2(6, 0), atStep: 50, thrust: Self.burn)   // not started
        #expect(tl.world.activeBurn(for: Self.ship) == nil)
        #expect(abs(tl.fuelRemaining(for: Self.ship) - (Self.budget - 6)) < Self.tol)
    }

    @Test func burnInProgressHoldsItsFullReservationUntilItEnds() throws {
        var tl = Self.timeline()
        try tl.commit(shipID: Self.ship, deltaV: Vec2(0, 6), thrust: Self.burn)
        let end = tl.burnEnd(for: Self.ship)!
        for steps in [1, 30, end - 31, 1, 50] {
            tl.advance(steps: steps)
            #expect(abs(tl.fuelRemaining(for: Self.ship) - (Self.budget - 6)) < Self.tol, "at step \(tl.step)")
        }
        #expect(tl.step > end)
    }

    @Test func spendingAddsUpAcrossBurnsAndNeverGoesNegative() throws {
        var tl = Self.timeline()
        for dv in [7.0, 7.0, 6.0] {
            try tl.commit(shipID: Self.ship, deltaV: Vec2(dv, 0), thrust: Self.burn)
            tl.advance(steps: tl.burnEnd(for: Self.ship)! - tl.step)
        }
        #expect(tl.fuelRemaining(for: Self.ship) < FuelTuning.empty)
        #expect(tl.fuelRemaining(for: Self.ship) >= 0)
    }

    // MARK: Rewind, undo, abandoning a future

    @Test func undoRestoresTheBudgetExactly() throws {
        var tl = Self.timeline()
        try tl.commit(shipID: Self.ship, deltaV: Vec2(5, 0), thrust: Self.burn)
        tl.advance(steps: tl.burnEnd(for: Self.ship)! + 20)
        let before = tl.fuelRemaining(for: Self.ship)
        try tl.commit(shipID: Self.ship, deltaV: Vec2(0, 4), thrust: Self.burn)
        #expect(tl.fuelRemaining(for: Self.ship) < before)
        let undone = tl.undo()
        #expect(undone)
        #expect(tl.fuelRemaining(for: Self.ship) == before)
        let undone2 = tl.undo()
        #expect(undone2)
        #expect(tl.fuelRemaining(for: Self.ship) == Self.budget)
    }

    @Test func undoMidBurnRestoresTheBudget() throws {
        var tl = Self.timeline()
        try tl.commit(shipID: Self.ship, deltaV: Vec2(9, 4), thrust: Self.burn)
        tl.advance(steps: 30)
        #expect(tl.world.activeBurn(for: Self.ship) != nil)
        let undone = tl.undo()
        #expect(undone)
        #expect(tl.fuelRemaining(for: Self.ship) == Self.budget)
    }

    @Test func rewindBeforeABurnGivesItsFuelBackAndPlayingForwardSpendsItAgain() throws {
        var tl = Self.timeline(policy: .init(snapshotInterval: 50))
        tl.advance(steps: 40)
        try tl.commit(shipID: Self.ship, deltaV: Vec2(6, 0), thrust: Self.burn)
        tl.advance(steps: 400)
        let spent = tl.fuelRemaining(for: Self.ship)
        #expect(abs(spent - (Self.budget - 6)) < Self.tol)
        let ok1 = tl.rewind(to: 20)
        #expect(ok1)                       // before the burn
        #expect(tl.fuelRemaining(for: Self.ship) == Self.budget)
        let ok2 = tl.rewind(to: 20)
        #expect(ok2)
        tl.advance(steps: 300)                           // replays the logged burn
        #expect(tl.fuelRemaining(for: Self.ship) == spent)
    }

    @Test func rewindIntoABurnKeepsItsFullReservation() throws {
        var tl = Self.timeline(policy: .init(snapshotInterval: 50))
        try tl.commit(shipID: Self.ship, deltaV: Vec2(6, 0), thrust: Self.burn)   // lasts ~90 steps
        tl.advance(steps: 300)
        let ok3 = tl.rewind(to: 40)
        #expect(ok3)
        #expect(tl.world.activeBurn(for: Self.ship) != nil)
        #expect(abs(tl.fuelRemaining(for: Self.ship) - (Self.budget - 6)) < Self.tol)
    }

    @Test func abandoningAFutureRefundsItAndTheNewCommitCanSpendIt() throws {
        var tl = Self.timeline(policy: .init(snapshotInterval: 50))
        try tl.commit(shipID: Self.ship, deltaV: Vec2(0, 0.5), thrust: Self.burn)   // before the rewind point
        tl.advance(steps: 100)
        try tl.commit(shipID: Self.ship, deltaV: Vec2(12, 0), thrust: Self.burn)
        tl.advance(steps: 400)
        #expect(abs(tl.fuelRemaining(for: Self.ship) - (Self.budget - 12.5)) < Self.tol)
        let ok4 = tl.rewind(to: 90)
        #expect(ok4)
        // The 12 at step 100 is the abandoned future: not counted, and a commit drops it.
        #expect(abs(tl.fuelRemaining(for: Self.ship) - (Self.budget - 0.5)) < Self.tol)
        var clock = SimClock(timeline: tl)
        try clock.commit(shipID: Self.ship, deltaV: Vec2(0, 19.5), thrust: Self.burn)
        #expect(clock.timeline.fuelRemaining(for: Self.ship) < FuelTuning.empty)
    }

    @Test func fuelIsAPureFunctionOfTheLog() throws {
        var a = Self.timeline(policy: .init(snapshotInterval: 50))
        var b = Self.timeline(policy: .init(snapshotInterval: 30))
        func run(_ t: inout Timeline) throws {
            try t.commit(shipID: Self.ship, deltaV: Vec2(2, 1), thrust: Self.burn)
            t.advance(steps: 200)
            try t.commit(shipID: Self.ship, deltaV: Vec2(1, -3), thrust: Self.burn)
            t.advance(steps: 100)
        }
        try run(&a)
        try run(&b)
        #expect(a.fuelRemaining(for: Self.ship) == b.fuelRemaining(for: Self.ship))
        a.rewind(to: 120)
        a.advance(steps: 180)
        #expect(a.fuelRemaining(for: Self.ship) == b.fuelRemaining(for: Self.ship))
    }

    @Test func agedOutHistoryDoesNotRefundFuel() throws {
        var tl = Self.timeline(policy: .init(snapshotInterval: 10, maxSnapshots: 64, historySteps: 100))
        try tl.commit(shipID: Self.ship, deltaV: Vec2(5, 0), thrust: Self.burn)
        let after = tl.fuelRemaining(for: Self.ship)
        tl.advance(steps: 600)
        #expect(tl.inputs.isEmpty)                       // the input itself aged out of the log
        #expect(abs(tl.fuelRemaining(for: Self.ship) - after) < Self.tol)
        #expect(tl.fuelRemaining(for: Self.other) == Self.budget)
    }

    // MARK: Clamping and refusal

    @Test func clampKeepsDirectionAndNeverExceedsWhatIsLeft() {
        let dv = Vec2(30, -40)                                       // 50 long
        let clamped = FuelTuning.clamp(dv, toRemaining: 10)
        #expect(abs(clamped.length - 10) < 1e-12)
        #expect(abs(clamped.x / clamped.length - 0.6) < 1e-12)
        #expect(FuelTuning.clamp(Vec2(1, 1), toRemaining: 10) == Vec2(1, 1))   // within budget: untouched
        #expect(FuelTuning.clamp(dv, toRemaining: 0) == .zero)
        #expect(FuelTuning.clamp(dv, toRemaining: -1) == .zero)
    }

    @Test func clockRefusesABurnThatCostsMoreThanIsLeftAndAcceptsExactlyTheRest() throws {
        var clock = SimClock(timeline: Self.timeline())
        #expect(throws: FuelError.self) {
            try clock.commit(shipID: Self.ship, deltaV: Vec2(Self.budget + 0.5, 0), thrust: Self.burn)
        }
        #expect(clock.timeline.inputs.isEmpty)
        #expect(clock.inputVersion == 0)
        // Exactly what is left is fine, from a clamped drag's length.
        let clamped = FuelTuning.clamp(Vec2(33, 17), toRemaining: clock.timeline.fuelRemaining(for: Self.ship))
        try clock.commit(shipID: Self.ship, deltaV: clamped, thrust: Self.burn)
        #expect(clock.timeline.fuelRemaining(for: Self.ship) < FuelTuning.empty)
        #expect(throws: FuelError.self) {
            try clock.commit(shipID: Self.ship, deltaV: Vec2(0.1, 0), atStep: 5_000, thrust: Self.burn)
        }
        // The other ship is unaffected.
        try clock.commit(shipID: Self.other, deltaV: Vec2(1, 0), thrust: Self.burn)
    }

    // MARK: The gesture

    static func controller() -> ImpulseController { ImpulseController(defaults: nil, onCommit: {}) }

    @Test func aDragBeyondWhatIsLeftIsClampedInTheRequestThePreviewAndTheCommit() async throws {
        let time = PreviewCommitTests.makeTime(policy: .init(snapshotInterval: 50))
        _ = PreviewCommitTests.play(time, steps: 20)
        try time.commit(shipID: Self.ship, deltaV: Vec2(0, 14), thrust: Self.burn)
        let left = time.clock.timeline.fuelRemaining(for: Self.ship)
        #expect(abs(left - (Self.budget - 14)) < Self.tol)
        // A burn is pending: wait it out so the commit isn't blocked, then pause
        // so the preview and the commit are at the same step.
        let end = time.clock.timeline.burnEnd(for: Self.ship)!
        _ = PreviewCommitTests.play(time, steps: end - time.clock.world.step + 5)
        time.togglePause()

        let c = Self.controller()
        c.style = .direct
        #expect(c.begin(shipID: Self.ship, in: time.clock.world))
        c.move(to: Vec2(400, 0))                                     // the full 24 asked for
        #expect(abs(c.requestedDeltaV.length - ThrustMapping.maxDeltaV) < 1e-9)
        let clamped = c.deltaV(for: time.clock)
        #expect(abs(clamped.length - left) < 1e-9)
        #expect(clamped.y == 0 && clamped.x > 0)
        // The request, hence the preview, is the clamped burn.
        #expect(c.request(for: time.clock)?.candidate.deltaV == clamped)
        c.frame(time.clock)
        let preview = try await PreviewCommitTests.waitForPreview(c, time)   // drawn by a frame
        #expect(preview.deltaV == clamped)
        let readout = try #require(c.fuelReadout(for: time.clock))
        #expect(readout.isClamped && !readout.isEmpty)
        #expect(abs(readout.spend - left) < 1e-9)
        #expect(readout.afterFraction == 0)

        let before = time.clock.timeline.inputs
        let spentBefore = time.clock.timeline.fuelSpent(for: Self.ship)
        let step = time.clock.world.step
        let dv = c.end(time: time)
        #expect(dv == clamped)
        // Exactly one new input: the drawn clamped burn, spending exactly what is left.
        let after = time.clock.timeline.inputs
        #expect(after.count == before.count + 1)
        #expect(after.last == Impulse(shipID: Self.ship, deltaV: preview.deltaV, atStep: step, thrust: Self.burn))
        #expect(abs(time.clock.timeline.fuelSpent(for: Self.ship) - spentBefore - left) < 1e-9)
        #expect(time.clock.timeline.fuelRemaining(for: Self.ship) < FuelTuning.empty)
        // The committed run is sample for sample the preview.
        PreviewCommitTests.expectRealRunMatches(preview, timeline: time.clock.timeline)
    }

    @Test func theGaugeSpendIsWhatAReleaseCommitsNotTheFingersLatestPosition() async throws {
        let time = PreviewCommitTests.makeTime()
        _ = PreviewCommitTests.play(time, steps: 20)
        time.togglePause()
        let c = Self.controller()
        c.style = .direct
        #expect(c.begin(shipID: Self.ship, in: time.clock.world))
        c.move(to: Vec2(70, 40))
        c.frame(time.clock)
        let preview = try await PreviewCommitTests.waitForPreview(c, time)
        // The finger moves on after the frame drew that preview; a release still commits it.
        c.move(to: Vec2(150, 90))
        #expect(c.requestedDeltaV.length > preview.deltaV.length + 1)
        let readout = try #require(c.fuelReadout(for: time.clock))
        #expect(abs(readout.spend - preview.deltaV.length) < 1e-9)
        #expect(c.end(time: time) == preview.deltaV)
        #expect(abs(time.clock.timeline.fuelSpent(for: Self.ship) - preview.deltaV.length) < 1e-9)
    }

    @Test func theGaugeIsSpokenForVoiceOver() {
        let plain = FuelReadout(budget: 20, remaining: 12.34)
        #expect(plain.spoken(aiming: false) == "12.3 of 20.0 delta v left")
        let aim = FuelReadout(budget: 20, remaining: 12.34, spend: 3.3, wanted: 3.3)
        #expect(aim.spoken(aiming: true) == "Burn spends 3.3 delta v. 12.3 of 20.0 delta v left")
        let clamped = FuelReadout(budget: 20, remaining: 5, spend: 5, wanted: 9)
        #expect(clamped.spoken(aiming: true).hasPrefix("Burn clamped to all remaining delta v, 5.0."))
        let empty = FuelReadout(budget: 20, remaining: 0)
        #expect(empty.spoken(aiming: true) == "No delta v left, this ship can't burn")
        #expect(empty.spoken(aiming: false) == "No delta v left")
    }

    @Test func aShipWithNoDeltaVCannotBurn() throws {
        let time = PreviewCommitTests.makeTime()
        try time.commit(shipID: Self.ship, deltaV: Vec2(Self.budget, 0), thrust: Self.burn)
        let end = time.clock.timeline.burnEnd(for: Self.ship)!
        _ = PreviewCommitTests.play(time, steps: end + 10)
        #expect(time.clock.timeline.fuelReadout(for: Self.ship).isEmpty)

        let c = Self.controller()
        c.style = .direct
        #expect(c.begin(shipID: Self.ship, in: time.clock.world))   // the drag starts, to show the empty gauge
        c.move(to: Vec2(120, 30))
        #expect(c.requestedDeltaV != .zero)
        #expect(c.deltaV(for: time.clock) == .zero)
        #expect(c.request(for: time.clock)?.candidate.deltaV == .zero)
        let logged = time.clock.timeline.inputs
        let version = time.clock.inputVersion
        #expect(c.end(time: time) == nil)
        #expect(time.clock.timeline.inputs == logged)
        #expect(time.clock.inputVersion == version)
    }

    @Test func rewindingPastASpendRestoresTheGaugeForTheGesture() throws {
        let time = PreviewCommitTests.makeTime(policy: .init(snapshotInterval: 50))
        let t = PreviewCommitTests.play(time, steps: 60)
        let start = time.clock.world.step
        try time.commit(shipID: Self.ship, deltaV: Vec2(0, 8), thrust: Self.burn)
        _ = PreviewCommitTests.play(time, steps: 300, from: t + 1)
        #expect(abs(time.clock.timeline.fuelRemaining(for: Self.ship) - (Self.budget - 8)) < Self.tol)
        var jumps = 0
        while time.clock.world.step >= start, jumps < 200 { time.jumpBack(); jumps += 1 }
        #expect(time.clock.world.step < start)
        #expect(time.clock.timeline.fuelRemaining(for: Self.ship) == Self.budget)
    }

    // MARK: The gauge

    @Test func gaugeShowsOnTheSelectedShipAndTheAimedCost() throws {
        let scene = SystemSceneTests.makeScene()
        scene.update(10)
        #expect(!scene.fuelGaugeVisibleForTesting)
        scene.select(Self.ship)
        scene.update(10.01)
        #expect(scene.fuelGaugeVisibleForTesting)
        #expect(scene.fuelGaugeTextForTesting == nil)
        #expect(scene.fuelSpeech == "20.0 of 20.0 delta v left")
        scene.select(DemoSystem.ember)
        scene.update(10.02)
        #expect(!scene.fuelGaugeVisibleForTesting)
        #expect(scene.fuelSpeech == nil)
    }

    @Test func gaugeSaysWhenAShipIsOutOfFuel() throws {
        let scene = SystemSceneTests.makeScene()
        scene.update(10)
        try scene.time.commit(shipID: Self.ship, deltaV: Vec2(Self.budget, 0), thrust: Self.burn)
        scene.select(Self.ship)
        scene.impulse.style = .direct
        #expect(scene.impulse.begin(shipID: Self.ship, in: scene.time.clock.world))
        scene.impulse.move(to: Vec2(100, 0))
        scene.update(10.01)
        #expect(scene.fuelGaugeTextForTesting == "no Δv")
        #expect(scene.fuelSpeech == "No delta v left, this ship can't burn")
        scene.impulse.cancel()
        scene.update(10.02)
        #expect(scene.fuelGaugeTextForTesting == nil)
    }

    @Test func gaugeShowsTheCostOfThePreviewTheSameFrameLatchesIt() async throws {
        let scene = SystemSceneTests.makeScene()
        var t = 10.0
        scene.update(t)
        scene.time.togglePause()   // the preview stays valid while the finger moves
        scene.select(Self.ship)
        scene.impulse.style = .direct
        #expect(scene.impulse.begin(shipID: Self.ship, in: scene.time.clock.world))
        scene.impulse.move(to: Vec2(70, 40))
        var checked = 0
        let deadline = ContinuousClock.now + .seconds(30)
        while checked < 3, ContinuousClock.now < deadline {
            t += 0.01
            scene.update(t)
            if let drawn = scene.impulse.drawn {
                // The finger moves on every frame (once a preview exists): the
                // gauge must follow the latched preview, not the finger.
                scene.impulse.move(to: Vec2(70 + Double(checked + 1) * 20, 40))
                let expected = String(format: "Δv %.1f of %.1f", drawn.deltaV.length, Self.budget)
                #expect(scene.fuelGaugeTextForTesting == expected)
                checked += 1
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(checked == 3)
    }
}
