import Foundation
import SlingCore
import Testing
@testable import CyclerCore

/// The behaviours of web/test/cycler.test.ts, one test each, in its order; the
/// web's name for each is its display name.
@Suite("cycler: probes that never stop")
struct CyclerTests {
    let c = CyclerConfig()

    @Test("replays bit for bit from a checkpoint and the log, through skims, deliveries, a nudge and a retirement")
    func replays() throws {
        var s = CyclerSession()
        try s.launch(1.6, 6)
        s.advance(steps: 700)
        try s.launch(2.4, 3.5)
        let start = s.checkpoint()
        s.advance(steps: 1500)
        try s.commit(.nudge(Nudge(probe: BodyID(100), deltaV: Vec2(0.6, 0.8) * 3, startStep: s.step + 12)))
        s.advance(steps: 4000)
        try s.launch(0.4, 14)
        try s.commit(.retire(BodyID(101)), atStep: s.step + 300)
        s.advance(steps: 6000)
        #expect(s.state.total > 0)
        var r = CyclerSession.replay(from: start, log: s.log)
        r.advance(steps: s.step - r.step)
        expectSame(s, r)
    }

    @Test("flies the previewed path exactly, launch and nudge")
    func previewIsTheFlight() throws {
        var s = CyclerSession()
        let step = s.step + Cycler.lead, launch = Launch(direction: s.heading(1.2), dv: 5)
        var ahead = try #require(s.predictor(launch: launch, atStep: step))
        let road = try ahead.run(seconds: 25)
        #expect(road.steps.first == step)
        #expect(road.steps.count == 374)  // 2988 steps, every 8
        try s.commit(.launch(launch), atStep: step)
        expectFlown(road, by: &s)

        let nudge = Nudge(probe: BodyID(100), deltaV: Vec2(-0.8, 0.6) * 4, startStep: s.step + Cycler.lead)
        ahead = try #require(s.predictor(probe: BodyID(100), nudge: nudge))
        let bent = try ahead.run(seconds: 25)
        ahead = try #require(s.predictor(probe: BodyID(100)))
        let straight = try ahead.run(seconds: 25)
        #expect(bent.steps.count == 376)
        #expect((bent.positions[375] - straight.positions[375]).length > 10)
        try s.commit(.nudge(nudge))
        expectFlown(bent, by: &s)
        #expect(s.step == bent.steps.last)
    }

    @Test("delivers where the preview lights a bead")
    func deliversWhereThePreviewSays() throws {
        var tried = 0
        for k in 0..<20 where tried < 4 {
            var s = CyclerSession()
            let launch = Launch(direction: s.heading(Double(k) * 0.314), dv: 6)
            var ahead = try #require(s.predictor(launch: launch, atStep: s.step))
            let road = try ahead.run(), read = s.state.readPath(road)
            // One that has ore aboard by the time it is home.
            guard road.end == nil, let home = read.returns.first(where: { read.glow[..<$0.sample].contains { $0 > 0 } }) else { continue }
            tried += 1
            #expect(home.place == .tide)
            try s.commit(.launch(launch))
            s.advance(steps: road.steps[home.sample] - s.step)
            #expect(s.distance(BodyID(100), to: Cycler.tide) < c.deliveryRadius)
            // The bead is the nearest sample, 8 steps apart: delivery has begun by the next one.
            s.advance(steps: 8)
            #expect(s.state.total > 0)
        }
        #expect(tried == 4)
    }

    @Test("skims more going with the belt than against it, at the same distance")
    func skimsMoreWithTheBelt() throws {
        func pass(_ direction: Double) throws -> Double {
            var s = CyclerSession()
            // Far from any planet the whole way; two seconds either way.
            let planets = s.state.system.planets.map { s.world.body($0.id)!.position }
            func room(_ angle: Double) -> Double { planets.map { ($0 - Vec2(angle: angle, length: 220)).length }.min()! }
            let angle = (0..<24).map { Double($0) / 24 * 6.283 }.max { room($0) < room($1) }!
            try s.put(radius: 220, angle: angle, direction: direction)
            s.advance(steps: 240)
            return s.state.probes[0].cargo
        }
        #expect(try pass(1) > pass(-1))
        func flow(_ d: Double, _ v: Double) -> Double { skimFlow(c, distance: d, relativeSpeed: v, reach: c.skimRadius) }
        #expect(flow(5, 5) / flow(5, 80) >= 3)
        #expect(flow(c.skimRadius, 0) == 0)
    }

