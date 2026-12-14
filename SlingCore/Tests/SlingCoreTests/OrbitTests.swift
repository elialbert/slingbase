import Foundation
import Testing
@testable import SlingCore

/// Conservation and Kepler checks at the default timestep (`Config.standard`).
///
/// Leapfrog is symplectic and time-reversible: energy error oscillates with
/// amplitude O((ω·dt)²) and doesn't grow secularly; angular momentum about a
/// central force is conserved exactly up to rounding.
struct OrbitTests {
    let config = Config.standard

    /// Circular ship orbit around a pinned star, 10 game seconds (1200 steps)
    /// per orbit: the tightest orbit Config.dt is documented for.
    @Test func circularOrbitConservesEnergyAndAngularMomentum() throws {
        let star = Fixture.pinnedStar(mass: 1000)
        // T = 2π·sqrt(r³/GM) = 10  →  r³ = GM·(10/2π)²
        let radius = cbrt(1000 * pow(10 / (2 * Double.pi), 2))
        let period = Scenario.period(around: star, semiMajorAxis: radius, config: config)
        let stepsPerOrbit = Int((period / config.dt).rounded())
        #expect(stepsPerOrbit == 1200)

        let orbit = Scenario.circularOrbit(around: star, radius: radius, config: config)
        var world = try World(config: config, bodies: [star, .ship(id: Fixture.ship, position: orbit.position, velocity: orbit.velocity)])
        let e0 = world.specificEnergy(of: Fixture.ship, relativeTo: Fixture.star)!
        let l0 = world.specificAngularMomentum(of: Fixture.ship, relativeTo: Fixture.star)!

        var maxDE = 0.0, maxDL = 0.0, maxDR = 0.0
        for _ in 0..<(100 * stepsPerOrbit / 10) {
            try world.advance(steps: 10)
            let e = world.specificEnergy(of: Fixture.ship, relativeTo: Fixture.star)!
            let l = world.specificAngularMomentum(of: Fixture.ship, relativeTo: Fixture.star)!
            maxDE = max(maxDE, abs((e - e0) / e0))
            maxDL = max(maxDL, abs((l - l0) / l0))
            maxDR = max(maxDR, abs(world.pos(Fixture.ship).length - radius) / radius)
        }
        print("circular 100 orbits @1200 steps/orbit: max |ΔE/E| \(maxDE), |ΔL/L| \(maxDL), |Δr/r| \(maxDR)")
        // (ω·dt)² = (2π/1200)² ≈ 2.7e-5. On a circular orbit leapfrog's
        // energy error is higher order, O((ω·dt)⁴) ≈ 7.5e-10 (measured ~2e-10).
        // 1e-8 keeps headroom and still catches any secular drift or a
        // non-symplectic integrator (explicit Euler drifts ~1e-2 here).
        #expect(maxDE < 1e-8)
        // Exact for a central force up to rounding: ~1e5 steps of 1e-16 noise.
        #expect(maxDL < 1e-10)
        // The exact circular velocity is slightly off the integrator's own
        // (shadow-Hamiltonian) circular orbit, so the radius oscillates with
        // relative amplitude (ω·dt)²/2 ≈ 1.37e-5 (measured: exactly that).
        // Bound at (ω·dt)² ≈ 2.7e-5: about a micro-unit at r = 29.
        let omegaDt = 2 * Double.pi / Double(stepsPerOrbit)
        #expect(maxDR < omegaDt * omegaDt)
    }

    /// A planet and a free star orbiting each other (mutual gravity): total
    /// energy and angular momentum of the massive system.
    @Test func twoBodyMutualOrbitConservesTotals() throws {
        let starBody = Body.massive(id: Fixture.star, position: .zero, mass: 1000, radius: 2)
        let radius = cbrt(1010 * pow(10 / (2 * Double.pi), 2))
        let p = Scenario.circularOrbit(around: starBody, radius: radius, satelliteMass: 10, config: config)
        // Put the pair in the centre-of-mass frame so it doesn't wander.
        let vcm = p.velocity * (10.0 / 1010)
        let pcm = p.position * (10.0 / 1010)
        let bodies = [
            Body.massive(id: Fixture.star, position: .zero - pcm, velocity: .zero - vcm, mass: 1000, radius: 2),
            Body.massive(id: Fixture.planet, position: p.position - pcm, velocity: p.velocity - vcm, mass: 10, radius: 1),
        ]
        var world = try World(config: config, bodies: bodies)
        let e0 = world.massiveEnergy, l0 = world.massiveAngularMomentum
        var maxDE = 0.0, maxDL = 0.0
        for _ in 0..<1200 {  // 100 orbits of 1200 steps
            try world.advance(steps: 100)
            maxDE = max(maxDE, abs((world.massiveEnergy - e0) / e0))
            maxDL = max(maxDL, abs((world.massiveAngularMomentum - l0) / l0))
        }
        print("two-body 100 orbits: max |ΔE/E| \(maxDE), |ΔL/L| \(maxDL)")
        // Same reasoning and bounds as the circular ship orbit.
        #expect(maxDE < 1e-8)
        #expect(maxDL < 1e-10)
    }

