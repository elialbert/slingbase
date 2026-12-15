import Foundation
import Testing
@testable import SlingCore

/// `OrbitalElements`: setup and measurement helpers (never in the step).
struct KeplerTests {
    /// Elements → state → elements returns what went in, for a spread of
    /// eccentricities and phases (round-off only: ~1e-12 relative).
    @Test func elementsRoundTrip() throws {
        for e in [0.0, 0.05, 0.25, 0.6, 0.9] {
            for m in stride(from: -3.0, through: 3.0, by: 0.7) {
                let el = OrbitalElements(semiMajorAxis: 600, eccentricity: e, periapsisLongitude: 1.3, meanAnomaly: m)
                let s = el.state(mu: 1e5)
                let back = try #require(OrbitalElements(position: s.position, velocity: s.velocity, mu: 1e5))
                #expect(abs(back.semiMajorAxis - 600) < 1e-9)
                #expect(abs(back.eccentricity - e) < 1e-10)
                // λ = ϖ + M is defined even for a circle (where ϖ isn't).
                #expect(abs(remainder(back.meanLongitude - el.meanLongitude, 2 * .pi)) < 1e-9)
                if e > 0 { #expect(abs(remainder(back.periapsisLongitude - 1.3, 2 * .pi)) < 1e-9) }
            }
        }
    }

    /// At M = 0 it is the periapsis state `Scenario` already builds.
    @Test func periapsisMatchesScenario() {
        let star = Fixture.pinnedStar(mass: 1e5)
        let a = Scenario.orbit(around: star, OrbitalElements(semiMajorAxis: 700, eccentricity: 0.25, periapsisLongitude: 0.4))
        let b = Scenario.ellipticalOrbitAtPeriapsis(around: star, semiMajorAxis: 700, eccentricity: 0.25, angle: 0.4)
        #expect((a.position - b.position).length < 1e-9)
        #expect((a.velocity - b.velocity).length < 1e-12)
    }

    /// Integrated for one period, the engine's orbit comes back to where the
    /// elements put it, and its measured elements stay put meanwhile.
    @Test func engineFollowsTheElements() throws {
        let star = Fixture.pinnedStar(mass: 1e5)
        let el = OrbitalElements(semiMajorAxis: 300, eccentricity: 0.3, periapsisLongitude: 2, meanAnomaly: 0.5)
        let o = Scenario.orbit(around: star, el)
        var world = try World(bodies: [star, .ship(id: Fixture.ship, position: o.position, velocity: o.velocity)])
        let period = Scenario.period(around: star, semiMajorAxis: 300)   // ≈ 103 s, 12 400 steps
        let steps = Int((period / world.config.dt).rounded())
        var worstA = 0.0
        for _ in 0..<(steps / 100) {
            try world.advance(steps: 100)
            let now = try #require(world.orbitalElements(of: Fixture.ship, relativeTo: Fixture.star))
            worstA = max(worstA, abs(now.semiMajorAxis - 300) / 300)
        }
        try world.advance(to: steps)
        // Leapfrog at ~12 000 steps/orbit, e = 0.3: energy (so a) error
        // oscillates at O((ω·dt)²) amplitude, ≲ 1e-6 relative; the position
        // after one period is off by the rounded step (< half a step of
        // travel: ≤ 25 units/s × dt/2 ≈ 0.1) plus a phase error of
        // ~(ω·dt)²·2π·r ≈ 5e-4.
        #expect(worstA < 1e-5)
        #expect((world.pos(Fixture.ship) - o.position).length < 0.2)
        // Not bound or clockwise: nil.
        #expect(OrbitalElements(position: Vec2(100, 0), velocity: Vec2(0, 100), mu: 1e5) == nil)
        #expect(OrbitalElements(position: Vec2(100, 0), velocity: Vec2(0, -30), mu: 1e5) == nil)
    }
}
