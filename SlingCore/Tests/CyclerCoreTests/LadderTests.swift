import Foundation
import SlingCore
import Testing
@testable import CyclerCore

/// The eight stages (0033), and what three gate seeds and two relay seeds come to: five stations.
struct LadderTests {
    /// What Tide has at one stage.
    struct Rung: Sendable {
        let total: Double, flow: Double?, relays: Int, gates: Int
        var heavy = false, builder = false
    }

    static let rungs = [
        Rung(total: 120, flow: nil, relays: 0, gates: 0),
        Rung(total: 400, flow: nil, relays: 1, gates: 0),
        Rung(total: 650, flow: nil, relays: 1, gates: 1),
        Rung(total: 900, flow: nil, relays: 1, gates: 1, heavy: true),
        Rung(total: 1800, flow: 700, relays: 1, gates: 2, heavy: true),
        Rung(total: 3200, flow: 1100, relays: 2, gates: 2, heavy: true),
        Rung(total: 4000, flow: 1250, relays: 2, gates: 3, heavy: true),
        Rung(total: 5000, flow: 1400, relays: 2, gates: 3, heavy: true, builder: true),
    ]

    @Test func thereAreEight() { #expect(Cycler.stages.count == Self.rungs.count) }

    @Test(arguments: Array(1...8)) func eachStageComesWhenItSaysAndGivesWhatItSays(stage: Int) throws {
        let rung = Self.rungs[stage - 1], below = Self.rungs[0..<(stage - 1)].last
        /// Tide a moment before, with a slot for a heavy probe.
        func waiting(total: Double, peak: Double) -> CyclerSession {
            var s = CyclerSession()
            (s.state.stage, s.state.slots, s.state.total, s.state.flow.peak) = (stage - 1, 4, total, peak)
            s.advance(steps: 1)
            return s
        }
        func expect(_ s: inout CyclerSession, began: Bool, sourceLocation: SourceLocation = #_sourceLocation) {
            let has = began ? rung : below
            #expect(s.state.stage == (began ? stage : stage - 1), sourceLocation: sourceLocation)
            #expect(s.takeEvents().filter { $0.kind == "stage" } == (began ? [.stage(stage)] : []), sourceLocation: sourceLocation)
            #expect(s.state.aura == (has == nil ? 50 : 62.5), sourceLocation: sourceLocation)
            #expect(s.state.seedsOwned(.relay) == has?.relays ?? 0 && s.state.seedsReady(.relay) == has?.relays ?? 0, sourceLocation: sourceLocation)
            #expect(s.state.seedsOwned(.gate) == has?.gates ?? 0 && s.state.seedsReady(.gate) == has?.gates ?? 0, sourceLocation: sourceLocation)
            #expect(s.state.canLaunch(.heavy) == has?.heavy ?? false && s.state.canLaunch(.builder) == has?.builder ?? false, sourceLocation: sourceLocation)
        }
        var s = waiting(total: rung.total - 0.5, peak: 0)
        expect(&s, began: false)
        s = waiting(total: rung.total, peak: 0)
        expect(&s, began: true)
        // By a great minute, from the fifth on; before that no minute does it.
        s = waiting(total: rung.total - 0.5, peak: rung.flow.map { $0 - 0.5 } ?? 1e6)
        expect(&s, began: false)
        guard let flow = rung.flow else { return }
        s = waiting(total: rung.total - 0.5, peak: flow)
        expect(&s, began: true)
    }

    /// One minute great enough for the last of them brings them all, one after another, each told.
    @Test func allThatAreDueComeInOneStepInOrder() {
        var s = CyclerSession()
        s.state.total = 5000
        s.advance(steps: 1)
        #expect(s.takeEvents().filter { $0.kind == "stage" } == (1...8).map { .stage($0) })
    }

    // MARK: Three gates

    /// Three gates on one circle, each turned another way (all more or less against the way they go), and a
    /// probe on its way round it to meet them one after another.
    static func threeGates(relays: Int = 0) throws -> (session: CyclerSession, gates: [StationID], probe: BodyID) {
        var s = CyclerSession()
        s.state.stage = 7
        let gates = try [0.9, 0.55, 0.2].map { try s.putStation(.gate, radius: 240, angle: $0).id }
        for k in 0..<relays { _ = try s.putStation(.relay, radius: 320, angle: 2 + 2 * Double(k)) }
        for (gate, turn) in zip(gates, [Double.pi, .pi - 0.35, .pi + 0.2]) { try s.commit(.aimGate(gate, turn: turn)) }
        s.advance(steps: 1)
        let probe = try s.put(radius: 240, angle: 1.25, direction: -1, cargo: 4)
        s.advance(steps: 1)
        _ = s.takeEvents()
        return (s, gates, probe)
    }

    /// The gates `probe` is pushed by in `seconds`; and each push is along that gate's own axis.
    func pushes(on probe: BodyID, seconds: Int, _ s: inout CyclerSession) throws -> [StationID] {
        var fired: [StationID] = []
        for _ in 0..<(120 * seconds) {
            s.stepOnce()
            for case .gate(probe, let id) in s.takeEvents() {
                fired.append(id)
                let gate = try #require(s.state.station(id)), before = try #require(s.world.body(probe)).velocity
                var next = s
                next.stepOnce()
                let push = Vec2(angle: gateAxis(gate, atStep: s.step, dt: dt), length: s.state.config.gateDv)
                // (gravity over one step is in there too: about 0.04 u/s at this radius, against a push of 5)
                #expect((try #require(next.world.body(probe)).velocity - before - push).length < 0.1)
            }
        }
        return fired
    }

    @Test func threeGatesOutAtOnceEachPushOnceAPassTheirOwnWay() throws {
        let (start, gates, probe) = try Self.threeGates()
        #expect(start.state.stations.map(\.kind) == [.gate, .gate, .gate] && Set(gates).count == 3)
        #expect(start.state.stations.map(\.turn) == [Double.pi, .pi - 0.35, .pi + 0.2])
        // There is no fourth.
        #expect(start.state.seedsReady(.gate) == 0 && !start.state.canLaunch(.seed(.gate)))
        var s = start
        #expect(try pushes(on: probe, seconds: 5, &s) == gates)

        // The road ahead goes through the three as the probe will, and says so.
        var ahead = try #require(start.predictor(probe: probe)), flown = start
        let road = try ahead.run(seconds: 30), read = start.state.readPath(road)
        #expect(read.gates.filter { $0.sample < 5 * 120 / Cycler.sampleEvery }.map(\.place) == gates)
        expectFlown(road, by: &flown)

        // Turned again, only that one is; and a road worked out then has it so.
        s = start
        try s.commit(.aimGate(gates[2], turn: 0.5))
        s.advance(steps: 1)
        #expect(s.state.stations.map(\.turn) == [Double.pi, .pi - 0.35, 0.5])
        ahead = try #require(s.predictor(probe: probe))
        let turned = try ahead.run(seconds: 30)
        #expect(turned.positions.last != road.positions.last)
        expectFlown(turned, by: &s)
    }

    @Test func oneGateFoldedUpLeavesTheOthersAndComesHomeByItself() throws {
        let (start, gates, probe) = try Self.threeGates()
        var s = start
        try s.commit(.reclaim(gates[1]))
        #expect(try pushes(on: probe, seconds: 5, &s) == [gates[0], gates[2]])
        #expect(s.state.stations.map(\.id) == [gates[0], gates[2]] && s.state.stations.map(\.turn) == [Double.pi, .pi + 0.2])
        #expect(s.state.seedsReady(.gate) == 0)
        s.advance(steps: 4 * 120)
        #expect(s.state.seedsReady(.gate) == 1)
        // Unfolded again it is in the slot that was left, and has forgotten which way it was turned.
        let again = try s.putStation(.gate, radius: 300, angle: 4)
        #expect(again.id == gates[1] && again.turn == 0 && s.state.seedsReady(.gate) == 0)
        var replayed = CyclerSession.replay(from: start.checkpoint(), log: s.log.filter { $0.step < start.step + 9 * 120 })
        replayed.advance(steps: 9 * 120)
        #expect(replayed.state.stations.map(\.id) == [gates[0], gates[2]] && replayed.state.seedsReady(.gate) == 1)
    }

    // MARK: Everything out

    @Test func withFiveStationsOutTheBuilderFliesAndTheGameCanBeFinished() throws {
        var s = try Self.threeGates(relays: 2).session
        s.state.stage = Cycler.builderStage
        #expect(s.state.stations.count == 5 && SeedKind.allCases.allSatisfy { s.state.seedsReady($0) == 0 })
        for planet in s.state.system.slingers {
            #expect(s.state.isBuilderReady)
            let (launch, step) = try #require(try EndgameTests.wayTo(planet, from: s))
            var ahead = try #require(s.predictor(launch: launch, atStep: step))
            let road = try ahead.run(), end = try #require(road.end)
            try s.commit(.launch(launch), atStep: step)
            expectFlown(road, by: &s)
            s.advance(steps: end.step - s.step)
            #expect(s.state.rings.last?.planet == planet.id && s.state.rings.last?.born == end.step && s.state.stations.count == 5)
            s.advance(steps: 1300)
        }
        // (all but the last of each ring, as after a quarter of an hour)
        for k in 0..<2 { s.state.rings[k].built = s.state.rings[k].length - 1 }
        try EndgameTests.deliver(&s, worth: 90)
        #expect(s.state.rings.count == 3 && s.state.rings[2].planet == Cycler.tide)
        s.state.rings[2].built = s.state.rings[2].length - 1
        #expect(try CyclerSave(data: CyclerSave(session: s).encoded()).session.state == s.state)
        let tide = s.world.body(Cycler.tide)!
        try s.put(tide.position * 1.12, tide.velocity * 1.05, cargo: 40, worth: 90)
        _ = s.takeEvents()
        s.advance(steps: 600)
        #expect(s.state.finished != nil && s.takeEvents().contains(.finished))
        #expect(s.state.stage == Cycler.builderStage && s.state.stations.count == 5)
    }
}