    /// e = 0.6 around a pinned star, 30 game seconds (3600 steps) per orbit.
    @Test func ellipticalOrbitHasBoundedEnergyErrorAndKeplerPeriod() throws {
        let star = Fixture.pinnedStar(mass: 1000)
        let e = 0.6
        let a = cbrt(1000 * pow(30 / (2 * Double.pi), 2))
        let period = Scenario.period(around: star, semiMajorAxis: a, config: config)
        let stepsPerOrbit = Int((period / config.dt).rounded())
        #expect(stepsPerOrbit == 3600)

        let orbit = Scenario.ellipticalOrbitAtPeriapsis(around: star, semiMajorAxis: a, eccentricity: e, config: config)
        var world = try World(config: config, bodies: [star, .ship(id: Fixture.ship, position: orbit.position, velocity: orbit.velocity)])
        let e0 = world.specificEnergy(of: Fixture.ship, relativeTo: Fixture.star)!

        var maxDEFirst10 = 0.0, maxDELast10 = 0.0, maxDE = 0.0
        // Periapsis passages: the ship crosses the +x axis going up (y: − → +).
        // The orbit precesses slowly, but the crossing period still tracks Kepler's.
        var crossings: [Double] = []
        var prevY = world.pos(Fixture.ship).y
        for n in 1...(100 * stepsPerOrbit) {
            try world.advance(steps: 1)
            let p = world.pos(Fixture.ship)
            if prevY < 0, p.y >= 0, p.x > 0 {
                let frac = -prevY / (p.y - prevY)  // linear interpolation within the step
                crossings.append((Double(n - 1) + frac) * config.dt)
            }
            prevY = p.y
            let de = abs((world.specificEnergy(of: Fixture.ship, relativeTo: Fixture.star)! - e0) / e0)
            maxDE = max(maxDE, de)
            if n <= 10 * stepsPerOrbit { maxDEFirst10 = max(maxDEFirst10, de) }
            if n > 90 * stepsPerOrbit { maxDELast10 = max(maxDELast10, de) }
        }
        #expect(crossings.count >= 99)
        let measured = (crossings.last! - crossings.first!) / Double(crossings.count - 1)
        let periodError = abs(measured - period) / period
        print("ellipse e=0.6 @3600 steps/orbit: max |ΔE/E| \(maxDE) (first 10 orbits \(maxDEFirst10), last 10 \(maxDELast10)); period error \(periodError)")

        // Error peaks at periapsis, where ω·dt is (1+e)²/(1−e²)^1.5 ≈ 5× the
        // mean: ((2π/3600)·5)² ≈ 7.6e-5 (measured ~2.3e-5). Bound at 1e-4.
        #expect(maxDE < 1e-4)
        // No secular growth: the worst error in orbits 91–100 is about the
        // worst in orbits 1–10 (a linear drift would make it ~10×).
        #expect(maxDELast10 < 1.5 * maxDEFirst10)
        // Leapfrog's period error is O((ω·dt)²); 1e-4 is ~ the energy error.
        #expect(periodError < 1e-4)
    }

    @Test func escapeAndBound() throws {
        let star = Fixture.pinnedStar(mass: 1000)
        let r0 = 30.0
        let vEsc = Scenario.escapeSpeed(from: star, radius: r0, config: config)

        func launch(_ factor: Double) throws -> World {
            try World(config: config, bodies: [star, .ship(id: Fixture.ship, position: Vec2(r0, 0), velocity: Vec2(0, vEsc * factor))])
        }

        // 1.05 × escape speed, launched tangentially: that's periapsis of a
        // hyperbola, so the distance grows monotonically for ever.
        var escaping = try launch(1.05)
        var last = r0
        for _ in 0..<200 {
            try escaping.advance(steps: 120)
            let d = escaping.pos(Fixture.ship).length
            #expect(d > last)
            last = d
        }
        #expect(last > 20 * r0)
        #expect(escaping.specificEnergy(of: Fixture.ship, relativeTo: Fixture.star)! > 0)

        // 0.95 × escape speed: bound ellipse with apoapsis r0·(1+e)/(1−e)
        // where 1+e = 0.95² (periapsis speed²/circular speed²) → e = 0.805.
        var bound = try launch(0.95)
        let ecc = 0.95 * 0.95 * 2 - 1
        let apo = r0 * (1 + ecc) / (1 - ecc)
        var maxD = 0.0, minDLater = Double.infinity
        let period = Scenario.period(around: star, semiMajorAxis: (r0 + apo) / 2, config: config)
        let steps = Int(3 * period / config.dt)
        for n in 0..<steps {
            try bound.advance(steps: 1)
            let d = bound.pos(Fixture.ship).length
            maxD = max(maxD, d)
            if n > steps / 3 { minDLater = min(minDLater, d) }
        }
        #expect(bound.specificEnergy(of: Fixture.ship, relativeTo: Fixture.star)! < 0)
        // Apoapsis within 1% of Kepler's; the ship comes back near r0.
        #expect(abs(maxD - apo) / apo < 0.01)
        #expect(minDLater < r0 * 1.01)
    }
}
