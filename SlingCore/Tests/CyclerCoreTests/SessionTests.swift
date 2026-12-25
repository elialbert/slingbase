import Foundation
import SlingCore
import Testing
@testable import CyclerCore

/// What the port adds to the web's tests: the whole game through the log, fuel
/// as rule state, and the predictor's edges.
struct SessionTests {
    let c = CyclerConfig()

    /// A launch of `load` whose road is what `want` looks for, found by trying round the clock.
    func find(_ s: CyclerSession, _ load: Load = .light, dvs: [Double] = [6, 9, 12], where want: (PredictedPath, PathReading) -> Bool) throws -> (launch: Launch, road: PredictedPath) {
        for dv in dvs {
            for k in 0..<48 {
                let launch = Launch(direction: s.heading(Double(k) * Double.pi / 24), dv: dv, load: load)
                var ahead = try #require(s.predictor(launch: launch, atStep: s.step + Cycler.lead))
                let road = try ahead.run()
                if want(road, s.state.readPath(road)) { return (launch, road) }
            }
        }
        throw CocoaError(.featureUnsupported)
    }

    /// Everything a player can do, in one game that only the log holds.
    @Test func aWholeGameReplaysFromAnyCheckpoint() throws {
        var s = CyclerSession()
        s.state.stage = Cycler.builderStage - 1
        var checkpoints = [s.checkpoint()]
        // A relay and a gate, flung and unfolded.
        for kind in SeedKind.allCases {
            let seed = try find(s, .seed(kind)) { road, _ in road.end == nil }
            try s.commit(.launch(seed.launch), atStep: s.step + Cycler.lead)
            s.advance(steps: 100)
            // (when it is on an orbit worth keeping)
            for _ in 0..<60 where s.state.probes.contains(where: { $0.seed != nil }) {
                try s.commit(.deploy(seed.road.probe.id))
                s.advance(steps: 60)
            }
            #expect(s.state.stations.last?.kind == kind)
        }
        try s.commit(.aimGate(s.state.stations[1].id, turn: 0.7))
        s.advance(steps: 1)
        checkpoints.append(s.checkpoint())
        // A probe through the gate, flown as previewed.
        let through = try find(s) { road, read in road.end == nil && read.gates.first.map { $0.sample < 700 } == true && !read.returns.isEmpty }
        try s.commit(.launch(through.launch), atStep: s.step + Cycler.lead)
        expectFlown(through.road, by: &s)
        // Another, nudged and let go; then the relay is folded up.
        let kept = try find(s) { road, _ in road.end == nil }
        try s.commit(.launch(kept.launch), atStep: s.step + Cycler.lead)
        s.advance(steps: 500)
        checkpoints.append(s.checkpoint())
        try s.commit(.nudge(Nudge(probe: kept.road.probe.id, deltaV: Vec2(3, -2), startStep: s.step + Cycler.lead)))
        // (a checkpoint with something asked for and not yet done)
        checkpoints.append(s.checkpoint())
        s.advance(steps: 4)
        // (and one with the burn still to come)
        checkpoints.append(s.checkpoint())
        s.advance(steps: 12)
        checkpoints.append(s.checkpoint())
        s.advance(steps: 1500)
        try s.commit(.retire(kept.road.probe.id))
        try s.commit(.reclaim(s.state.stations[0].id))
        s.advance(steps: 3000)

        let kinds = s.takeEvents().kinds
        for kind in ["launch", "deploy", "gate", "skim", "deliver", "lost", "reclaim", "comet", "seed"] { #expect(kinds[kind] ?? 0 > 0, "\(kind)") }
        for start in checkpoints {
            var r = CyclerSession.replay(from: start, log: s.log)
            r.advance(steps: s.step - r.step)
            expectSame(s, r)
        }
    }

    // MARK: Previews

    @Test func aNudgeThroughAGateAndPastARelayIsFlownAsPreviewed() throws {
        var s = CyclerSession()
        s.state.stage = Cycler.builderStage - 1
        let gate = try s.putStation(.gate, radius: 240, angle: 0.9)
        let relay = try s.putStation(.relay, radius: 240, angle: 0.6)
        let id = try s.put(radius: 240, angle: 1.4, direction: -1, cargo: 4)
        s.advance(steps: 1)
        let nudge = Nudge(probe: id, deltaV: Vec2(0.5, 1), startStep: s.step + Cycler.lead)
        var ahead = try #require(s.predictor(probe: id, nudge: nudge))
        let road = try ahead.run(), read = s.state.readPath(road)
        #expect(read.gates.first?.place == gate.id)
        #expect(read.returns.map(\.place).contains(.relay(relay.id)))
        // Committed three steps later, for the step it was planned for.
        s.advance(steps: 3)
        try s.commit(.nudge(nudge))
        expectFlown(road, by: &s)
        #expect(s.step >= road.steps.last!)
        #expect(s.takeEvents().contains(.gate(probe: id, station: gate.id)))
    }

    /// Fuel, attunement and motion as they will be, before the commit has even been acted on.
    @Test func aRoadAskedForRightAfterANudgeHasTheNudgeInIt() throws {
        var s = CyclerSession()
        try s.launch(1.2, 5)
        s.advance(steps: 600)
        let id = BodyID(100), nudge = Nudge(probe: id, deltaV: Vec2(4, 0), startStep: s.step + Cycler.lead)
        var aimed = try #require(s.predictor(probe: id, nudge: nudge))
        try s.commit(.nudge(nudge))
        var after = try #require(s.predictor(probe: id))
        let road = try after.run(seconds: 20)
        #expect(try aimed.run(seconds: 20) == road)
        #expect(road.probe.fuel == c.probeTank - 4)
        #expect(s.state.probe(id)?.fuel == c.probeTank)
        expectFlown(road, by: &s)
    }

    @Test func aRoadEndsWhereAndWhyTheProbeIsLost() throws {
        for reason in [LossReason.crash, .escape] {
            var s = CyclerSession()
            let star = reason == .crash
            let id = try s.put(Vec2(-200, 0), star ? Vec2(5, 0) : Vec2(-70, 0))
            var ahead = try #require(s.predictor(probe: id))
            let road = try ahead.run(), end = try #require(road.end)
            #expect(end.reason == reason)
            #expect(end.body == (star ? Cycler.star : nil))
            #expect(road.steps.last! <= end.step)
            expectFlown(road, by: &s)
            s.advance(steps: end.step - 1 - s.step)
            #expect(s.state.probe(id) != nil)
            s.advance(steps: 1)
            #expect(s.state.probe(id) == nil)
            #expect(s.world.body(id) == nil)
            #expect(s.takeEvents().contains { if case .lost(id, reason, end.position, _) = $0 { true } else { false } })
        }
    }

    @Test func aPredictionRunsAnywhereAndInPieces() async throws {
        var s = CyclerSession()
        try s.launch(1.6, 6)
        s.advance(steps: 100)
        let before = s
        var whole = try #require(s.predictor(probe: BodyID(100))), pieces = whole
        let elsewhere = whole
        let road = try whole.run()
        #expect(road.steps.count == 1351)  // 10 800 steps, every 8
        for k in 1...10 { try pieces.run(toStep: s.step + k * 1080) }
        #expect(pieces.path == road)
        let detached = try await Task.detached { var p = elsewhere; return try p.run() }.value
        #expect(detached == road)
        expectSame(before, s)
    }

    @Test func aCancelledPredictionStops() async throws {
        var s = CyclerSession()
        try s.launch(1.6, 6)
        s.advance(steps: 1)
        let predictor = try #require(s.predictor(probe: BodyID(100)))
        let task = Task.detached {
            // Not before it has been cancelled.
            while !Task.isCancelled { await Task.yield() }
            var p = predictor
            return try p.run()
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test func thereIsNoRoadForWhatIsNotThere() throws {
        let s = CyclerSession()
        #expect(s.predictor(probe: BodyID(100)) == nil)
        #expect(s.predictor(launch: Launch(direction: .zero, dv: 5), atStep: 12) == nil)
        #expect(s.predictor(launch: Launch(direction: Vec2(1, 0), dv: 5), atStep: -1) == nil)
    }

    // MARK: Fuel

    @Test func aNudgeIsPaidForWhenItIsCommittedAndRefusedWithoutTheFuel() throws {
        var s = CyclerSession()
        // Far from Tide: nothing tops it up.
        let id = try s.put(radius: 330, angle: -1.2)
        s.edit(id) { $0.fuel = 5 }
        let still = s
        try s.commit(.nudge(Nudge(probe: id, deltaV: Vec2(3, 0), startStep: s.step + 12)))
        // Both together ask for more than there is, though each alone doesn't.
        try s.commit(.nudge(Nudge(probe: id, deltaV: Vec2(0, 2.5), startStep: s.step + 40)))
        s.advance(steps: 1)
        #expect(s.state.probe(id)?.fuel == 2)
        #expect(s.world.pendingInputs.count == 1)
        // All that is left is not too much.
        try s.commit(.nudge(Nudge(probe: id, deltaV: Vec2(0, 2), startStep: s.step + 40)))
        s.advance(steps: 100)
        #expect(s.state.probe(id)?.fuel == 0)
        let straight = { var q = still; q.advance(steps: 101); return q }()
        #expect(s.world.body(id)?.position != straight.world.body(id)?.position)
    }

    /// The engine burns one at a time. A second nudge before the first has
    /// burned out isn't lost: it follows on, as its preview shows.
    @Test func aNudgeWaitsForTheOneBeforeIt() throws {
        var s = CyclerSession()
        let id = try s.put(radius: 330, angle: -1.2)
        // 10 at 60 u/s²: twenty steps, 12 to 32.
        try s.commit(.nudge(Nudge(probe: id, deltaV: Vec2(10, 0), startStep: 12)))
        s.advance(steps: 5)
        let second = Nudge(probe: id, deltaV: Vec2(0, 5), startStep: s.step + 12)
        var ahead = try #require(s.predictor(probe: id, nudge: second))
        let road = try ahead.run(seconds: 10)
        try s.commit(.nudge(second))
        var flight = s
        expectFlown(road, by: &flight)
        s.advance(steps: 1)
        #expect(s.world.pendingInputs.map(\.atStep) == [12, 32])
        #expect(s.state.probe(id)?.fuel == 5)
        // And one more while the second is burning.
        s.advance(steps: 34 - s.step)
        #expect(s.world.activeBurns.map(\.startStep) == [32])
        try s.commit(.nudge(Nudge(probe: id, deltaV: Vec2(1, 0), startStep: s.step)))
        s.advance(steps: 1)
        #expect(s.world.pendingInputs.map(\.atStep) == [42])
    }

    @Test func aHeavyProbeTurnsMoreSlowly() throws {
        for (load, steps) in [(Load.light, 10), (.heavy, 25), (.seed(.relay), 10)] {
            var s = CyclerSession()
            let id = try s.put(radius: 330, angle: -1.2, load: load)
            try s.commit(.nudge(Nudge(probe: id, deltaV: Vec2(5, 0), startStep: 0)))
            s.advance(steps: 1)
            #expect(s.world.activeBurn(for: id)?.endStep == steps)
        }
    }

    // MARK: The log

    @Test func theLogKeepsTheOrderThingsWereAskedIn() throws {
        var s = CyclerSession()
        let first = Launch(direction: Vec2(1, 0), dv: 5), second = Launch(direction: Vec2(0, 1), dv: 6), third = Launch(direction: Vec2(-1, 0), dv: 7)
        try s.commit(.launch(first), atStep: 20)
        try s.commit(.launch(second), atStep: 5)
        try s.commit(.launch(third), atStep: 20)
        #expect(s.log.map(\.step) == [5, 20, 20])
        #expect(s.log.map(\.action) == [.launch(second), .launch(first), .launch(third)])
        s.advance(steps: 21)
        #expect(s.state.probes.map(\.born) == [5, 20, 20])
        #expect(throws: SimError.stepInPast(requested: 20, current: 21)) { try s.commit(.launch(first), atStep: 20) }
    }

    @Test func whatCannotBeDoneChangesNothing() throws {
        var s = CyclerSession()
        s.state.stage = Cycler.builderStage - 1
        let relay = try s.putStation(.relay, radius: 240, angle: 0.6)
        try s.launch(1.2, 5)
        s.advance(steps: 10)
        let probe = try #require(s.state.probes.first).id, nobody = BodyID(999), nowhere = StationID(slot: 5)
        var idle = s
        let impossible: [CyclerAction] = [
            .launch(Launch(direction: .zero, dv: 5)), .launch(Launch(direction: Vec2(.nan, 0), dv: 5)),
            .launch(Launch(direction: Vec2(3, 4), dv: 5)), .launch(Launch(direction: Vec2(1, 0), dv: .infinity)),
            .nudge(Nudge(probe: nobody, deltaV: Vec2(1, 0), startStep: 20)), .nudge(Nudge(probe: probe, deltaV: .zero, startStep: 20)),
            .nudge(Nudge(probe: probe, deltaV: Vec2(.nan, 0), startStep: 20)), .nudge(Nudge(probe: probe, deltaV: Vec2(1e9, 0), startStep: 20)),
            .retire(nobody), .deploy(nobody), .deploy(probe), .reclaim(nowhere),
            .aimGate(nowhere, turn: 1), .aimGate(relay.id, turn: 1),
        ]
        for action in impossible { try s.commit(action) }
        s.advance(steps: 50)
        idle.advance(steps: 50)
        expectSame(s, idle)
    }

    @Test func aReclaimedStationsSlotIsUsedAgainAndNobodyIsInsideTheNewGate() throws {
        var s = CyclerSession()
        s.state.stage = Cycler.builderStage - 1
        let gate = try s.putStation(.gate, radius: 240, angle: 0.9)
        let id = try s.put(radius: 240, angle: 0.9)
        s.advance(steps: 1)
        #expect(try #require(s.state.probe(id)).insideGates[gate.id])
        try s.commit(.reclaim(gate.id))
        s.advance(steps: 1)
        // Unfolded again round the probe: it has only just come inside this one.
        let angle = atan2(s.world.body(id)!.position.y, s.world.body(id)!.position.x)
        _ = s.takeEvents()
        let again = try s.putStation(.gate, radius: 240, angle: angle)
        #expect(again.id == gate.id)
        #expect(s.takeEvents().contains(.gate(probe: id, station: gate.id)))
    }

    @Test func eventsAreHandedOverOnce() throws {
        var s = CyclerSession()
        try s.launch(1, 5)
        s.advance(steps: 1)
        #expect(s.takeEvents() == [.launch(probe: BodyID(100), load: .light)])
        #expect(s.takeEvents().isEmpty)
    }
}