    @Test("never touches a probe: skimming and beaming leave it in pure free fall")
    func neverTouchesAProbe() throws {
        var s = CyclerSession()
        try s.launch(2, 5)
        s.advance(steps: 1)
        var alone = s.world
        s.advance(steps: 9000)
        try alone.advance(steps: 9000)
        #expect(s.state.total > 0)
        #expect(s.world.body(BodyID(100)) == alone.body(BodyID(100)))
        #expect(alone.body(BodyID(100))?.crash == nil)
    }

    @Test("taking a probe away leaves the others bit for bit as they were")
    func takingAProbeAway() throws {
        var s = CyclerSession()
        try s.launch(1, 6)
        try s.launch(2, 4)
        s.advance(steps: 900)
        try s.commit(.nudge(Nudge(probe: BodyID(101), deltaV: Vec2(5, 0), startStep: s.step)))
        s.advance(steps: 3)
        #expect(s.world.activeBurns.count == 1)
        var with = s, without = s
        try without.commit(.retire(BodyID(100)))
        with.advance(steps: 2000)
        without.advance(steps: 2000)
        #expect(without.world.body(BodyID(100)) == nil)
        #expect(with.world.body(BodyID(100)) != nil)
        #expect(without.world.body(BodyID(101)) == with.world.body(BodyID(101)))
    }

    @Test("gives a lost probe's slot back after a moment, and never launches more than there are slots")
    func slotsComeBack() throws {
        var s = CyclerSession()
        for k in 0..<5 { try s.launch(Double(k), 5) }
        s.advance(steps: 1)
        #expect(s.state.probes.count == 3)
        #expect(s.state.slotsReady == 0)
        try s.commit(.retire(BodyID(100)))
        s.advance(steps: 1)
        #expect(s.world.body(BodyID(100)) == nil)
        #expect(s.state.slotsReady == 0)
        s.advance(steps: Int(Cycler.cooldown) * 120)
        #expect(s.state.slotsReady == 1)
    }

    @Test("lights new slots as worth comes home, up to the most there are")
    func lightsSlots() {
        var config = c
        config.maxProbes = 5
        var s = CyclerSession(config: config)
        s.state.banked = 1e4
        s.advance(steps: 1)
        #expect(s.state.slots == 5)
        #expect(s.state.banked < s.state.goal)
    }

    @Test("comets come on time, on a parabola round the star, and are gone between")
    func cometsComeAndGo() throws {
        for n in 0..<6 {
            let k = Comet(number: n, config: c, system: .classic)
            if n > 0 {
                let gap = k.periapsisTime - Comet(number: n - 1, config: c, system: .classic).periapsisTime
                #expect(gap > c.cometEvery * 0.8 && gap < c.cometEvery * 1.2)
            }
            #expect(abs(k.position(at: k.periapsisTime).length - k.periapsisDistance) < 1e-9)
            #expect(Comet.present(at: k.periapsisTime, config: c, system: .classic) == k)
            #expect(Comet.present(at: k.periapsisTime + k.span + 0.5, config: c, system: .classic) == nil)
            // Escape speed everywhere (a parabola), by a centred difference; 1e-3 relative is the difference's own error.
            for t in [-k.span * 0.9, -3, 0.7, k.span * 0.5] {
                let h = 1e-3, at = k.periapsisTime + t
                let v = (k.position(at: at + h) - k.position(at: at - h)).length / (2 * h), r = k.position(at: at).length
                #expect(abs(v / (2 * CyclerSystem.classic.starMass / r).squareRoot() - 1) < 1e-3)
                #expect(r < CyclerSystem.classic.lost * 1.001)
            }
        }
        var none = c
        none.comets = false
        #expect(Comet.present(at: Comet(number: 0, config: c, system: .classic).periapsisTime, config: none, system: .classic) == nil)
    }

