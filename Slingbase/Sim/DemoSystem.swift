import Foundation
import SlingCore

/// The solar system the app opens into. Every tuning constant for it lives
/// here (vision §9 Phase 1; ticket 0003).
///
/// Units are game units with `G = 1` (`Config.standard`): a body's mass is
/// its gravitational parameter, one game second is 120 fixed steps.
///
/// Engine constraint (SlingCore `Config.dt`): every orbit must take at least
/// ~1200 steps (10 game s) if circular and ~3600 steps (30 game s) if
/// eccentric (e ≤ 0.6). Tight moons get a longer period, never a smaller dt.
/// `DemoSystemTests` pins this for every orbit listed in `orbits`.
enum DemoSystem {
    enum Role: Sendable { case star, planet, moon, ship }

    /// How one body is drawn. Colours are linear-ish sRGB components 0…1.
    struct Look: Sendable {
        let id: BodyID
        let name: String
        let role: Role
        let color: (r: Double, g: Double, b: Double)
        /// How much game time the fading past trail covers. 0 = no trail.
        let trailSeconds: Double
    }

    /// One Kepler orbit in the initial state, for the timestep check.
    struct Orbit: Sendable {
        let body: BodyID
        let mu: Double
        let semiMajorAxis: Double
        let eccentricity: Double
        var period: Double { 2 * Double.pi * (semiMajorAxis * semiMajorAxis * semiMajorAxis / mu).squareRoot() }
    }

    static let config = Config.standard

    // MARK: Identities

    static let star = BodyID(1)
    static let ember = BodyID(2)    // innermost rocky planet
    static let tide = BodyID(3)     // small ocean world
    static let dune = BodyID(4)     // mid planet
    static let atlas = BodyID(5)    // the big one, with the moon
    static let atlasMoon = BodyID(6)
    static let shipInner = BodyID(10)
    static let shipOuter = BodyID(11)

    // MARK: Tuning

    /// Star mass (= GM). Sets the time scale: an orbit of radius r takes
    /// 2π·√(r³/starMass) game seconds; 90 units ≈ 17 s.
    static let starMass = 100_000.0
    static let starRadius = 10.0

    /// Planets: orbit radius, mass and radius. Masses are 0.02–0.25 % of the
    /// star's. Each planet sits outside its neighbours' chaotic zones
    /// (≈ 1.3·(m/M)^(2/7)·a), so the system stays orderly for a long session;
    /// `DemoSystemTests` runs ten game minutes to check.
    /// Neighbouring period ratios (2.15, 1.60, 2.18) stay clear of strong
    /// resonances (2:1, 3:2, 5:3), which would pump eccentricities.
    static let emberOrbit = 90.0, emberMass = 5.0, emberRadius = 2.8        // T ≈ 17 s
    static let tideOrbit = 150.0, tideMass = 20.0, tideRadius = 4.0         // T ≈ 36 s
    static let duneOrbit = 205.0, duneMass = 15.0, duneRadius = 3.6         // T ≈ 58 s
    static let atlasOrbit = 345.0, atlasMass = 250.0, atlasRadius = 5.2     // T ≈ 127 s

    /// The moon's period around Atlas. ≥ 10 s keeps it ≥ 1200 steps per
    /// orbit; at this period it sits at ~0.3 of Atlas's Hill radius, well
    /// inside the prograde stability limit.
    static let moonPeriod = 11.0
    static let moonMass = 2.0, moonRadius = 1.3

    /// Ships: a circular orbit between Ember and Tide (T ≈ 26 s), and a
    /// clockwise (retrograde) one between Dune and Atlas (T ≈ 76 s), clear of
    /// both planets' chaotic zones. Its trail crosses the others'.
    static let shipInnerOrbit = 120.0
    static let shipOuterOrbit = 245.0
    static let shipRadius = 0.2

    /// How each body is drawn. Trails cover roughly a third of an orbit.
    static let looks: [Look] = [
        Look(id: star, name: "Star", role: .star, color: (1.0, 0.86, 0.58), trailSeconds: 0),
        Look(id: ember, name: "Ember", role: .planet, color: (0.92, 0.52, 0.36), trailSeconds: 6),
        Look(id: tide, name: "Tide", role: .planet, color: (0.42, 0.74, 0.86), trailSeconds: 12),
        Look(id: dune, name: "Dune", role: .planet, color: (0.86, 0.74, 0.52), trailSeconds: 20),
        Look(id: atlas, name: "Atlas", role: .planet, color: (0.56, 0.62, 0.98), trailSeconds: 40),
        Look(id: atlasMoon, name: "Moon", role: .moon, color: (0.78, 0.78, 0.80), trailSeconds: 6),
        Look(id: shipInner, name: "Ship 1", role: .ship, color: (0.72, 0.96, 1.0), trailSeconds: 9),
        Look(id: shipOuter, name: "Ship 2", role: .ship, color: (0.72, 0.96, 1.0), trailSeconds: 24),
    ]

