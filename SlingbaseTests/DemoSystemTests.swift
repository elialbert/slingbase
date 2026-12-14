import SlingCore
import Testing
@testable import Slingbase

struct DemoSystemTests {
    @Test func everyBodyHasALookAndAnOrbitCheck() {
        let world = DemoSystem.makeWorld()
        #expect(world.bodies.count == DemoSystem.looks.count)
        for b in world.bodies { #expect(DemoSystem.look(b.id) != nil) }
        // Everything but the star is in the orbit list.
        #expect(Set(DemoSystem.orbits.map(\.body.rawValue)) ==
                Set(world.bodies.map(\.id.rawValue)).subtracting([DemoSystem.star.rawValue]))
        #expect((3...5).contains(world.bodies.filter { DemoSystem.look($0.id)?.role == .planet }.count))
        #expect((1...2).contains(world.bodies.filter(\.isShip).count))
    }

    /// The engine's accuracy bounds (SlingCore `Config.dt`): ≥ 1200 steps per
    /// circular orbit, ≥ 3600 for eccentric ones.
    @Test func everyOrbitHasEnoughStepsPerPeriod() {
        let stepsPerSecond = DemoSystem.config.stepsPerSecond
        for orbit in DemoSystem.orbits {
            let steps = orbit.period * stepsPerSecond
            let minimum = orbit.eccentricity > 0.02 ? 3600.0 : 1200.0
            #expect(steps >= minimum, "\(orbit.body) takes \(steps) steps per period")
            #expect(orbit.eccentricity <= 0.6)
        }
    }

    @Test func innerOrbitTakesTensOfSeconds() {
        let fastestPlanet = DemoSystem.orbits.filter { DemoSystem.look($0.body)?.role == .planet }
            .map(\.period).min() ?? 0
        #expect((10...40).contains(fastestPlanet))
    }

    /// Ten game minutes (72 000 steps): nobody crashes, nothing escapes, the
    /// moon stays bound to Atlas, planets stay near their orbits. Bounds are
    /// loose on purpose (mutual perturbations are real), but a broken setup
    /// (moon outside the Hill sphere, overlapping orbits) fails them.
    @Test func systemStaysOrderlyForTenMinutes() throws {
        var world = DemoSystem.makeWorld()
        var events: [Event] = []
        let steps = Int(600 * DemoSystem.config.stepsPerSecond)
        var worstPlanetDrift = 0.0
        var worstMoonDistance = 0.0
        let planets: [(BodyID, Double)] = [
            (DemoSystem.ember, DemoSystem.emberOrbit), (DemoSystem.tide, DemoSystem.tideOrbit),
            (DemoSystem.dune, DemoSystem.duneOrbit), (DemoSystem.atlas, DemoSystem.atlasOrbit),
        ]
        for _ in 0..<(steps / 600) {
            events += try world.advance(steps: 600)
            for (id, a) in planets {
                let r = try #require(world.body(id)).position.length
                worstPlanetDrift = max(worstPlanetDrift, abs(r - a) / a)
            }
            let moon = try #require(world.body(DemoSystem.atlasMoon))
            let atlas = try #require(world.body(DemoSystem.atlas))
            worstMoonDistance = max(worstMoonDistance, (moon.position - atlas.position).length)
        }
        let collisions = events.filter { if case .collision = $0.kind { true } else { false } }
        #expect(collisions.isEmpty)
        #expect(worstPlanetDrift < 0.05, "planet radius drift \(worstPlanetDrift)")
        #expect(worstMoonDistance < DemoSystem.moonOrbitRadius * 1.3, "moon distance \(worstMoonDistance)")
        for ship in [DemoSystem.shipInner, DemoSystem.shipOuter] {
            let r = try #require(world.body(ship)).position.length
            #expect(r > DemoSystem.starRadius * 4 && r < DemoSystem.systemExtent)
        }
    }

    @Test func worldIsDeterministic() throws {
        var a = DemoSystem.makeWorld(), b = DemoSystem.makeWorld()
        #expect(a == b)
        try a.advance(steps: 2000)
        try b.advance(steps: 2000)
        #expect(a == b)
    }
}
