import Foundation
import SlingCore
import Testing
@testable import Slingbase

struct DemoSystemTests {
    typealias D = DemoSystem

    /// Planets (and the moon) with their Hill radius, the table's convention:
    /// r_H = q·(m / 3M)^(1/3), q the initial periapsis.
    static let planets: [BodyID] = [D.ember, D.tide, D.dune, D.atlas, D.rime, D.wisp, D.shade]

    static func hillRadius(_ id: BodyID, in world: World) -> Double {
        let body = world.body(id)!
        let q = world.orbitalElements(of: id, relativeTo: D.star).map(\.periapsis) ?? body.position.length
        return q * cbrt(body.mass / (3 * D.starMass))
    }

    /// Resonant angle φ = 3λ_Wisp − 2λ_Rime − ϖ_Wisp in degrees, 0 … 360.
    static func resonantAngle(_ small: BodyID, in world: World) -> Double? {
        guard let s = world.orbitalElements(of: small, relativeTo: D.star),
              let g = world.orbitalElements(of: D.rime, relativeTo: D.star) else { return nil }
        let phi = (3 * s.meanLongitude - 2 * g.meanLongitude - s.periapsisLongitude)
            .truncatingRemainder(dividingBy: 2 * .pi)
        return (phi < 0 ? phi + 2 * .pi : phi) * 180 / .pi
    }

    @Test func everyBodyHasALookAndAnOrbitCheck() {
        let world = D.makeWorld()
        #expect(world.bodies.count == D.looks.count + D.beltCount)
        for b in world.bodies { #expect(D.look(b.id) != nil) }
        // Everything but the star is in the orbit list.
        #expect(Set(D.orbits.map(\.body.rawValue)) ==
                Set(world.bodies.map(\.id.rawValue)).subtracting([D.star.rawValue]))
        #expect((5...8).contains(world.bodies.filter { D.look($0.id)?.role == .planet }.count))
        #expect((1...2).contains(world.bodies.filter(\.isShip).count))
        // The belt: massless particles, all after every other body.
        let asteroids = world.bodies.filter { D.look($0.id)?.role == .asteroid }
        #expect(asteroids.count == D.beltCount && (150...300).contains(D.beltCount))
        #expect(asteroids.allSatisfy { $0.isParticle && $0.mass == 0 })
        #expect(world.bodies.prefix(world.bodies.count - D.beltCount).allSatisfy { !$0.isParticle })
    }

    /// The engine's accuracy bounds (SlingCore `Config.dt`): ≥ 1200 steps per
    /// circular orbit, ≥ 3600 for eccentric ones.
    @Test func everyOrbitHasEnoughStepsPerPeriod() {
        let stepsPerSecond = D.config.stepsPerSecond
        for orbit in D.orbits {
            let steps = orbit.period * stepsPerSecond
            let minimum = orbit.eccentricity > 0.02 ? 3600.0 : 1200.0
            #expect(steps >= minimum, "\(orbit.body) takes \(steps) steps per period")
            #expect(orbit.eccentricity <= 0.6)
        }
    }

    @Test func innerOrbitTakesTensOfSeconds() {
        let fastestPlanet = D.orbits.filter { D.look($0.body)?.role == .planet }.map(\.period).min() ?? 0
        #expect((10...40).contains(fastestPlanet))
    }

    /// 0009 scale: every planet's Hill radius is several times its collision
    /// radius (so a flyby bends before it crashes), and the new planets are
    /// visibly eccentric where the table says so.
    @Test func hillRadiiAreSeveralRadii() {
        let world = D.makeWorld()
        for id in Self.planets {
            let ratio = Self.hillRadius(id, in: world) / world.body(id)!.radius
            #expect(ratio >= 4, "\(D.look(id)!.name): r_H / radius = \(ratio)")
        }
        let wisp = world.orbitalElements(of: D.wisp, relativeTo: D.star)!
        let shade = world.orbitalElements(of: D.shade, relativeTo: D.star)!
        #expect((0.1...0.3).contains(wisp.eccentricity) && (0.1...0.3).contains(shade.eccentricity))
        // Wisp's orbit crosses Rime's.
        #expect(wisp.periapsis < D.rimeOrbit && wisp.apoapsis > D.rimeOrbit)
    }

