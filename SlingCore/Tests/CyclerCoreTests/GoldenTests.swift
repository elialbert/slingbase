import Foundation
import SlingCore
import Testing
@testable import CyclerCore

/// The port against the numbers the web wrote (docs/cycler-ios-port.md, "Matching the web").
struct GoldenTests {
    let golden: Golden
    init() throws { golden = try Golden.load() }

    /// For what is one short formula from the seeds: a few `sin`, `cos`,
    /// `atan2`, `cbrt`, each within a unit or so in the last place (1e-16
    /// relative) of the web's. The largest difference seen is 1e-13 (an orbit
    /// 500 s on, where the angle has grown to 70 rad); 1e-9 leaves room for
    /// another libm and is a billionth of a unit of length, invisible.
    static let rounding = 1e-9

    func close(_ a: Double, _ b: Double, within tolerance: Double = rounding, _ what: Comment? = nil, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(abs(a - b) <= tolerance * max(1, abs(b)), what, sourceLocation: sourceLocation)
    }

    func close(_ a: Vec2, _ b: [Double], sourceLocation: SourceLocation = #_sourceLocation) {
        close(a.x, b[0], sourceLocation: sourceLocation)
        close(a.y, b[1], sourceLocation: sourceLocation)
    }

    func close(_ o: Orbit, _ g: Golden.GoldenOrbit, sourceLocation: SourceLocation = #_sourceLocation) {
        for (a, b) in [(o.semiMajorAxis, g.a), (o.eccentricity, g.e), (o.periapsisAngle, g.peri), (o.meanMotion, g.n), (o.meanAnomalyAtStart, g.m0)] {
            close(a, b, sourceLocation: sourceLocation)
        }
    }

    /// The stages that the web has too, as the app counts them. (The app's own are a gate seed before the
    /// heavy probes, another before the endgame, and the builder, where that begins.) What each of
    /// them takes and gives is the web's, so the golden games are played on the app's ladder as it is.
    static let webs = [1, 2, 4, 5, 6]
    /// And how the web counts: how many of its stages have begun at one of the app's.
    static func webStage(_ stage: Int) -> Int { webs.count { $0 <= stage } }

    // MARK: Exactly

    @Test func everyConfigDefaultIsTheWebs() {
        let c = CyclerConfig()
        let numbers: [String: Double] = [
            "skimRadius": c.skimRadius, "skimRate": c.skimRate, "skimPace": c.skimPace, "cargoCap": c.cargoCap,
            "deliveryRadius": c.deliveryRadius, "beamRate": c.beamRate, "rechargeRate": c.rechargeRate, "probeTank": c.probeTank,
            "maxLaunchDv": c.maxLaunchDv, "maxNudgeDv": c.maxNudgeDv, "aimTimeScale": c.aimTimeScale, "nudgeTimeScale": c.nudgeTimeScale,
            "previewSec": c.previewSec, "startProbes": Double(c.startProbes), "maxProbes": Double(c.maxProbes), "slotGoal": c.slotGoal,
            "slotGrow": c.slotGrow, "slingshotCharge": c.slingshotCharge, "regenRate": c.regenRate, "speed": c.speed,
            "cometEvery": c.cometEvery, "cometFirst": c.cometFirst, "attuneAfter": Double(c.attuneAfter), "attuneReach": c.attuneReach,
            "overdriveSec": c.overdriveSec, "overdriveBoost": c.overdriveBoost, "stageScale": c.stageScale, "gentleNudge": c.gentleNudge,
            "seedTank": c.seedTank, "relayRadius": c.relayRadius, "gateRadius": c.gateRadius, "gateDv": c.gateDv, "snapRadius": c.snapRadius,
        ]
        var ours = numbers.mapValues { Golden.Value.number($0) }
        ours["slingshotDrag"] = .flag(c.slingshotDrag)
        ours["comets"] = .flag(c.comets)
        ours["renewal"] = .string(c.renewal.rawValue)
        #expect(golden.config == .object(ours))
    }