    @Test("a probe riding a comet's tail fills with its rich dust, and it replays")
    func ridesACometsTail() throws {
        var s = CyclerSession()
        let k = Comet(number: 0, config: c, system: .classic)
        s.advance(steps: Int(((k.periapsisTime - 2) / dt).rounded()))
        #expect(s.takeEvents().contains(.comet(0)))
        // Beside the third mote, going its way.
        let mote = k.mote(2, at: Double(s.step) * dt, dt: dt)
        let id = try s.put(mote.position + Vec2(3, 0), mote.velocity)
        let start = s.checkpoint()
        s.advance(steps: 180)
        let p = try #require(s.state.probe(id))
        #expect(p.cargo > 5)
        // (all of it dust, of grade 6 at least; the two sums round apart in the last place)
        #expect(p.worth / p.cargo >= 6 - 1e-12)
        #expect(s.state.comet.ore.reduce(0, +) < Comet.untouched.reduce(0, +))
        #expect(s.takeEvents().contains { if case .skim(_, .mote, _, _) = $0 { true } else { false } })
        var r = CyclerSession.replay(from: start, log: s.log)
        r.advance(steps: 180)
        expectSame(s, r)
        // The road ahead shows the comet's dust once it is here, and not before it has come.
        var ahead = try #require(CyclerSession.replay(from: start, log: []).predictor(probe: id))
        let road = try ahead.run(seconds: 1.5)
        let seen = start.state.readPath(road)
        #expect(seen.rich.contains(true))
        #expect(try #require(seen.cometSample) >= 0)
        let early = CyclerState(config: c).readPath(road, now: 0)
        #expect(!early.rich.contains(true))
        #expect(early.cometSample == nil)
    }

