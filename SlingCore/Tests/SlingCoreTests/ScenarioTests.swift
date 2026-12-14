import Foundation
import Testing
@testable import SlingCore

struct ScenarioTests {
    /// A pinned primary never recoils, so a massive satellite's own mass must
    /// not enter μ: G = 1, M = 1, m = 1, r = 10 ⇒ v² = GM/r = 0.1 (not 0.2).
    @Test func massiveSatelliteAroundPinnedPrimary() throws {
        let config = Config(gravitationalConstant: 1)
        let primary = Body.massive(id: Fixture.star, position: .zero, mass: 1, radius: 0.1, pinned: true)
        let orbit = Scenario.circularOrbit(around: primary, radius: 10, satelliteMass: 1, config: config)
        // 1e-15: one or two roundings in sqrt and its square.
        #expect(abs(orbit.velocity.lengthSquared - 0.1) < 1e-15)
        #expect(abs(Scenario.period(around: primary, semiMajorAxis: 10, satelliteMass: 1, config: config)
                    - 2 * Double.pi * 1000.0.squareRoot()) < 1e-9)
        let peri = Scenario.ellipticalOrbitAtPeriapsis(around: primary, semiMajorAxis: 10, eccentricity: 0.5,
                                                       satelliteMass: 1, config: config)
        // v_p² = μ(1+e)/(a(1−e)) = 1.5/5 = 0.3.
        #expect(abs(peri.velocity.lengthSquared - 0.3) < 1e-15)

        // And in the engine the satellite really stays circular.
        let sat = Body.massive(id: Fixture.planet, position: orbit.position, velocity: orbit.velocity, mass: 1, radius: 0.1)
        var world = try World(config: config, bodies: [primary, sat])
        var maxDR = 0.0
        for _ in 0..<2000 {  // ~1.4 orbits at default dt (≈ 23,800 steps per orbit)
            try world.advance(steps: 17)
            maxDR = max(maxDR, abs(world.pos(Fixture.planet).length - 10) / 10)
        }
        // Leapfrog radius oscillation ~(ω·dt)²/2 ≈ 3.5e-8 at this dt; with the
        // old μ = G(M+m) the orbit would be eccentric by ~1 (radius error ≫ 0.1).
        #expect(maxDR < 1e-6)
    }

    /// A free primary still uses the two-body μ = G(M + m).
    @Test func massiveSatelliteAroundFreePrimary() {
        let primary = Body.massive(id: Fixture.star, position: .zero, mass: 1, radius: 0.1)
        let orbit = Scenario.circularOrbit(around: primary, radius: 10, satelliteMass: 1, config: Config(gravitationalConstant: 1))
        #expect(abs(orbit.velocity.lengthSquared - 0.2) < 1e-15)
    }
}