    @Test func everyConstantIsTheWebs() {
        func numbers(_ o: [String: Double]) -> Golden.Value { .object(o.mapValues { .number($0) }) }
        func list(_ v: [Double]) -> Golden.Value { .list(v.map { .number($0) }) }
        let system = CyclerSystem.classic
        var ours: [String: Golden.Value] = [
            "extent": system.extent, "lost": system.lost, "pad": Cycler.pad, "launchGrace": Cycler.launchGrace, "cooldown": Cycler.cooldown,
            "slingZone": Cycler.slingZone, "regenAfter": Cycler.regenAfter, "nudgeAccel": Cycler.nudgeAccel, "heavyAccel": Cycler.heavyAccel,
            "heavyHold": Cycler.heavyHold, "heavyReach": Cycler.heavyReach, "auraGrow": Cycler.auraGrow, "seedCooldown": Cycler.seedCooldown,
            "reclaimCooldown": Cycler.reclaimCooldown, "flowFull": Cycler.flowFull, "innerRocks": Double(system.belts[0].count),
        ].mapValues { .number($0) }
        ours["star"] = numbers(["mass": system.starMass, "radius": system.starRadius])
        ours["drawn"] = numbers(Dictionary(uniqueKeysWithValues: system.planets.map { ("\($0.id.rawValue)", $0.drawnRadius) }))
        ours["orbit"] = numbers(["near": Cycler.orbitNear, "far": Cycler.orbitFar, "e": Cycler.orbitMaxEccentricity])
        ours["comet"] = numbers(["motes": Double(Cycler.cometMotes), "lag": Cycler.cometLag, "head": Cycler.cometHeadOre, "ore": Cycler.cometMoteOre, "reach": Cycler.cometReach])
        ours["belt"] = list([system.belts[1].inner, system.belts[1].width])
        ours["stages"] = .list(Self.webs.map { Cycler.stages[$0 - 1] }.map { s in numbers(["total": s.total].merging(s.flow.map { ["flow": $0] } ?? [:]) { $1 }) })
        func seeds(_ kind: SeedKind) -> Golden.Value { list(Cycler.seedStages(kind).filter(Self.webs.contains).map { Double(Self.webStage($0)) }) }
        ours["seeds"] = .object(["relay": seeds(.relay), "gate": seeds(.gate)])
        ours["planets"] = .list(system.planets.map { p in
            .object(["id": .number(Double(p.id.rawValue)), "name": .string(p.name), "r": .number(p.orbitRadius), "mass": .number(p.mass),
                     "radius": .number(p.radius), "phase": .number(p.phase), "color": list((0..<3).map { Double(p.color[$0]) })])
        })
        #expect(golden.constants == .object(ours))
    }

    /// Integer arithmetic: no tolerance.
    @Test func theSeededGeneratorIsTheWebsToTheBit() {
        var random = Mulberry32(seed: 20261)
        #expect(golden.setup.prng20261.map { _ in random.next() } == golden.setup.prng20261)
    }

    // MARK: To rounding