    @Test("a full hold trades up: richer ore pushes out what it held, poorer ore is left alone")
    func tradesUp() throws {
        func beside(grade: Double, held: Double) throws -> (probe: Probe, rock: Rock, skims: Int) {
            var s = CyclerSession()
            let k = try #require(s.state.rocks.firstIndex { $0.grade == grade }), track = s.state.rocks[k].track
            let at = track.position(atStep: 0, dt: dt)
            let id = try s.put(at * 1.01, track.velocity(at: at), cargo: c.cargoCap, worth: c.cargoCap * held)
            s.advance(steps: 120)
            return (try #require(s.state.probe(id)), s.state.rocks[k], s.takeEvents().kinds["skim"] ?? 0)
        }
        let hold = c.cargoCap
        // Full of belt ore beside a trojan: the hold is no fuller and worth more.
        let up = try beside(grade: 5, held: 1)
        #expect(up.probe.cargo == hold)
        #expect(up.probe.worth > hold * 1.5)
        #expect(up.probe.worth <= hold * 5)
        #expect(up.rock.ore < up.rock.cap)
        #expect(up.skims > 0)
        // Full of trojan ore beside a belt rock: nothing happens.
        let down = try beside(grade: 1, held: 5)
        #expect(down.probe.worth == hold * 5)
        #expect(down.rock.ore == down.rock.cap)
        #expect(!Hold(cargo: 40, worth: 40, capacity: 40).takes(grade: 1))
        #expect(Hold(cargo: 39, worth: 39 * 8, capacity: 40).takes(grade: 1))
    }

    @Test("three loads home with no nudge between attune a probe; a nudge undoes it")
    func attunes() throws {
        var s = CyclerSession()
        // Round the other way just outside Tide's track, between the belts: it meets Tide twice a lap and skims nothing.
        let id = try s.put(radius: 177, angle: 0, direction: -1)
        var passes = 0, wasInside = false
        for _ in 0..<(120 * 60) where passes < 3 {
            s.stepOnce()
            let inside = s.distance(id, to: Cycler.tide) < s.state.aura
            if !inside, wasInside {
                passes += 1
                if passes < 3 { #expect(!s.state.probe(id)!.isAttuned(c)) }
            }
            if !inside { s.edit(id) { $0.cargo = 5; $0.worth = 5 } }
            wasInside = inside
        }
        #expect(passes == 3)
        var p = try #require(s.state.probe(id))
        #expect(p.streak == 3)
        #expect(p.isAttuned(c))
        #expect(s.takeEvents().kinds["attune"] == 1)
        let tuned = p.reach(c)
        p.streak = 0
        #expect(abs(tuned / p.reach(c) - c.attuneReach) < 1e-12)
        // A light touch is let off (all of `gentleNudge`, whether it takes one step or five)...
        for dv in [0.3, c.gentleNudge] {
            try s.commit(.nudge(Nudge(probe: id, deltaV: Vec2(0, dv), startStep: s.step + 2)))
            s.advance(steps: 12)
            #expect(s.state.probe(id)?.streak == 3)
        }
        #expect(s.takeEvents().kinds["detune"] == nil)
        // ...a real push is not.
        try s.commit(.nudge(Nudge(probe: id, deltaV: Vec2(0, c.gentleNudge + 0.5), startStep: s.step + 2)))
        s.advance(steps: 6)
        #expect(s.state.probe(id)?.streak == 0)
        #expect(s.takeEvents().contains(.detune(probe: id)))
    }

    @Test("a slingshot overdrives the skim: twice the ore for a while")
    func overdrive() throws {
        func pass(over: Bool) throws -> Double {
            var s = CyclerSession()
            // Beside a belt rock, going its way: the only thing that differs is the overdrive.
            let track = s.state.rocks[20].track, at = track.position(atStep: 0, dt: dt)
            let id = try s.put(at * 1.03, track.velocity(at: at))
            if over { s.edit(id) { $0.overdriveEnd = 1_000_000_000 } }
            s.advance(steps: 60)
            return try #require(s.state.probe(id)).cargo
        }
        #expect(try pass(over: false) > 0)
        #expect(abs(try pass(over: true) / pass(over: false) - c.overdriveBoost) < 1e-6)
        // And passing Dune is what starts it.
        var s = CyclerSession()
        let dune = try #require(s.world.body(Cycler.dune))
        let id = try s.put(dune.position + Vec2(30, 0), dune.velocity + Vec2(0, 9))
        s.edit(id) { $0.fuel = 10 }
        s.advance(steps: 240)
        #expect(s.takeEvents().contains { if case .slingshot(id, Cycler.dune, _) = $0 { true } else { false } })
        let p = try #require(s.state.probe(id))
        #expect(p.overdriveEnd > s.step + 120 * Int(c.overdriveSec - 3))
        #expect(p.fuel == 10 + c.slingshotCharge)
    }

    @Test("what Tide banks wakes the system in stages: a wider aura, a relay seed, a gate seed, heavy probes by choice, more seeds")
    func stages() throws {
        var s = CyclerSession()
        #expect(s.state.aura == c.deliveryRadius)
        #expect(s.state.seedsReady(.relay) == 0)
        s.state.total = Cycler.stages[1].total
        s.advance(steps: 1)
        #expect(s.state.stage == 2)
        #expect(s.takeEvents().filter { $0.kind == "stage" } == [.stage(1), .stage(2)])
        #expect(s.state.aura == c.deliveryRadius * Cycler.auraGrow)
        #expect(s.state.seedsReady(.relay) == 1)
        #expect(s.state.seedsReady(.gate) == 0)
        // Every fourth slot can be a heavy probe from stage 4: flown unless a light one is asked for.
        #expect(!s.state.nextIsHeavy)
        #expect(!s.state.canLaunch(.heavy))
        s.state.total = Cycler.stages[3].total
        s.state.slots = 9
        s.advance(steps: 1)
        #expect(s.state.nextIsHeavy)
        try s.launch(1, 5, .light)
        try s.launch(2, 5)
        try s.launch(2.5, 5)
        try s.launch(3, 5, .heavy)
        s.advance(steps: 1)
        // (two of nine slots: a third heavy one is not to be had)
        #expect(s.state.probes.map(\.heavy) == [false, true, true])
        s.state.total = Cycler.stages[6].total
        s.advance(steps: 1)
        #expect(s.state.stage == 7)
        #expect(s.state.seedsReady(.relay) == 2)
        #expect(s.state.seedsReady(.gate) == 3)
        // No stages at all with the scale at nothing.
        var config = c
        config.stageScale = 0
        var q = CyclerSession(config: config)
        q.state.total = 1e6
        q.advance(steps: 1)
        #expect(q.state.stage == 0)
    }

    @Test("an orbit in closed form is the ellipse the engine flies round the star alone, either way round")
    func closedFormOrbits() throws {
        for (p, v) in [(Vec2(230, 0), Vec2(0, 34.2)), (Vec2(-120, 200), Vec2(30, 12)), (Vec2(150, -90), Vec2(8, -44)), (Vec2(260, 40), Vec2(-6, -30))] {
            let id = BodyID(100)
            var w = try World(config: Cycler.engine, bodies: [CyclerSession().world.body(Cycler.star)!]).adding(.ship(id: id, position: p, velocity: v, radius: Cycler.probeRadius))
            try w.advance(steps: 1)
            var b = try #require(w.body(id))
            let d = try #require(deployOrbit(position: b.position, velocity: b.velocity, atStep: w.step, config: c, system: .classic, dt: dt))
            #expect(d.snap == nil)
            // Where it is unfolded is where it was: rounding only.
            #expect((d.orbit.position(atStep: Double(w.step), dt: dt) - b.position).length < 1e-9)
            // A lap and a half on: the engine's leapfrog at this step drifts along the track by about 1e-4 of a unit
            // a lap at these speeds; 0.01 is far inside telling the two ways round apart (hundreds of units).
            try w.advance(steps: Int((1.5 * 2 * Double.pi / abs(d.orbit.meanMotion) / dt).rounded()))
            b = try #require(w.body(id))
            #expect((d.orbit.position(atStep: Double(w.step), dt: dt) - b.position).length < 0.01)
        }
        // Kepler's equation is solved to the last bits at the most stretched orbit allowed (1e-8 of 300 units).
        let e = Cycler.orbitMaxEccentricity
        let o = Orbit(semiMajorAxis: 300, eccentricity: e, periapsisAngle: 1, meanMotion: 0.1, meanAnomalyAtStart: 0)
        for k in 0..<400 {
            let at = o.position(atStep: Double(k * 19), dt: dt), angle = atan2(at.y, at.x) - o.periapsisAngle
            #expect(abs(at.length - 300 * (1 - e * e) / (1 + e * cos(angle))) < 1e-8)
        }
        // Not kept: open, through the star, out past the edge.
        for (x, vy) in [(200.0, 60.0), (200, 8), (500, 24)] {
            #expect(deployOrbit(position: Vec2(x, 0), velocity: Vec2(0, vy), atStep: 0, config: c, system: .classic, dt: dt) == nil)
        }
    }

    @Test("a seed is flung, unfolds into a relay that takes ore far from home, and folds up again; all of it replays")
    func seedsAndRelays() throws {
        var s = CyclerSession()
        s.state.stage = 2
        let start = s.checkpoint()
        // A seed has no slot of its own to take, and there is only the one.
        try s.launch(0.2, 9, .seed(.relay))
        try s.launch(0.4, 9, .seed(.relay))
        try s.launch(0.4, 9, .seed(.gate))
        s.advance(steps: 1)
        #expect(s.state.probes.map(\.seed) == [.relay])
        #expect(s.state.slotsReady == c.startProbes)
        #expect(s.state.seedsReady(.relay) == 0)
        #expect(s.state.probes[0].fuel == c.seedTank)
        // It skims nothing on the way out through the belt.
        s.advance(steps: 120 * 12)
        #expect(s.state.probes[0].cargo == 0)
        let b = try #require(s.world.body(BodyID(100)))
        let want = try #require(deployOrbit(position: b.position, velocity: b.velocity, atStep: s.step, config: c, system: .classic, dt: dt))
        try s.commit(.deploy(BodyID(100)))
        s.advance(steps: 1)
        let y = try #require(s.state.stations.first)
        #expect(y.id == StationID(slot: 0))
        #expect(y.kind == .relay)
        #expect(y.orbit == want.orbit)
        #expect(s.state.probes.isEmpty)
        #expect(s.world.body(BodyID(100)) == nil)
        #expect(s.state.seedsReady(.relay) == 0)
        // (as far as here nothing was done by hand: it replays)
        var r = CyclerSession.replay(from: start, log: s.log)
        r.advance(steps: s.step)
        expectSame(s, r)

        // A loaded probe keeping it company hands over, and is topped up.
        let now = y.orbit.position(atStep: Double(s.step), dt: dt), before = y.orbit.position(atStep: Double(s.step - 1), dt: dt)
        let id = try s.put(now + Vec2(3, 0), (now - before) * 120, cargo: 10)
        s.edit(id) { $0.fuel = 5 }
        s.advance(steps: 240)
        #expect(abs(s.state.total - 10) < 1e-9)
        #expect(abs(s.state.stations[0].relayed - 10) < 1e-9)
        #expect(s.takeEvents().contains { if case .deliver(id, _, _, .relay(y.id)) = $0 { true } else { false } })
        #expect(try #require(s.state.probe(id)).fuel > 15)
        // The road ahead shows the station as a place to come home to.
        s.edit(id) { $0.cargo = 5; $0.worth = 5 }
        var ahead = try #require(s.predictor(probe: id))
        #expect(s.state.readPath(try ahead.run(seconds: 5)).returns.map(\.place).contains(.relay(y.id)))
        // Folded up: nothing is there, and the seed is at Tide again after a while.
        try s.commit(.reclaim(y.id))
        s.advance(steps: 2)
        #expect(s.state.stations.isEmpty)
        #expect(s.state.seedsReady(.relay) == 0)
        s.advance(steps: Int(Cycler.reclaimCooldown) * 120)
        #expect(s.state.seedsReady(.relay) == 1)
        #expect(s.takeEvents().contains(.seedReady(.relay)))
        // A seed called home in flight comes back too.
        try s.launch(1, 6, .seed(.relay))
        s.advance(steps: 200)
        try s.commit(.retire(try #require(s.state.probes.first { $0.seed != nil }).id))
        s.advance(steps: 1)
        #expect(s.state.seedsReady(.relay) == 0)
        s.advance(steps: Int(Cycler.seedCooldown) * 120 + 1)
        #expect(s.state.seedsReady(.relay) == 1)
    }

    @Test("a seed unfolded near a planet's L4 or L5 settles onto it")
    func settlesOntoALagrangePoint() throws {
        var s = CyclerSession()
        s.state.stage = 2
        let l4 = try #require(CyclerSystem.classic.lagrangeTracks.first { $0.point == LagrangePoint(planet: Cycler.atlas, side: .ahead) })
        let id = try s.put(l4.orbit.position(atStep: 1, dt: dt) + Vec2(c.snapRadius * 0.6, 0), Vec2(3, 20), load: .seed(.relay))
        s.advance(steps: 1)
        try s.commit(.deploy(id))
        s.advance(steps: 1)
        let y = try #require(s.state.stations.first)
        #expect(y.snap == l4.point)
        // Sixty degrees ahead of Atlas, a lap later as now.
        s.advance(steps: 120 * 200)
        let atlas = try #require(s.world.body(Cycler.atlas)).position, at = y.orbit.position(atStep: Double(s.step), dt: dt)
        #expect(abs((at - atlas).length - 390) < 1e-6)
        #expect(abs(at.length - 390) < 1e-9)
        #expect(atlas.cross(at) > 0)
    }

    @Test("a gate pushes whatever threads it, once a pass, for nothing; the preview bends exactly as the probe will")
    func gates() throws {
        var s = CyclerSession()
        s.state.stage = 7
        let gate = try s.putStation(.gate, radius: 240, angle: 0.9), relay = try s.putStation(.relay, radius: 240, angle: 0.6)
        #expect(gate.kind == .gate)
        #expect(relay.kind == .relay)
        #expect(s.state.seedsReady(.gate) == 2)
        // Turned to push outward.
        try s.commit(.aimGate(gate.id, turn: -Double.pi / 2))
        s.advance(steps: 1)
        // A probe on the same circle the other way round: head on through the gate, then on past the relay.
        let id = try s.put(radius: 240, angle: 1.25, direction: -1, cargo: 4)
        // Attuned: a gate's push is not a hand on it, and doesn't undo that. Its
        // tank isn't full, so that anything taken for the push would show.
        s.edit(id) { $0.streak = c.attuneAfter; $0.fuel = 7 }
        s.advance(steps: 1)
        let start = s.checkpoint()
        var ahead = try #require(s.predictor(probe: id))
        let road = try ahead.run(seconds: 30)
        var plain = s.world
        _ = s.takeEvents()
        #expect(road.steps.count == 451)
        var bent = 0.0, fuelAfterGate: Double?
        for (step, position) in zip(road.steps, road.positions) {
            s.advance(steps: step - s.step)
            try plain.advance(to: step)
            #expect(s.world.body(id)?.position == position)
            bent = max(bent, (position - plain.body(id)!.position).length)
            if s.state.stations[1].relayed == 0 { fuelAfterGate = s.state.probe(id)?.fuel }
        }
        // Once, though it was inside the gate for many steps; and the push was real, outward, and free.
        let events = s.takeEvents()
        #expect(events.filter { $0.kind == "gate" } == [.gate(probe: id, station: gate.id)])
        #expect(bent > 20)
        #expect(fuelAfterGate == 7)
        #expect(try #require(s.state.probe(id)).streak >= c.attuneAfter)
        #expect(events.kinds["detune"] == nil)
        // The road shows the gate it threads and the relay it comes home to.
        let read = start.state.readPath(road)
        #expect(read.gates.map(\.place) == [gate.id])
        #expect(read.returns.map(\.place).contains(.relay(relay.id)))
        // It replays; and the push is along the gate's axis at that moment.
        var again = CyclerSession.replay(from: start, log: s.log), kicks = 0
        let turned = try #require(start.state.station(gate.id))
        while again.step < s.step {
            let push = again.world.pendingInputs.first, before = again.world.body(id)!.velocity
            let axis = gateAxis(turned, atStep: again.step, dt: dt)
            again.advance(steps: 1)
            guard push != nil else { continue }
            kicks += 1
            // (gravity over one step is in there too: about 0.04 u/s at this radius, against a push of 5)
            #expect((again.world.body(id)!.velocity - before - Vec2(angle: axis, length: c.gateDv)).length < 0.1)
        }
        #expect(kicks == 1)
        expectSame(s, again)
    }

    @Test("flow is what Tide took in over the last minute, and a high flow can begin a late stage early")
    func flow() throws {
        var s = CyclerSession()
        // Meets Tide twice a lap, loaded each time.
        let id = try s.put(radius: 177, angle: 0, direction: -1), start = s.checkpoint()
        func run(_ q: inout CyclerSession, seconds: Int) {
            for _ in 0..<(120 * seconds) {
                q.stepOnce()
                if q.state.probes[0].cargo == 0 { q.edit(id) { $0.cargo = 6; $0.worth = 60 } }
            }
        }
        run(&s, seconds: 50)
        #expect(s.state.total > 100)
        // Less than a minute in, everything is still in the window.
        #expect(abs(s.state.flow.rate - s.state.total) < 1e-6)
        run(&s, seconds: 100)
        // Later: only the last minute, which is less than everything and not nothing.
        #expect(s.state.flow.rate < s.state.total - 50)
        #expect(s.state.flow.rate > 50)
        #expect(s.state.flow.peak >= s.state.flow.rate - 1e-6)
        #expect(abs(s.state.flow.buckets.reduce(0, +) - s.state.flow.rate) < 1e-6)
        // Left alone it runs down to nothing; the best minute is remembered.
        try s.commit(.retire(id))
        let peak = s.state.flow.peak
        s.advance(steps: 120 * 62)
        #expect(s.state.flow.rate == 0)
        #expect(s.state.flow.peak == peak)
        // The same from the checkpoint.
        var again = CyclerSession.replay(from: start, log: s.log)
        run(&again, seconds: 150)
        again.advance(steps: 120 * 62)
        expectSame(s, again)
        // Stage 5 by its best minute, long before the total would do it.
        var q = CyclerSession()
        q.state.total = Cycler.stages[3].total
        q.advance(steps: 1)
        #expect(q.state.stage == 4)
        q.state.flow.peak = try #require(Cycler.stages[4].flow)
        q.advance(steps: 1)
        #expect(q.state.stage == 5)
    }
}
