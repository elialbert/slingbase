import Foundation
import SlingCore
import Testing
@testable import CyclerCore

/// The endgame (0028): the builder, the panels it makes of planets, the rings those grow into, and the end.
struct EndgameTests {
    /// A game at the builder's stage.
    static func late(_ system: CyclerSystem = .classic) -> CyclerSession {
        var s = CyclerSession(system: system)
        s.state.stage = Cycler.builderStage
        return s
    }

    // MARK: The last stage

    @Test func theLastStageGivesTideOneBuilder() throws {
        var s = CyclerSession()
        s.state.stage = 7
        #expect(!s.state.isBuilderReady && !s.state.canLaunch(.builder))
        try s.launch(0, 6, .builder)
        s.advance(steps: 1)
        #expect(s.state.probes.isEmpty)
        s.state.total = 4999
        s.advance(steps: 1)
        #expect(s.state.stage == 7)
        s.state.total = 5000
        s.advance(steps: 1)
        #expect(s.state.stage == 8 && s.takeEvents().contains(.stage(8)))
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
        s.state.stage = 7
        s.state.flow.peak = 1400
        s.advance(steps: 1)
        #expect(s.state.stage == 8)
    }

    /// The golden game (`GoldenTests`) is the web's to the end: it never comes to the endgame, which the web hasn't got.
    @Test func theGoldenGameNeverReachesTheEndgame() throws {
        let golden = try Golden.load(), last = try #require(golden.game.minutes.last)
        #expect(last.total < Cycler.stages[Cycler.builderStage - 1].total && last.peak < Cycler.stages[Cycler.builderStage - 1].flow!)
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
            #expect(s.state.stage == Cycler.builderStage && !s.state.isBuilderReady && s.state.builderBack == nil && !s.state.hasPlanetToConvert)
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

    // MARK: Panels

    /// A game at the builder's stage with planets converted, the first `closed` of their rings closed.
    static func ringed(_ system: CyclerSystem = .classic, closed: Int = 0, open: Int = 1) -> CyclerSession {
        var s = late(system)
        for (k, planet) in system.slingers.prefix(closed + open).enumerated() {
            s.state.rings.append(Ring(planet, born: 0))
            if k < closed { s.state.rings[k].built = s.state.rings[k].length }
        }
        return s
    }

    /// Ore beamed home for `seconds`: a full probe set down beside Tide, going as it goes. (`flown` at Tide's own pace.)
    static func deliver(_ s: inout CyclerSession, worth: Double, seconds: Double = 1.5) throws {
        let tide = s.world.body(Cycler.tide)!
        let id = try s.put(tide.position * 1.12, tide.velocity * 1.05, cargo: 40, worth: worth)
        s.advance(steps: Int(seconds * 120))
        try #require(s.state.probe(id)?.cargo == 0)
        try s.commit(.retire(id))
        s.advance(steps: 1)
    }

    @Test func aRingIsAnArcOfItsPlanetsTrackThatTurnsWithIt() throws {
        let atlas = CyclerSystem.classic.planets[2]
        var ring = Ring(atlas, born: 7)
        #expect(ring.planet == atlas.id && ring.born == 7 && ring.built == 40 && !ring.isClosed && abs(ring.length - 2 * .pi * 390) < 1e-9)
        ring.built = 400
        for step in [0, 777, 1_000_003] {
            let hub = atlas.rail.state(atStep: step, dt: dt).position, angle = atan2(hub.y, hub.x)
            #expect((ring.track.position(atStep: Double(step), dt: dt) - hub).length < 1e-6)
            func off(_ along: Double, _ out: Double) -> Double? { ring.distance(to: Vec2(angle: angle + along / 390, length: 390 + out), atStep: Double(step), dt: dt) }
            #expect(try abs(#require(off(0, 0))) < 1e-6 && abs(#require(off(199, 11)) - 11) < 1e-6 && abs(#require(off(-199, -11.9)) - 11.9) < 1e-6)
            #expect(off(201, 0) == nil && off(-201, 0) == nil && off(0, 12.1) == nil && off(0, -12.1) == nil && off(1200, 0) == nil)
        }
        // Closed, there is no gap in it anywhere, nor on the far side.
        ring.built = ring.length
        #expect(ring.isClosed && ring.halfAngle == .pi)
        for k in 0..<1000 { #expect(ring.distance(to: Vec2(angle: Double(k) * 0.01, length: 389), atStep: 5, dt: dt) != nil) }
    }

    /// Everywhere the rings take as much worth, all together.
    @Test func theRingsOfEverySystemCostTheSame() throws {
        #expect((2.4...2.6).contains(CyclerSystem.classic.ringCost))
        for system in try [CyclerSystem.classic, SystemTests.crowded()] {
            let worth = system.planets.reduce(0) { $0 + Ring($1, born: 0).length * system.ringCost }
            #expect(abs(worth - Cycler.ringsWorth) < 1e-6)
        }
    }

    @Test func oreGrowsTheOldestRingAndCarriesOver() throws {
        // Before there is one, nothing.
        var s = Self.late()
        try Self.deliver(&s, worth: 90)
        #expect(s.state.rings.isEmpty && abs(s.state.total - 90) < 1e-9)
        // Then a unit for every two and a half of worth, and all else that worth does as before.
        s = Self.ringed(open: 2)
        try Self.deliver(&s, worth: 90)
        #expect(abs(s.state.rings[0].built - 40 - 90 / CyclerSystem.classic.ringCost) < 1e-9 && s.state.rings[1].built == 40)
        var plain = Self.late()
        try Self.deliver(&plain, worth: 90)
        #expect(s.state.total == plain.state.total && s.state.banked == plain.state.banked && s.state.goal == plain.state.goal
            && s.state.slots == plain.state.slots && s.state.flow == plain.state.flow && s.world == plain.world)
        // What closes the first is not lost to the second.
        s.state.rings[0].built = s.state.rings[0].length - 10
        _ = s.takeEvents()
        try Self.deliver(&s, worth: 90)
        #expect(s.state.rings[0].isClosed && s.state.rings[0].built == s.state.rings[0].length)
        #expect(abs(s.state.rings[1].built - 40 - (90 / CyclerSystem.classic.ringCost - 10)) < 1e-9)
        #expect(s.takeEvents().filter { if case .ringClosed = $0 { true } else { false } } == [.ringClosed(BodyID(3))])
        #expect(s.state.rings.count == 2)
    }

    /// A probe that goes round just inside a track, slowly overtaking the planet and its arc.
    func along(_ s: inout CyclerSession, _ planet: CyclerSystem.Planet, _ angle: Double, load: Load = .light, cargo: Double = 0) throws -> BodyID {
        let at = planet.rail.state(atStep: s.step, dt: dt).position
        return try s.put(radius: planet.orbitRadius - 4, angle: atan2(at.y, at.x) + angle, load: load, cargo: cargo)
    }

    @Test func builtPanelTakesOreAndRechargesAndWhatIsNotBuiltDoesNot() throws {
        let dune = CyclerSystem.classic.planets[1]
        for (built, isTaken) in [(1000.0, true), (300, false)] {
            var s = Self.ringed()
            s.state.rings[0].built = built
            // 1.2 rad ahead of its hub: 318 units along, where 500 are built or 150.
            let id = try along(&s, dune, 1.2, cargo: 40)
            s.edit(id) { $0.fuel = 3 }
            s.advance(steps: 60)
            let probe = try #require(s.state.probe(id)), delivered = s.takeEvents().filter { if case .deliver = $0 { true } else { false } }
            guard isTaken else {
                #expect(probe.cargo == 40 && probe.fuel == 3 && delivered.isEmpty && s.state.total == 0 && s.state.rings[0].built == built)
                continue
            }
            // Half a second of it, at the rates of Tide and a relay.
            #expect(abs(probe.cargo - 17.5) < 1e-9 && abs(probe.fuel - 12) < 1e-9 && abs(s.state.total - 22.5) < 1e-9 && abs(probe.brought - 22.5) < 1e-9)
            #expect(delivered.count == 5 && delivered.allSatisfy { if case .deliver(id, _, _, .panel(dune.id)) = $0 { true } else { false } })
            #expect(abs(s.state.rings[0].built - built - 22.5 / CyclerSystem.classic.ringCost) < 1e-9)
            // A seed and the builder recharge there too, as they do at a relay.
            for load in [Load.seed(.gate), .builder] {
                let other = try along(&s, dune, 1, load: load)
                s.edit(other) { $0.fuel = 3 }
                s.advance(steps: 60)
                #expect(abs(try #require(s.state.probe(other)).fuel - 12) < 1e-9)
            }
        }
    }

    @Test func handingOverAtPanelsAttunes() throws {
        var s = Self.ringed(closed: 2, open: 0)
        // Across Dune's ring, out and in again.
        let id = try s.put(Vec2(angle: 2.5, length: 240), Vec2(angle: 2.5, length: 25) + Vec2(angle: 2.5 + .pi / 2, length: 32))
        for _ in 0..<30_000 where !(s.state.probe(id)?.isAttuned(s.state.config) ?? true) {
            s.edit(id) { if $0.cargo < 1 { ($0.cargo, $0.worth) = (20, 20) } }
            s.stepOnce()
        }
        let events = s.takeEvents(), havens = events.compactMap { event -> Haven? in if case let .deliver(_, _, _, haven) = event { haven } else { nil } }
        #expect(events.contains(.attune(probe: id)) && havens.contains(.panel(BodyID(3))))
    }

    /// The preview's path is the flight's through a panel, and it says where that takes the ore.
    @Test func thePreviewIsTheFlightThroughAPanel() throws {
        var s = Self.ringed()
        s.state.rings[0].built = 1200
        let id = try s.put(Vec2(angle: 1.4, length: 235), Vec2(angle: 1.4, length: 25) + Vec2(angle: 1.4 + .pi / 2, length: 30), cargo: 40)
        var ahead = try #require(s.predictor(probe: id))
        let road = try ahead.run(seconds: 12), read = s.state.readPath(road)
        let pass = try #require(read.returns.first)
        #expect(pass.place == .panel(BodyID(3)) && abs(road.positions[pass.sample].length - 265) < 12)
        #expect(road.end == nil && road.converts == nil && read.converts == nil)
        s.advance(steps: 1)
        expectFlown(road, by: &s)
        #expect(s.takeEvents().contains { if case .deliver(id, _, _, .panel(BodyID(3))) = $0 { true } else { false } })
        // Where it isn't built, none.
        s = Self.ringed()
        #expect(s.state.readPath(road).returns.allSatisfy { $0.place != .panel(BodyID(3)) })
    }

    // MARK: Home last

    @Test func homesRingBeginsWhenEveryOtherIsClosedAndGrowsToo() throws {
        var s = Self.ringed(open: 1)
        s.state.rings[0].built = s.state.rings[0].length - 1
        try Self.deliver(&s, worth: 90)
        // One planet is still to be converted: ore has nowhere to go until it is.
        #expect(s.state.rings.count == 1 && s.state.rings[0].isClosed && s.state.isBuilderReady)
        try Self.deliver(&s, worth: 90)
        #expect(s.state.rings.count == 1 && s.state.rings[0].built == s.state.rings[0].length)
        s.state.rings.append(Ring(s.state.system.planets[2], born: s.step))
        s.state.rings[1].built = s.state.rings[1].length - 10
        _ = s.takeEvents()
        try Self.deliver(&s, worth: 90)
        #expect(s.state.rings.map(\.planet.rawValue) == [3, 4, 2])
        let home = s.state.rings[2]
        #expect(abs(home.built - 40 - (90 / CyclerSystem.classic.ringCost - 10)) < 1e-9 && home.track.radius == 165 && !s.state.isBuilderReady)
        let told = s.takeEvents().filter { event in [.ringClosed(BodyID(4)), .homeRing].contains(event) }
        #expect(told == [.ringClosed(BodyID(4)), .homeRing])
        // It takes ore where Tide's aura doesn't reach.
        s.state.rings[2].built = 600
        let id = try along(&s, s.state.system.home, 1, cargo: 10)
        s.advance(steps: 60)
        #expect(s.state.probe(id)?.cargo == 0)
        #expect(s.takeEvents().contains { if case .deliver(id, _, _, .panel(Cycler.tide)) = $0 { true } else { false } })
    }

    /// A game a moment from its end, with a few probes and a seed in flight and a gate.
    static func nearlyFinished() throws -> CyclerSession {
        var s = ringed(closed: 2, open: 0)
        s.state.slots = 8
        s.state.rings.append(Ring(s.state.system.home, born: 0))
        s.state.rings[2].built = s.state.rings[2].length - 20
        _ = try s.putStation(.gate, radius: 240, angle: 0.9)
        for k in 0..<3 { try s.put(radius: 200 + 20 * Double(k), angle: Double(k)) }
        try s.put(radius: 240, angle: 1.4, direction: -1, cargo: 10)
        try s.put(radius: 210, angle: 4, load: .seed(.relay))
        return s
    }

    @Test func whenHomesRingClosesTheGameIsFinishedAndNothingMoreIsLaunched() throws {
        var s = try Self.nearlyFinished()
        let tide = s.world.body(Cycler.tide)!
        let last = try s.put(tide.position * 1.12, tide.velocity * 1.05, cargo: 40, worth: 90)
        let begun = s.checkpoint()
        s.advance(steps: 600)
        let end = try #require(s.state.finished), events = s.takeEvents()
        #expect((1...600).contains(end) && s.state.rings.allSatisfy { $0.isClosed } && s.state.rings.count == 3)
        #expect(events.filter { [.ringClosed(Cycler.tide), .finished].contains($0) } == [.ringClosed(Cycler.tide), .finished])
        #expect(s.state.probe(last) != nil)

        // Nothing can be launched, of any kind.
        #expect(s.state.slotsReady > 0)
        let id = s.state.nextID, all: [Load] = [.light, .heavy, .seed(.relay), .seed(.gate), .builder]
        for load in all {
            #expect(!s.state.canLaunch(load))
            try s.launch(1, 6, load)
        }
        try s.launch(1, 6)
        let before = s.state
        s.advance(steps: 1)
        #expect(s.state.nextID == id && s.takeEvents().isEmpty)

        // What flies flies on, as its road says (through a gate too); nothing else changes.
        for probe in s.state.probes {
            var ahead = try #require(s.predictor(probe: probe.id)), flown = s
            let road = try ahead.run(seconds: 40), read = s.state.readPath(road)
            #expect(read.returns.isEmpty && read.rocks.isEmpty && read.sling.allSatisfy { $0 == nil })
            expectFlown(road, by: &flown)
        }
        s.advance(steps: 24_000)
        let after = s.takeEvents()
        #expect(after.contains { if case .gate = $0 { true } else { false } })
        #expect(after.allSatisfy { event in
            switch event {
            case .gate, .lost: true
            default: false
            }
        })
        #expect(s.state.total == before.total && s.state.rocks == before.rocks && s.state.flow == before.flow && s.state.rings == before.rings
            && s.state.stage == before.stage && s.state.finished == end && s.state.comet == before.comet)
        // Letting one go, nudging one and folding a station up are still there to be done.
        let probe = try #require(s.state.probes.first).id
        try s.commit(.reclaim(StationID(slot: 0)))
        try s.commit(.retire(probe))
        s.advance(steps: 1)
        #expect(s.state.stations.isEmpty && s.state.probe(probe) == nil)

        // And all of it is the same again from the log.
        var again = CyclerSession.replay(from: begun, log: s.log)
        again.advance(steps: s.step - again.step)
        expectSame(again, s)
    }

    /// The step it finishes in is the last in which anything is taken, and only until then: the
    /// probes after the one that closes the ring do no more than fly on.
    @Test func nothingIsTakenAfterTheRingClosesInTheSameStep() throws {
        var s = Self.ringed(closed: 2, open: 0)
        s.state.slots = 8
        s.state.rings.append(Ring(s.state.system.home, born: 0))
        s.state.rings[2].built = s.state.rings[2].length - 1e-3
        let gate = try s.putStation(.gate, radius: 240, angle: 0.9)
        // (rocks regrow every twelfth step: the next is one)
        s.advance(steps: 11 - s.step)
        s.state.rocks[0].ore = 1
        s.state.banked = s.state.goal
        let tide = s.world.body(Cycler.tide)!, dune = s.world.body(BodyID(3))!, now = Double(s.step)
        // Two in Tide's reach; and after them one at a rock, one past its nearest to Dune, one at the gate and one at the edge.
        let first = try s.put(tide.position * 1.12, tide.velocity, cargo: 40), second = try s.put(tide.position * 0.88, tide.velocity, cargo: 40)
        let skimming = try s.put(s.state.rocks[20].track.position(atStep: now, dt: dt), .zero)
        let slung = try s.put(dune.position * 1.1, dune.velocity)
        s.edit(slung) { ($0.fuel, $0.passes[0]) = (5, .init(distance: 1, counted: false)) }
        let pushed = try s.put(gate.orbit.position(atStep: now, dt: dt), Vec2(20, 0)), lost = try s.put(Vec2(580, 0), Vec2(50, 0))
        let before = s, roads = try [second, slung, pushed].map { id in
            var ahead = try #require(s.predictor(probe: id))
            return try ahead.run(seconds: 5)
        }
        _ = s.takeEvents()
        s.stepOnce()
        #expect(s.step == 12 && s.state.finished == 12)
        let events = s.takeEvents(), worth = try #require(s.state.probe(first)).brought
        #expect(worth > 0 && s.state.total == before.state.total + worth && s.state.banked == before.state.banked + worth)
        #expect(events.last == .finished && events.count { $0 == .finished } == 1 && events.contains(.ringClosed(Cycler.tide)))
        #expect(events.contains(.gate(probe: pushed, station: gate.id)) && events.contains { if case .lost(lost, .escape, _, _) = $0 { true } else { false } })
        #expect(!events.contains { event in
            switch event {
            case .slot, .stage, .slingshot, .skim(second, _, _, _), .skim(skimming, _, _, _), .deliver(second, _, _, _): true
            default: false
            }
        })
        for id in [second, skimming, slung] { #expect(s.state.probe(id) == before.state.probe(id)) }
        #expect(s.state.slots == before.state.slots && s.state.goal == before.state.goal && s.state.rocks[0].ore == 1 && s.state.rocks[20] == before.state.rocks[20])

        // The preview is the flight through that step, and the log gives it again.
        for road in roads {
            var flown = before
            expectFlown(road, by: &flown)
        }
        s.advance(steps: 1200)
        var again = CyclerSession.replay(from: before.checkpoint(), log: before.log)
        again.advance(steps: s.step - again.step)
        expectSame(again, s)
    }

    @Test func aRingThatIsNotThereIsNotGiven() async {
        await #expect(processExitsWith: .failure) { _ = Rings()[0] }
        await #expect(processExitsWith: .failure) { _ = EndgameTests.ringed(closed: 2, open: 0).state.rings[-1] }
        await #expect(processExitsWith: .failure) {
            var s = EndgameTests.ringed()
            s.state.rings[1] = s.state.rings[0]
        }
    }

    // MARK: Saved

    /// A game in the middle of it, in a system of four other planets: one ring closed, one open, the builder in flight.
    static func inTheMiddle() throws -> CyclerSession {
        var s = try SaveTests.fixture("v2-generated.sav").session
        s.advance(steps: 1)
        try #require(s.state.isBuilderReady)
        func send(_ s: inout CyclerSession, to planet: CyclerSystem.Planet) throws -> PredictedPath {
            let (launch, step) = try #require(try wayTo(planet, from: s))
            var ahead = try #require(s.predictor(launch: launch, atStep: step))
            let road = try ahead.run()
            try s.commit(.launch(launch), atStep: step)
            return road
        }
        for k in 1...2 {
            let end = try #require(try send(&s, to: s.state.system.planets[k]).end)
            s.advance(steps: end.step + 1300 - s.step)
            try #require(s.state.rings.count == k)
            // (all but the last of it, which the probes bring)
            if k == 1 { s.state.rings[0].built = s.state.rings[0].length - 5 }
        }
        while !s.state.rings[0].isClosed || s.state.rings[1].built < 45 {
            if s.state.slotsReady > 0, s.pending.isEmpty { try s.launch(1.6, 11) }
            s.advance(steps: 60)
            try #require(s.step < 60_000)
        }
        let road = try send(&s, to: s.state.system.planets[3])
        s.advance(steps: (road.steps[0] + road.end!.step) / 2 - s.step)
        s.trimLog(keeping: 0)
        _ = s.takeEvents()
        return s
    }

    /// One that is finished, with probes still in flight.
    static func finished() throws -> CyclerSession {
        var s = try nearlyFinished()
        let tide = s.world.body(Cycler.tide)!
        try s.put(tide.position * 1.12, tide.velocity * 1.05, cargo: 40, worth: 90)
        s.advance(steps: 900)
        try #require(s.state.finished != nil)
        _ = s.takeEvents()
        return s
    }

    /// Saved at every kind of moment and gone on with, it is the game that was never saved.
    @Test func anEndgameSavedAndGoneOnWithIsTheSame() throws {
        var s = try SaveTests.fixture("v3-endgame.sav").session, saves: [(CyclerSession, String)] = [], seen: Set<String> = []
        func save(_ kind: String) throws {
            guard seen.insert(kind).inserted else { return }
            let read = try CyclerSave(data: CyclerSave(session: s).encoded()).session
            #expect(read.state == s.state && read.world.bodies == s.world.bodies && Array(read.pending) == Array(s.pending), "\(kind)")
            saves.append((read, kind))
        }
        let builder = try #require(s.state.probes.first { $0.isBuilder }).id
        try save("in flight")
        for _ in 0..<9000 {
            if s.state.probe(builder) == nil, s.state.builderBack != nil { try save("on its way back") }
            if s.state.rings.count == 3 { try save("three rings") }
            if s.state.isBuilderReady, s.pending.isEmpty { try s.commit(.launch(Launch(direction: s.heading(0.2), dv: 9, load: .builder)), atStep: s.step + Cycler.lead) }
            if s.pending.contains(where: { if case let .launch(l) = $0.action { l.load == .builder } else { false } }) { try save("asked for") }
            if let next = s.state.probes.first(where: { $0.isBuilder && $0.id != builder }) {
                try save("the next")
                if next.fuel == 30, s.step - next.born == 200 { try s.commit(.nudge(Nudge(probe: next.id, deltaV: Vec2(4, 1), startStep: s.step + Cycler.lead))) }
                if !s.world.activeBurns.isEmpty { try save("burning") }
            }
            s.stepOnce()
        }
        #expect(seen == ["in flight", "on its way back", "three rings", "asked for", "the next", "burning"])
        for (read, kind) in saves {
            var again = CyclerSession.replay(from: read.checkpoint(), log: s.log)
            again.advance(steps: s.step - again.step)
            #expect(again.world == s.world && again.state == s.state, "\(kind)")
        }
    }

    /// What the rules could not have come to, and could not go on from, is refused.
    @Test func ringsThatMakeNoSenseAreRefused() throws {
        func open(_ s: CyclerSession) throws { _ = try CyclerSave(data: CyclerSave(session: s).encoded()) }
        let good = Self.ringed(closed: 1)
        #expect(throws: Never.self) { try open(good) }
        let changes: [(inout CyclerState) -> Void] = [
            { $0.finished = 0 },
            // Closed all of them, and home's not begun; and begun before they are closed.
            { $0.rings[1].built = $0.rings[1].length },
            { $0.rings.append(Ring($0.system.home, born: 0)) },
            { $0.rings.append(Ring($0.system.planets[1], born: 0)) },
            { $0.rings[1].built = $0.rings[1].length + 1 },
            { $0.rings[1].built = -1 },
            // Every planet has been converted: there is no builder.
            { $0.builderBack = 50 },
            // Rings before the stage the builder comes with.
            { $0.stage = Cycler.builderStage - 1 },
        ]
        for (k, change) in changes.enumerated() {
            var bad = good
            change(&bad.state)
            #expect(throws: CyclerSaveError.self, "\(k)") { try open(bad) }
        }
        // Two builders at once.
        var two = Self.late()
        try two.put(radius: 200, angle: 0, load: .builder)
        #expect(throws: Never.self) { try open(two) }
        // (nor is there one, in flight or on its way back, before its stage)
        two.state.stage = Cycler.builderStage - 1
        #expect(throws: CyclerSaveError.self) { try open(two) }
        two.state.stage = Cycler.builderStage
        two.state.builderBack = 50
        #expect(throws: CyclerSaveError.self) { try open(two) }
        var back = Self.late()
        back.state.builderBack = 50
        #expect(throws: Never.self) { try open(back) }
        back.state.stage = Cycler.builderStage - 1
        #expect(throws: CyclerSaveError.self) { try open(back) }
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
