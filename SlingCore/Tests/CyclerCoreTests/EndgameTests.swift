import Foundation
import SlingCore
import Testing
@testable import CyclerCore

/// The endgame (0028): the builder, the panels it makes of planets, the rings those grow into, and the end.
struct EndgameTests {
    /// A game at stage 6.
    static func late(_ system: CyclerSystem = .classic) -> CyclerSession {
        var s = CyclerSession(system: system)
        s.state.stage = Cycler.builderStage
        return s
    }

    // MARK: Stage 6

    @Test func theSixthStageGivesTideOneBuilder() throws {
        var s = CyclerSession()
        s.state.stage = 5
        #expect(!s.state.isBuilderReady && !s.state.canLaunch(.builder))
        try s.launch(0, 6, .builder)
        s.advance(steps: 1)
        #expect(s.state.probes.isEmpty)
        s.state.total = 4999
        s.advance(steps: 1)
        #expect(s.state.stage == 5)
        s.state.total = 5000
        s.advance(steps: 1)
        #expect(s.state.stage == 6 && s.takeEvents().contains(.stage(6)))
        #expect(s.state.isBuilderReady && s.state.canLaunch(.builder))

        // It takes no slot, and there is no second one.
        let ready = s.state.slotsReady
        try s.launch(0, 6, .builder)
        try s.launch(1, 6, .builder)
        s.advance(steps: 1)
        #expect(s.state.probes.count == 1 && s.state.probes[0].isBuilder && s.state.slotsReady == ready && !s.state.isBuilderReady)
        let builder = s.state.probes[0]
        #expect(!builder.isProbe && builder.seed == nil && !builder.heavy && builder.fuel == 30 && builder.tank(s.state.config) == 30 && builder.acceleration == 12)
        #expect(!builder.takes(grade: 9, s.state.config))
        #expect(s.takeEvents().contains(.launch(probe: builder.id, load: .builder)))
        // What a launch that doesn't say flings is a probe, as ever.
        #expect(s.state.defaultLoad != .builder)
    }

    /// Or in one great minute.
    @Test func aPeakOfFlowBringsTheBuilderToo() {
        var s = CyclerSession()
        s.state.stage = 5
        s.state.flow.peak = 1400
        s.advance(steps: 1)
        #expect(s.state.stage == 6)
    }

    /// The golden game (`GoldenTests`) is the web's to the end: it never comes to the stage the web hasn't got.
    @Test func theGoldenGameNeverReachesTheEndgame() throws {
        let golden = try Golden.load(), last = try #require(golden.game.minutes.last)
        #expect(last.stage < Cycler.builderStage && last.total < Cycler.stages[5].total && last.peak < Cycler.stages[5].flow!)
    }

    // MARK: In flight

    /// Through a belt, a gate, a slingshot zone and home, and nothing is done to it but gravity's pull.
    @Test func theBuilderSkimsNothingAndIsLeftAlone() throws {
        var s = Self.late()
        _ = try s.putStation(.gate, radius: 240, angle: 0.9)
        let id = try s.put(radius: 240, angle: 1.25, direction: -1, load: .builder), probe = try s.put(radius: 240, angle: 1.25, direction: -1)
        _ = s.takeEvents()
        s.advance(steps: 3000)
        let events = s.takeEvents(), builder = try #require(s.state.probe(id))
        #expect(events.contains { if case .gate(probe, _) = $0 { true } else { false } } && events.contains { if case .skim(probe, _, _, _) = $0 { true } else { false } })
        for event in events {
            switch event {
            case .gate(id, _), .skim(id, _, _, _), .slingshot(id, _, _), .deliver(id, _, _, _), .attune(id): Issue.record("\(event)")
            default: break
            }
        }
        #expect(builder.cargo == 0 && builder.streak == 0 && builder.overdriveEnd == -1)
        // (as a world with nothing but gravity would have it)
        var alone = Self.late()
        alone.advance(steps: 2)
        var free = try alone.world.adding(.ship(id: id, position: Vec2(angle: 1.25, length: 240),
                                               velocity: Vec2(angle: 1.25 - .pi / 2, length: 1) * (270_000.0 / 240).squareRoot(), radius: Cycler.probeRadius))
        try free.advance(steps: 3000)
        #expect((free.body(id)!.position - s.world.body(id)!.position).length < 1e-6)
    }