    @Test func theSystemAtStepZero() throws {
        let s = CyclerSession()
        #expect(s.world.bodies.count == 1 + golden.setup.planetsAtStep0.count)
        for g in golden.setup.planetsAtStep0 {
            let b = try #require(s.world.body(BodyID(g.id)))
            close(b.position, [g.x, g.y])
            close(b.velocity, [g.vx, g.vy])
            close(try #require(b.rail).angularSpeed, g.w)
        }
        #expect(s.state.rocks.count == 78)
        #expect(golden.setup.rocks.count == 78)
        for (q, g) in zip(s.state.rocks, golden.setup.rocks) {
            close(q.track.radius, g[0]); close(q.track.angularSpeed, g[1]); close(q.track.phase, g[2]); close(q.radius, g[3])
            #expect(q.grade == g[4])
            #expect(q.cap == g[5])
            #expect(q.ore == q.cap)
        }
    }

    @Test func comets() {
        #expect(golden.comets.count == 6)
        for g in golden.comets {
            let c = Comet(number: g.n, config: CyclerConfig(), system: .classic)
            #expect(c.direction == g.dir)
            #expect(c.grade == g.grade)
            close(c.periapsisTime, g.t0); close(c.periapsisDistance, g.q); close(c.periapsisAngle, g.w); close(c.span, g.span)
            close(c.position(at: c.periapsisTime - 3), g.at3[0])
            close(c.position(at: c.periapsisTime + 3), g.at3[1])
        }
    }

    @Test func closedFormOrbits() throws {
        #expect(golden.orbits.count == 4)
        for g in golden.orbits {
            let d = try #require(deployOrbit(position: Vec2(g.state[0], g.state[1]), velocity: Vec2(g.state[2], g.state[3]),
                                             atStep: 600, config: CyclerConfig(), system: .classic, dt: dt))
            close(d.orbit, g.orbit)
            let snap = d.snap.map { $0.planet.rawValue * ($0.side == .ahead ? 1 : -1) } ?? 0
            #expect(snap == g.snap)
            for at in g.at { close(d.orbit.position(atStep: at[0], dt: dt), [at[1], at[2]]) }
        }
    }

    // MARK: Closely: trajectories
    //
    // The engines' arithmetic is the same but for the last bit of the sines
    // and cosines on the rails, and errors that small grow along an orbit:
    // fast near a planet, slowly elsewhere. Seen: 4e-12 after the 30 s launch.
    // 1e-6 of a unit is a fair ceiling for 30 s without a close pass (a
    // neighbouring rounding times 1e7), and is still a millionth of a pixel.
    static let flight = 1e-6

    @Test func aLaunchForThirtySeconds() throws {
        let g = golden.launch
        var s = CyclerSession()
        let direction = s.heading(g.rel)
        close(direction, g.dir)
        let body = probeBody(id: BodyID(100), direction: direction, dv: g.dv, atStep: g.step, system: .classic, dt: dt)
        close(body.position, g.spawn)
        close(body.velocity, Array(g.spawn[2...]))
        try s.commit(.launch(Launch(direction: direction, dv: g.dv, load: .light)), atStep: g.step)
        #expect(g.everySecond.count == 30)
        for at in g.everySecond {
            s.advance(steps: 120)
            let b = try #require(s.world.body(BodyID(100))), p = try #require(s.state.probe(BodyID(100)))
            #expect((b.position - Vec2(at[0], at[1])).length < Self.flight)
            #expect((b.velocity - Vec2(at[2], at[3])).length < Self.flight)
            #expect(p.fuel == at[4])
        }
        close(s.state.probes[0].cargo, g.cargo, within: Self.flight)
        close(s.state.probes[0].worth, g.worth, within: Self.flight)
    }

    @Test func aProbeThroughAGateInTheGameAndAhead() throws {
        let g = golden.gate
        var s = CyclerSession()
        s.state.stage = Cycler.builderStage - 1
        _ = try s.putStation(.gate, radius: 240, angle: 0.9)
        _ = try s.putStation(.relay, radius: 240, angle: 0.6)
        try s.commit(.aimGate(s.state.stations[0].id, turn: -Double.pi / 2))
        s.advance(steps: 1)
        for (y, w) in zip(s.state.stations, g.stations) {
            #expect(10 + y.id.slot == w.id)
            #expect((y.kind == .gate ? "gate" : "relay") == w.kind)
            #expect(y.turn == w.turn)
            close(y.orbit, w.orbit)
        }
        let id = try s.put(radius: 240, angle: 1.25, direction: -1, cargo: 4)
        s.advance(steps: 1)
        #expect(id.rawValue == g.probe)
        #expect(s.step == g.fromStep)
        _ = s.takeEvents()
        var ahead = try #require(s.predictor(probe: id))
        let path = try ahead.run(seconds: 30)
        #expect(path.positions.count == 451)
        for k in 0...30 {
            s.advance(steps: g.fromStep + k * 120 - s.step)
            let b = try #require(s.world.body(id))
            #expect((b.position - Vec2(g.game[k][0], g.game[k][1])).length < Self.flight)
            #expect((b.velocity - Vec2(g.game[k][2], g.game[k][3])).length < Self.flight)
            #expect((path.positions[k * 15] - Vec2(g.preview[k][0], g.preview[k][1])).length < Self.flight)
        }
        let fired = s.takeEvents().compactMap { if case let .gate(_, y) = $0 { 10 + y.slot } else { nil } }
        #expect(fired == g.firedAtStep)
        close(s.state.total, g.delivered, within: Self.flight)
    }

    // MARK: A three-minute game

    /// Plays the golden game's script. `push` makes the nudge.
    func play(push: (inout CyclerSession) throws -> Void, minute check: (CyclerSession, Golden.Game.Minute) throws -> Void) throws -> [String: Int] {
        let g = golden.game
        var s = CyclerSession(), thrown = 0
        for minute in g.minutes {
            while s.step < minute.step {
                for a in g.script where a.step == s.step {
                    close(s.heading(a.rel), g.dirs[thrown])
                    thrown += 1
                    try s.launch(a.rel, a.dv, .light)
                }
                try push(&s)
                s.advance(steps: 1)
            }
            try check(s, minute)
        }
        #expect(thrown == 3)
        return s.takeEvents().kinds
    }

    /// The web gives a burning ship each step's Δv all at once, at the start of
    /// the step; SlingCore gives it half then and half at the end. So the nudged
    /// probe is dv·dt/2 = 0.0125 units aside from the web's after its burn, by
    /// design, and that grows along its orbit: 0.9, 2.0 and 2.4 units at the
    /// three minutes. Here the nudge is made as the web makes it, six pushes
    /// of 0.5, and then there is nothing between the two but rounding, for
    /// three minutes, through passes of Dune, three comets and 295 deliveries.
    @Test func theGameIsTheWebsWhenTheNudgeIsMadeTheWebsWay() throws {
        let g = golden.game, id = BodyID(g.nudge.ship)
        let events = try play(push: { s in
            // (scheduled, like a commit, for the step to come)
            guard (g.nudge.step..<(g.nudge.step + 6)).contains(s.step) else { return }
            try s.world.schedule(Impulse(shipID: id, deltaV: Vec2(g.nudge.dx, g.nudge.dy) * (g.nudge.accel * dt), atStep: s.step))
            s.edit(id) { $0.fuel -= g.nudge.accel * dt }
        }, minute: { s, m in
            // Seen: 1e-10. The ceiling is that of the shorter flights.
            check(s, m, distance: { _ in Self.flight }, amounts: Self.flight, worth: { _ in Self.flight })
        })
        #expect(events == g.events)
    }

    /// The game as it is played. Totals, stage, slots, streaks and comets are the
    /// web's; the nudged probe's own numbers are as near as its shifted path allows.
    @Test func theGameAsPlayed() throws {
        let g = golden.game, nudged = BodyID(g.nudge.ship)
        let events = try play(push: { s in
            guard s.step == g.nudge.step - Cycler.lead else { return }
            try s.commit(.nudge(Nudge(probe: nudged, deltaV: Vec2(g.nudge.dx, g.nudge.dy) * g.nudge.dv, startStep: g.nudge.step)))
        }, minute: { s, m in
            // The nudged probe: seen 2.4 units off and 0.8% of its worth; about
            // twice that is allowed, against orbits hundreds of units across.
            check(s, m, distance: { $0 == nudged ? 5 : Self.flight },
                  // It skims a little differently: seen 5.7 of 8650 ore left in the rocks (0.07%).
                  amounts: 2e-3, worth: { $0 == nudged ? 0.02 : Self.flight })
        })
        // Skims are told every twelfth step in reach, so the shifted path tells a few more or fewer: seen 812 against 824.
        var ours = events, web = g.events
        let skims = ours.removeValue(forKey: "skim") ?? 0, webSkims = web.removeValue(forKey: "skim") ?? 0
        #expect(webSkims == 824)
        #expect(ours == web)
        #expect(abs(skims - webSkims) <= webSkims / 40)
    }

    private func check(_ s: CyclerSession, _ m: Golden.Game.Minute, distance: (BodyID) -> Double, amounts: Double, worth: (BodyID) -> Double) {
        #expect(s.state.slots == m.slots)
        #expect(Self.webStage(s.state.stage) == m.stage)
        #expect(s.state.comet.number == m.comet)
        // What has been banked came from full holds and the probes that weren't nudged: to rounding either way.
        close(s.state.total, m.total); close(s.state.banked, m.banked)
        close(s.state.flow.rate, m.flow); close(s.state.flow.peak, m.peak)
        close(s.state.rocks.reduce(0) { $0 + $1.ore }, m.oreLeft, within: amounts)
        #expect(s.state.probes.map(\.id.rawValue) == m.probes.map(\.id))
        for (p, g) in zip(s.state.probes, m.probes) {
            #expect(p.streak == g.streak)
            close(p.cargo, g.cargo); close(p.brought, g.brought); close(p.fuel, g.at[4])
            close(p.worth, g.worth, within: worth(p.id))
            #expect((s.world.body(p.id)!.position - Vec2(g.at[0], g.at[1])).length < distance(p.id))
        }
    }
}