    static func look(_ id: BodyID) -> Look? { looks.first { $0.id == id } }

    /// Every orbit in the initial state (for the steps-per-period check).
    static var orbits: [Orbit] {
        [
            Orbit(body: ember, mu: starMass, semiMajorAxis: emberOrbit, eccentricity: 0),
            Orbit(body: tide, mu: starMass, semiMajorAxis: tideOrbit, eccentricity: 0),
            Orbit(body: dune, mu: starMass, semiMajorAxis: duneOrbit, eccentricity: 0),
            Orbit(body: atlas, mu: starMass, semiMajorAxis: atlasOrbit, eccentricity: 0),
            Orbit(body: atlasMoon, mu: atlasMass + moonMass, semiMajorAxis: moonOrbitRadius, eccentricity: 0),
            Orbit(body: shipInner, mu: starMass, semiMajorAxis: shipInnerOrbit, eccentricity: 0),
            Orbit(body: shipOuter, mu: starMass, semiMajorAxis: shipOuterOrbit, eccentricity: 0),
        ]
    }

    /// The moon's orbit radius around Atlas, from `moonPeriod` (Kepler's third law).
    static var moonOrbitRadius: Double {
        let mu = atlasMass + moonMass
        let n = moonPeriod / (2 * Double.pi)
        return Foundation.cbrt(mu * n * n)
    }

    /// The initial world. The star is pinned at the origin; starting angles
    /// are spread round it so the first frame isn't a line-up.
    static func makeWorld() -> World {
        let sun = Body.massive(id: star, position: .zero, mass: starMass, radius: starRadius, pinned: true)

        func planet(_ id: BodyID, orbit: Double, mass: Double, radius: Double, angle: Double) -> Body {
            let o = Scenario.circularOrbit(around: sun, radius: orbit, angle: angle, config: config)
            return .massive(id: id, position: o.position, velocity: o.velocity, mass: mass, radius: radius)
        }

        // Atlas and its moon: the pair's barycentre follows a circular orbit
        // around the star; each body sits on its side of the barycentre, so
        // Atlas wobbles but doesn't drift.
        let bary = Scenario.circularOrbit(around: sun, radius: atlasOrbit, angle: 2.3, config: config)
        // Relative orbit: μ = G(m_atlas + m_moon), expressed as an orbit around
        // a pinned stand-in of the pair's total mass.
        let pair = Body.massive(id: BodyID(0), position: .zero, mass: atlasMass + moonMass, radius: 0, pinned: true)
        let rel = Scenario.circularOrbit(around: pair, radius: moonOrbitRadius, angle: 0.6, config: config)
        let total = atlasMass + moonMass
        let atlasBody = Body.massive(id: atlas,
                                     position: bary.position - rel.position * (moonMass / total),
                                     velocity: bary.velocity - rel.velocity * (moonMass / total),
                                     mass: atlasMass, radius: atlasRadius)
        let moonBody = Body.massive(id: atlasMoon,
                                    position: bary.position + rel.position * (atlasMass / total),
                                    velocity: bary.velocity + rel.velocity * (atlasMass / total),
                                    mass: moonMass, radius: moonRadius)

        let s1 = Scenario.circularOrbit(around: sun, radius: shipInnerOrbit, angle: 4.0, config: config)
        let s2 = Scenario.circularOrbit(around: sun, radius: shipOuterOrbit, angle: 5.4, direction: .clockwise,
                                        config: config)
        let bodies: [Body] = [
            sun,
            planet(ember, orbit: emberOrbit, mass: emberMass, radius: emberRadius, angle: 0.4),
            planet(tide, orbit: tideOrbit, mass: tideMass, radius: tideRadius, angle: 3.6),
            planet(dune, orbit: duneOrbit, mass: duneMass, radius: duneRadius, angle: 1.2),
            atlasBody,
            moonBody,
            .ship(id: shipInner, position: s1.position, velocity: s1.velocity, radius: shipRadius),
            .ship(id: shipOuter, position: s2.position, velocity: s2.velocity, radius: shipRadius),
        ]
        do {
            return try World(config: config, bodies: bodies)
        } catch {
            // The constants above are fixed; DemoSystemTests builds this world.
            fatalError("Demo system is invalid: \(error)")
        }
    }

    /// The radius (game units) the "whole system" view frames: Atlas's orbit
    /// plus its moon and a margin.
    static let systemExtent = atlasOrbit + 30
}