    @Test func aSlingshotGivesTheBuilderNothing() throws {
        var s = Self.late()
        let dune = CyclerSystem.classic.planets[1], at = dune.rail.state(atStep: 0, dt: dt), out = at.position * (1 / at.position.length)
        // Across Dune's zone, but not so near as to touch it.
        let id = try s.put(at.position + out * (dune.slingRadius * 0.8) - at.velocity * 0.6, at.velocity * 1.8, load: .builder)
        s.edit(id) { $0.fuel = 5 }
        s.advance(steps: 400)
        #expect(s.state.rings.isEmpty && s.state.probe(id)?.fuel == 5 && !s.takeEvents().contains { if case .slingshot = $0 { true } else { false } })
    }

    // MARK: Arrival

    /// A builder on its way to `planet`, 60 units short of it on the way out from the star, at `speed` relative to it.
    static func approach(_ s: inout CyclerSession, _ planet: CyclerSystem.Planet, speed: Double = 30, load: Load = .builder) throws -> BodyID {
        let at = planet.rail.state(atStep: s.step, dt: dt), out = at.position * (1 / at.position.length)
        return try s.put(at.position - out * 60, at.velocity + out * speed, load: load)
    }

    @Test(arguments: [1, 2], [20.0, 400]) func theBuilderConvertsThePlanetItTouchesAtAnySpeed(k: Int, speed: Double) throws {
        var s = Self.late()
        let planet = s.state.system.planets[k], id = try Self.approach(&s, planet, speed: speed)
        while s.state.rings.isEmpty, s.step < 1200 { s.stepOnce() }
        #expect(s.state.rings.map(\.planet) == [planet.id] && s.state.rings[0].born == s.step && s.state.rings[0].built == Cycler.firstArc)
        #expect(s.state.probe(id) == nil && s.world.body(id) == nil && !s.state.isBuilderReady)
        let events = s.takeEvents()
        let converted = events.compactMap { event -> Vec2? in if case .convert(id, planet.id, let position) = event { position } else { nil } }
        let place = try #require(converted.first)
        #expect(converted.count == 1 && !events.contains { if case .lost = $0 { true } else { false } })
        // As it touched, and not before.
        let distance = (place - s.world.body(planet.id)!.position).length, touch = Cycler.builderRadius + planet.drawnRadius
        #expect(distance <= touch && distance > touch - 1.1 * speed * dt - 1)
        // It is back after ten seconds, for the other one.
        s.advance(steps: 1199)
        #expect(!s.state.isBuilderReady && s.state.builderBack == s.step + 1)
        s.advance(steps: 1)
        #expect(s.state.isBuilderReady && s.takeEvents().contains(.builderReady))
    }

    /// A builder in the very step in which it hits a planet's core, or is past the edge, converts first.
    @Test func arrivalComesBeforeLoss() throws {
        var s = Self.late()
        let dune = s.state.system.planets[1], at = dune.rail.state(atStep: 0, dt: dt), out = at.position * (1 / at.position.length)
        // So fast that it is outside the reach before the step, and in the core after it.
        _ = try s.put(at.position - out * 25, at.velocity + out * (25 / dt), load: .builder)
        s.stepOnce()
        let events = s.takeEvents()
        #expect(events.contains { if case .convert = $0 { true } else { false } } && !events.contains { if case .lost = $0 { true } else { false } })
        #expect(s.state.rings.map(\.planet) == [dune.id] && s.state.probes.isEmpty)
    }