    /// The 0009 acceptance run: 20 000 game seconds (2.4 M steps), measured
    /// explicitly (engine encounter events only cover ships). Run without
    /// the belt: particles exert no force, so the massive bodies move
    /// bit-identically (SlingCore `ParticleTests`).
    ///
    /// - No two massive bodies within 3 Hill radii of the larger one
    ///   (Atlas–moon excepted: the moon is Atlas's satellite). Measured
    ///   minimum 4.2 (Dune–Atlas).
    /// - Every planet's osculating semi-major axis within 2 % of its start
    ///   (measured worst 1.5 %, Shade, then Wisp: short-period kicks from
    ///   Atlas and Rime).
    /// - Wisp's and Shade's resonant angles stay within 180° ± 90°
    ///   (measured ±16°, ±29°);
    ///   Wisp is sometimes nearer the star than Rime (~5 % of the time) and
    ///   never within 5 Rime Hill radii (measured 7.6).
    @Test func longRunIsStableAndResonant() throws {
        var world = D.makeWorld().withoutParticles()
        let ids = world.bodies.filter { $0.kind == .massive && !$0.pinned }.map(\.id)
        let index = ids.map { world.index(of: $0)! }
        let hill = ids.map { Self.hillRadius($0, in: world) }
        let atlasK = ids.firstIndex(of: D.atlas)!, moonK = ids.firstIndex(of: D.atlasMoon)!
        let a0 = Self.planets.map { world.orbitalElements(of: $0, relativeTo: D.star)!.semiMajorAxis }
        let rimeHill = Self.hillRadius(D.rime, in: world)
        let rimeIndex = world.index(of: D.rime)!, wispIndex = world.index(of: D.wisp)!

        var closest = (ratio: Double.infinity, pair: "")
        var worstDrift = (drift: 0.0, body: "")
        var worstPhi = 0.0, worstShadePhi = 0.0
        var wispInside = 0, samples = 0
        var wispRimeMin = Double.infinity
        let total = Int(20_000 * D.config.stepsPerSecond)
        let every = 12   // 0.1 s: the closest approaches move ≲ 3 units between samples
        var step = 0
        while step < total {
            try world.advance(steps: every)
            step += every
            let bodies = world.bodies
            for i in 0..<ids.count {
                for j in (i + 1)..<ids.count {
                    if (i == atlasK && j == moonK) || (i == moonK && j == atlasK) { continue }
                    let d = (bodies[index[i]].position - bodies[index[j]].position).length
                    let ratio = d / max(hill[i], hill[j])
                    if ratio < closest.ratio { closest = (ratio, "\(ids[i])–\(ids[j]) at \(step)") }
                }
            }
            let rime = bodies[rimeIndex].position, wisp = bodies[wispIndex].position
            wispRimeMin = min(wispRimeMin, (rime - wisp).length / rimeHill)
            if wisp.length < rime.length { wispInside += 1 }
            samples += 1
            if step % 120 == 0 {
                for (k, id) in Self.planets.enumerated() {
                    let a = try #require(world.orbitalElements(of: id, relativeTo: D.star)).semiMajorAxis
                    let drift = abs(a - a0[k]) / a0[k]
                    if drift > worstDrift.drift { worstDrift = (drift, "\(D.look(id)!.name) at \(step)") }
                }
                worstPhi = max(worstPhi, abs(try #require(Self.resonantAngle(D.wisp, in: world)) - 180))
                worstShadePhi = max(worstShadePhi, abs(try #require(Self.resonantAngle(D.shade, in: world)) - 180))
            }
        }
        #expect(closest.ratio > 3, "closest pair \(closest)")
        #expect(worstDrift.drift < 0.02, "semi-major axis drift \(worstDrift)")
        #expect(worstPhi < 90, "Wisp's resonant angle swung \(worstPhi)° from 180°")
        #expect(worstShadePhi < 90, "Shade's resonant angle swung \(worstShadePhi)° from 180°")
        #expect(wispInside > 0 && wispInside < samples, "Wisp nearer the star than Rime in \(wispInside) of \(samples)")
        #expect(wispRimeMin >= 5, "Wisp came within \(wispRimeMin) Rime Hill radii")
        print("0009 long run: closest \(closest), drift \(worstDrift), φ ±\(worstPhi)° (Shade ±\(worstShadePhi)°),"
              + " Wisp inside \(Double(wispInside) / Double(samples)), Wisp–Rime ≥ \(wispRimeMin) r_H")
    }

    /// The resonance is real, not luck: Wisp started 0.6 % off its design
    /// orbit is still held (φ stays within 180° ± 90°) by Rime's gravity,
    /// while the same start with Rime made (almost) massless circulates: φ
    /// sweeps past 90° from centre and Wisp then passes Rime's position at
    /// conjunction. 10 000 game seconds each (~2 libration periods).
    @Test func resonanceHoldsAnOffsetStart() throws {
        func run(rimeMass: Double) throws -> Double {
            var bodies = D.makeWorld().withoutParticles().bodies
            let sun = bodies[0]
            for (k, b) in bodies.enumerated() {
                if b.id == D.wisp {
                    let el = OrbitalElements(semiMajorAxis: D.wispOrbit * 1.006, eccentricity: D.wispEccentricity,
                                             periapsisLongitude: D.wispPeriapsisAngle)
                    let o = Scenario.orbit(around: sun, el, config: D.config)
                    bodies[k] = .massive(id: b.id, position: o.position, velocity: o.velocity, mass: b.mass, radius: b.radius)
                } else if b.id == D.rime {
                    bodies[k] = .massive(id: b.id, position: b.position, velocity: b.velocity, mass: rimeMass, radius: b.radius)
                }
            }
            var world = try World(config: D.config, bodies: bodies)
            var worst = 0.0
            for _ in 0..<10_000 {
                try world.advance(steps: 120)
                worst = max(worst, abs(try #require(Self.resonantAngle(D.wisp, in: world)) - 180))
            }
            return worst
        }
        let held = try run(rimeMass: D.rimeMass)
        let free = try run(rimeMass: 1e-6)
        #expect(held < 90, "with Rime: φ swung \(held)°")
        #expect(free > 90, "without Rime's gravity: φ only swung \(free)°")
    }

    /// A ship passing Tide at a few radii is bent by a clearly visible angle
    /// without crashing: in Tide's frame, the angle between the relative
    /// velocity going in and coming out, each taken where the ship crosses
    /// 3 Tide Hill radii. The flyby is set up at its periapsis (4 Tide
    /// radii, with the speed of a v∞ = 4 hyperbola: faster than a Hohmann
    /// arrival from Ship 1's orbit, ~1.5) and run forwards for the way out
    /// and time-reversed (every velocity negated; leapfrog is reversible)
    /// for the way in, so it passes exactly there whatever the star's tide
    /// does to the approach. Two-body theory gives δ = 2·asin(1 / (1 +
    /// r_p v∞² / μ)) ≈ 27°; measured 30° (the star's tide adds a little).
    /// With 0003's Tide (radius 4) a 4-radii flyby would bend ~8°.
    @Test func tideFlybyBendsVisibly() throws {
        let base = D.makeWorld().withoutParticles()
        let tide = try #require(base.body(D.tide))
        let periapsis = 4 * D.tideRadius, vInf = 4.0
        let vPeri = (vInf * vInf + 2 * D.tideMass / periapsis).squareRoot()
        let out = 3 * Self.hillRadius(D.tide, in: base)
        // Periapsis on the sunward side, passing prograde.
        let radial = tide.position * (-1 / tide.position.length)
        let tangent = Vec2(-radial.y, radial.x)
        let ship = BodyID(99)

        /// Runs from periapsis until the ship is `out` from Tide; returns its
        /// velocity relative to Tide there, the closest distance and whether it crashed.
        func leg(reversed: Bool) throws -> (velocity: Vec2, closest: Double, crashed: Bool) {
            let sign = reversed ? -1.0 : 1.0
            var bodies = base.bodies.map { b in
                b.kind == .massive
                    ? Body.massive(id: b.id, position: b.position, velocity: b.velocity * sign, mass: b.mass,
                                   radius: b.radius, pinned: b.pinned)
                    : Body.ship(id: b.id, position: b.position, velocity: b.velocity * sign, radius: b.radius)
            }
            bodies.append(.ship(id: ship, position: tide.position + radial * periapsis,
                                velocity: (tide.velocity + tangent * vPeri) * sign, radius: D.shipRadius))
            var world = try World(config: D.config, bodies: bodies)
            var closest = periapsis, crashed = false
            for _ in 0..<(60 * 120) {
                let events = try world.advance(steps: 1)
                crashed = crashed || events.contains { if case .collision(ship, _) = $0.kind { true } else { false } }
                let s = try #require(world.body(ship)), t = try #require(world.body(D.tide))
                let d = (s.position - t.position).length
                closest = min(closest, d)
                if d >= out { return ((s.velocity - t.velocity) * sign, closest, crashed) }
            }
            Issue.record("the ship never left Tide's neighbourhood")
            return (.zero, closest, crashed)
        }
        let inbound = try leg(reversed: true), outbound = try leg(reversed: false)
        let vIn = inbound.velocity, vOut = outbound.velocity
        let bend = abs(atan2(vIn.cross(vOut), vIn.dot(vOut))) * 180 / .pi
        let closest = min(inbound.closest, outbound.closest)
        print("Tide flyby: closest \(closest / D.tideRadius) radii, bend \(bend)°")
        #expect(!inbound.crashed && !outbound.crashed)
        #expect(closest > 3 * D.tideRadius)
        #expect(bend >= 15, "bent only \(bend)°")
    }

    /// Asteroids move along their orbits, and rewind and undo restore them
    /// exactly (snapshot + replay covers particles too).
    @Test func asteroidsMoveAndSurviveRewindAndUndo() throws {
        let initial = D.makeWorld()
        var t = Timeline(initial: initial, policy: .init(snapshotInterval: 120))
        t.advance(steps: 300)
        try t.commit(shipID: D.shipOuter, deltaV: Vec2(0.8, -0.4))
        t.advance(steps: 900)
        var reference = initial
        try reference.schedule(Impulse(shipID: D.shipOuter, deltaV: Vec2(0.8, -0.4), atStep: 300))
        try reference.advance(to: 1200)
        #expect(t.world == reference)

        // They move: each sweeps about its expected angle (mean motion).
        let first = initial.index(of: BodyID(D.firstAsteroid))!
        for k in first..<initial.bodies.count {
            let p0 = initial.bodies[k].position, p1 = t.world.bodies[k].position
            #expect(p0.cross(p1) > 0, "asteroid \(initial.bodies[k].id) didn't move prograde")
        }

        let ok = t.rewind(to: 450); #expect(ok)
        var at450 = initial
        try at450.schedule(Impulse(shipID: D.shipOuter, deltaV: Vec2(0.8, -0.4), atStep: 300))
        try at450.advance(to: 450)
        #expect(t.world == at450)

        t.advance(steps: 750)
        #expect(t.world == reference)
        let undone = t.undo(); #expect(undone)
        var plain = initial
        try plain.advance(to: 1200)
        #expect(t.world == plain)
    }

    @Test func worldIsDeterministic() throws {
        var a = D.makeWorld(), b = D.makeWorld()
        #expect(a == b)
        try a.advance(steps: 2000)
        try b.advance(steps: 2000)
        #expect(a == b)
    }

    @Test func shipsStartClearOfEverything() throws {
        var world = D.makeWorld()
        let events = try world.advance(steps: Int(600 * D.config.stepsPerSecond / 10))
        #expect(!events.contains { if case .collision = $0.kind { true } else { false } })
        for ship in [D.shipInner, D.shipOuter] {
            let r = try #require(world.body(ship)).position.length
            #expect(r > D.starRadius * 4 && r < D.systemExtent)
        }
    }
}