    @Test func aProbeOrASeedConvertsNothingAndHomeIsNeverConverted() throws {
        for load in [Load.light, .heavy, .seed(.relay)] {
            var s = Self.late()
            _ = try Self.approach(&s, s.state.system.planets[1], load: load)
            s.advance(steps: 400)
            #expect(s.state.rings.isEmpty)
        }
        var s = Self.late()
        let id = try Self.approach(&s, s.state.system.home, speed: 5)
        s.advance(steps: 1800)
        // (it went by: Tide's core is half a unit across)
        #expect(s.state.rings.isEmpty && s.state.probe(id) != nil)
    }

    @Test func aBuilderThatIsLostComesBack() throws {
        // Into the star; past the edge; called home; into the core of a planet it has converted.
        for way in 0..<4 {
            var s = Self.late(), id = BodyID(0)
            switch way {
            case 0: id = try s.put(Vec2(60, 0), Vec2(-40, 0), load: .builder)
            case 1: id = try s.put(Vec2(-570, 0), Vec2(-60, 0), load: .builder)
            case 2:
                id = try s.put(radius: 200, angle: 0, load: .builder)
                try s.commit(.retire(id), atStep: 30)
            default:
                s.state.rings.append(Ring(s.state.system.planets[1], born: 0))
                id = try Self.approach(&s, s.state.system.planets[1])
            }
            let rings = s.state.rings
            var lost: Int?
            while lost == nil, s.step < 1200 {
                s.stepOnce()
                if s.takeEvents().contains(where: { if case .lost(id, _, _, _) = $0 { true } else { false } }) { lost = s.step }
            }
            let step = try #require(lost, "way \(way)")
            #expect(s.state.rings == rings && s.state.probes.isEmpty && !s.state.isBuilderReady && s.state.cooling.isEmpty)
            let back = try #require(s.state.builderBack)
            #expect((step + 1199...step + 1200).contains(back))
            s.advance(steps: back - s.step)
            #expect(s.state.isBuilderReady && s.takeEvents().contains(.builderReady))
        }
    }

    /// As many as there can be, and then there is no more builder.
    @Test func theBuilderConvertsEveryPlanetOnce() throws {
        for system in try [CyclerSystem.classic, SystemTests.crowded()] {
            var s = Self.late(system)
            for planet in system.slingers.reversed() {
                #expect(s.state.isBuilderReady)
                _ = try Self.approach(&s, planet)
                while s.state.rings[planet.id] == nil, s.step < 60_000 { s.stepOnce() }
                s.advance(steps: 1300)
            }
            #expect(s.state.rings.map(\.planet) == system.slingers.reversed().map(\.id))
            #expect(s.state.stage == 6 && !s.state.isBuilderReady && s.state.builderBack == nil && !s.state.hasPlanetToConvert)
        }
    }

    // MARK: Nothing the engine knows of

    /// A probe goes past a planet as it did, whether it has been converted or not; the slingshot is as it was too.
    @Test func aConvertedPlanetPullsAndSlingsAsBefore() throws {
        var plain = Self.late()
        let dune = plain.state.system.planets[1], id = try Self.approach(&plain, dune, speed: 25, load: .light)
        plain.world = try plain.world.removing(ships: [id])
        // (aside from its middle, so that it isn't hit)
        let at = dune.rail.state(atStep: 0, dt: dt), out = at.position * (1 / at.position.length), aside = at.velocity * (1 / at.velocity.length)
        plain.world = try plain.world.adding(.ship(id: id, position: at.position - out * 60 + aside * 22, velocity: at.velocity + out * 25, radius: Cycler.probeRadius))
        var converted = plain
        converted.state.rings.append(Ring(dune, born: 0))
        plain.advance(steps: 6000)
        converted.advance(steps: 6000)
        #expect(plain.world == converted.world && plain.world.body(id) != nil)
        func slings(_ s: inout CyclerSession) -> [CyclerEvent] { s.takeEvents().filter { if case .slingshot = $0 { true } else { false } } }
        let before = slings(&plain)
        #expect(!before.isEmpty && slings(&converted) == before)
    }

    // MARK: The preview

    @Test func thePreviewIsTheFlightThroughAConversion() throws {
        var s = Self.late()
        // A gate in the way does nothing to it, in the game or ahead.
        _ = try s.putStation(.gate, radius: 200, angle: -1)
        let (launch, step) = try #require(try Self.wayTo(s.state.system.planets[1], from: s))
        var ahead = try #require(s.predictor(launch: launch, atStep: step))
        let road = try ahead.run(), end = try #require(road.end)
        #expect(road.converts == BodyID(3) && end.reason == nil && end.body == BodyID(3))
        let read = s.state.readPath(road)
        #expect(read.converts == .init(sample: road.steps.count - 1, place: BodyID(3)))
        #expect(read.gates.isEmpty && read.returns.isEmpty && read.rocks.isEmpty && read.sling.allSatisfy { $0 == nil } && read.glow.allSatisfy { $0 == 0 })
        let start = s.checkpoint()
        try s.commit(.launch(launch), atStep: step)
        expectFlown(road, by: &s)
        #expect(s.state.rings.isEmpty)
        s.advance(steps: end.step - s.step)
        #expect(s.state.rings.map(\.planet) == [BodyID(3)] && s.state.rings[0].born == end.step)
        #expect(s.takeEvents().contains(.convert(probe: road.probe.id, planet: BodyID(3), position: end.position)))
        // And again from the log.
        s.advance(steps: 2000)
        var again = CyclerSession.replay(from: start, log: s.log)
        again.advance(steps: s.step - again.step)
        expectSame(again, s)

        // One already converted is only a planet: the same road ends in its core, or goes on.
        #expect(s.state.isBuilderReady)
        let (next, then) = try #require(try Self.wayTo(s.state.system.planets[2], from: s))
        ahead = try #require(s.predictor(launch: next, atStep: then))
        #expect(try ahead.run().converts == BodyID(4))
    }

    /// A nudge turns it onto a planet, slowly, and it is previewed.
    @Test func aNudgedBuilderFliesAsPreviewed() throws {
        var s = Self.late()
        let id = try s.put(radius: 200, angle: 0.2, load: .builder), nudge = Nudge(probe: id, deltaV: Vec2(3, 7), startStep: Cycler.lead)
        var ahead = try #require(s.predictor(probe: id, nudge: nudge))
        let road = try ahead.run(seconds: 30)
        try s.commit(.nudge(nudge))
        s.advance(steps: Cycler.lead + 1)
        let burn = try #require(s.world.activeBurn(for: id))
        #expect(burn.endStep - burn.startStep == 77)  // 7.6 u/s at 12 u/s²
        expectFlown(road, by: &s)
    }

    /// The first throw straight ahead that takes the builder to `planet`, by the phases and then by trying.
    static func wayTo(_ planet: CyclerSystem.Planet, from s: CyclerSession) throws -> (Launch, Int)? {
        for wait in stride(from: Cycler.lead, to: 9000, by: 60) {
            let home = s.state.system.home, r = home.orbitRadius, mu = s.state.system.starMass, a = (r + planet.orbitRadius) / 2
            let v = home.rail.state(atStep: s.step + wait, dt: dt).velocity
            let launch = Launch(direction: v * (1 / v.length), dv: (mu * (2 / r - 1 / a)).squareRoot() - (mu / r).squareRoot() + 0.3, load: .builder)
            guard var ahead = s.predictor(launch: launch, atStep: s.step + wait) else { continue }
            if try ahead.run(seconds: 80).converts == planet.id { return (launch, s.step + wait) }
        }
        return nil
    }
}
