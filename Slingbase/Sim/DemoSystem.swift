import Foundation
import SlingCore

/// The solar system the app opens into. Every tuning constant for it lives
/// here (vision §9 Phase 1; tickets 0003, 0009).
///
/// Units are game units with `G = 1` (`Config.standard`): a body's mass is
/// its gravitational parameter, one game second is 120 fixed steps.
///
/// Engine constraint (SlingCore `Config.dt`): every orbit must take at least
/// ~1200 steps (10 game s) if circular and ~3600 steps (30 game s) if
/// eccentric (e ≤ 0.6). Tight moons get a longer period, never a smaller dt.
/// `DemoSystemTests` pins this for every orbit listed in `orbits`.
///
/// ## Layout (0009)
/// Four inner planets on circular orbits (Atlas with its moon), an ice giant
/// (Rime) and two small bodies in its 3:2 mean-motion resonance (Wisp, and
/// Shade on the opposite phase, like Pluto and Orcus with Neptune), and a
/// far, massless asteroid belt. The numbers were designed with a headless
/// SlingCore run and are pinned by `DemoSystemTests` over 20 000 game
/// seconds: no two massive bodies within 3 Hill radii, every planet's
/// semi-major axis within 2 %, Wisp's resonant angle librating about 180°.
///
/// Collision radii are small (0009: 3–5× smaller than 0003's) so flybys
/// bend visibly before a ship hits anything: each planet's Hill radius is
/// several times its radius. The renderer keeps a minimum drawn size, and
/// taps hit the larger of drawn and collision size.
///
/// Hill radius r_H = q·(m / 3M)^(1/3), q = a(1 − e) the periapsis (the
/// convention 0012 uses too). M = 100 000.
///
/// | body  |     a |    e |   m | radius |  r_H | r_H / radius | period |
/// |-------|------:|-----:|----:|-------:|-----:|-------------:|-------:|
/// | Ember |    90 | 0    |  15 |   0.70 |  3.3 |          4.7 |   17 s |
/// | Tide  |   150 | 0    |  20 |   1.00 |  6.1 |          6.1 |   36 s |
/// | Dune  |   205 | 0    |  15 |   0.90 |  7.6 |          8.4 |   58 s |
/// | Atlas |   345 | 0    | 250 |   1.70 | 32.4 |           19 |  127 s |
/// | Moon  | 9.2 * | 0    |   2 |   0.35 |  1.3 |          3.6 |   11 s |
/// | Rime  |   600 | 0    | 150 |   2.00 | 47.6 |           24 |  292 s |
/// | Wisp  |   788 | 0.25 |   4 |   0.50 | 14.0 |           28 |  439 s |
/// | Shade |   788 | 0.20 |   3 |   0.45 | 13.6 |           30 |  439 s |
///
/// \* around Atlas; its r_H is the moon's own, relative to Atlas (m / 3·252).
enum DemoSystem {
    enum Role: Sendable { case star, planet, moon, ship, asteroid }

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
    static let rime = BodyID(7)     // outer ice giant
    static let wisp = BodyID(8)     // small body in Rime's 3:2 resonance, crosses its orbit
    static let shade = BodyID(9)    // the same resonance, opposite phase
    static let shipInner = BodyID(10)
    static let shipOuter = BodyID(11)
    /// Asteroids are `firstAsteroid ..< firstAsteroid + beltCount`, after
    /// every other id (so they come last in the world's body order).
    static let firstAsteroid = 1000

    // MARK: Tuning

    /// Star mass (= GM). Sets the time scale: an orbit of radius r takes
    /// 2π·√(r³/starMass) game seconds; 90 units ≈ 17 s.
    static let starMass = 100_000.0
    static let starRadius = 10.0

    /// Inner planets: orbit radius, mass and collision radius (table above).
    /// Each sits outside its neighbours' chaotic zones (≈ 1.3·(m/M)^(2/7)·a).
    /// Neighbouring period ratios (2.15, 1.60, 2.18) stay clear of strong
    /// resonances (2:1, 3:2, 5:3), which would pump eccentricities. Ember's
    /// mass was tripled in 0009 so its Hill radius is several radii.
    static let emberOrbit = 90.0, emberMass = 15.0, emberRadius = 0.7        // T ≈ 17 s
    static let tideOrbit = 150.0, tideMass = 20.0, tideRadius = 1.0          // T ≈ 36 s
    static let duneOrbit = 205.0, duneMass = 15.0, duneRadius = 0.9          // T ≈ 58 s
    static let atlasOrbit = 345.0, atlasMass = 250.0, atlasRadius = 1.7      // T ≈ 127 s

    /// The moon's period around Atlas. ≥ 10 s keeps it ≥ 1200 steps per
    /// orbit; at this period it sits at ~0.3 of Atlas's Hill radius, well
    /// inside the prograde stability limit.
    static let moonPeriod = 11.0
    static let moonMass = 2.0, moonRadius = 0.35

    /// Rime, the outer giant: circular (like Neptune). An eccentric giant
    /// (e ≥ 0.08) was tried and pumped the inner planets' orbits (Tide and
    /// Dune came within 2.4 Hill radii). Its period to Atlas's is 2.3.
    static let rimeOrbit = 600.0, rimeMass = 150.0, rimeRadius = 2.0          // T ≈ 292 s

    /// Wisp and Shade: in 3:2 mean-motion resonance with Rime (three Rime
    /// orbits for two of theirs). The resonant angle
    /// φ = 3λ − 2λ_Rime − ϖ starts at 180° (each starts at periapsis with
    /// Rime 90° away), where conjunctions with Rime happen near their
    /// aphelion, far from Rime. Wisp's periapsis (591) is inside Rime's
    /// orbit, so it is sometimes nearer the star than Rime, yet the
    /// resonance keeps them ≥ 5 Rime Hill radii apart. `resonantRatio`
    /// puts each at the libration centre (measured: exact 3:2 Kepler
    /// commensurability plus ~0.2 %, where the libration amplitude is
    /// smallest, ~15°); 0.6 % either side still librates, so it isn't luck.
    static let wispEccentricity = 0.25, wispMass = 4.0, wispRadius = 0.5
    static let wispResonantRatio = 1.002
    /// Where Wisp's periapsis points (radians); Rime starts 90° behind it.
    static let wispPeriapsisAngle = 1.0
    static let shadeEccentricity = 0.2, shadeMass = 3.0, shadeRadius = 0.45
    static let shadeResonantRatio = 1.002
    /// Exact 3:2 Kepler commensurability with Rime: a·(3/2)^(2/3).
    static var resonantOrbit: Double { rimeOrbit * pow(1.5, 2.0 / 3.0) }
    static var wispOrbit: Double { resonantOrbit * wispResonantRatio }
    static var shadeOrbit: Double { resonantOrbit * shadeResonantRatio }

    /// The asteroid belt: `beltCount` massless particles (they feel gravity,
    /// exert none, have no trails, and ships pass through them) on
    /// low-eccentricity orbits between `beltInner` and `beltOuter`: beyond
    /// Wisp's and Shade's aphelia (985, 946) and Rime's strong resonances
    /// (2:1 at 952). Measured over 20 000 s, no asteroid strays (worst
    /// e 0.05). A belt at 860–960, crossed by Wisp and Shade, lost half its
    /// asteroids to close passes. Spread with a low-discrepancy sequence,
    /// not random numbers, so the belt is the same every launch.
    static let beltCount = 200
    static let beltInner = 1060.0, beltOuter = 1160.0
    static let beltMaxEccentricity = 0.03

    /// Ships: a circular orbit between Ember and Tide (T ≈ 26 s), and a
    /// prograde one between Atlas and Rime (T ≈ 190 s), clear of both
    /// planets' chaotic zones, from which the outer system is one burn away.
    static let shipInnerOrbit = 120.0
    static let shipOuterOrbit = 452.0
    static let shipRadius = 0.2

    /// How each named body is drawn. Inner trails cover roughly a third of
    /// an orbit; the slow outer bodies' cover less (a long arc anyway, and
    /// the opening prewarm runs the longest trail's length).
    static let looks: [Look] = [
        Look(id: star, name: "Star", role: .star, color: (1.0, 0.86, 0.58), trailSeconds: 0),
        Look(id: ember, name: "Ember", role: .planet, color: (0.92, 0.52, 0.36), trailSeconds: 6),
        Look(id: tide, name: "Tide", role: .planet, color: (0.42, 0.74, 0.86), trailSeconds: 12),
        Look(id: dune, name: "Dune", role: .planet, color: (0.86, 0.74, 0.52), trailSeconds: 20),
        Look(id: atlas, name: "Atlas", role: .planet, color: (0.56, 0.62, 0.98), trailSeconds: 40),
        Look(id: atlasMoon, name: "Moon", role: .moon, color: (0.78, 0.78, 0.80), trailSeconds: 6),
        Look(id: rime, name: "Rime", role: .planet, color: (0.62, 0.86, 0.88), trailSeconds: 60),
        Look(id: wisp, name: "Wisp", role: .planet, color: (0.84, 0.76, 0.92), trailSeconds: 70),
        Look(id: shade, name: "Shade", role: .planet, color: (0.70, 0.66, 0.74), trailSeconds: 70),
        Look(id: shipInner, name: "Ship 1", role: .ship, color: (0.72, 0.96, 1.0), trailSeconds: 9),
        Look(id: shipOuter, name: "Ship 2", role: .ship, color: (0.72, 0.96, 1.0), trailSeconds: 40),
    ]

    /// Every asteroid shares one look: a dim dot, no trail.
    static let asteroidLook = Look(id: BodyID(firstAsteroid), name: "Asteroid", role: .asteroid,
                                   color: (0.66, 0.62, 0.58), trailSeconds: 0)

    static func isAsteroid(_ id: BodyID) -> Bool {
        id.rawValue >= firstAsteroid && id.rawValue < firstAsteroid + beltCount
    }

    static func look(_ id: BodyID) -> Look? {
        isAsteroid(id) ? asteroidLook : looks.first { $0.id == id }
    }

    /// Every orbit in the initial state (for the steps-per-period check).
    static var orbits: [Orbit] {
        [
            Orbit(body: ember, mu: starMass, semiMajorAxis: emberOrbit, eccentricity: 0),
            Orbit(body: tide, mu: starMass, semiMajorAxis: tideOrbit, eccentricity: 0),
            Orbit(body: dune, mu: starMass, semiMajorAxis: duneOrbit, eccentricity: 0),
            Orbit(body: atlas, mu: starMass, semiMajorAxis: atlasOrbit, eccentricity: 0),
            Orbit(body: atlasMoon, mu: atlasMass + moonMass, semiMajorAxis: moonOrbitRadius, eccentricity: 0),
            Orbit(body: rime, mu: starMass, semiMajorAxis: rimeOrbit, eccentricity: 0),
            Orbit(body: wisp, mu: starMass, semiMajorAxis: wispOrbit, eccentricity: wispEccentricity),
            Orbit(body: shade, mu: starMass, semiMajorAxis: shadeOrbit, eccentricity: shadeEccentricity),
            Orbit(body: shipInner, mu: starMass, semiMajorAxis: shipInnerOrbit, eccentricity: 0),
            Orbit(body: shipOuter, mu: starMass, semiMajorAxis: shipOuterOrbit, eccentricity: 0),
        ] + (0..<beltCount).map { k in
            let el = beltElements(k)
            return Orbit(body: BodyID(firstAsteroid + k), mu: starMass, semiMajorAxis: el.semiMajorAxis,
                         eccentricity: el.eccentricity)
        }
    }

    /// The moon's orbit radius around Atlas, from `moonPeriod` (Kepler's third law).
    static var moonOrbitRadius: Double {
        let mu = atlasMass + moonMass
        let n = moonPeriod / (2 * Double.pi)
        return Foundation.cbrt(mu * n * n)
    }

    /// Asteroid `k`'s initial orbit. Additive recurrences (fractional parts
    /// of k·α for irrational α, a low-discrepancy sequence) spread semi-major
    /// axis, eccentricity, periapsis direction and phase evenly without
    /// clumping; it is fixed arithmetic, so every launch is identical.
    static func beltElements(_ k: Int) -> OrbitalElements {
        func spread(_ alpha: Double) -> Double {
            let x = Double(k + 1) * alpha
            return x - x.rounded(.down)
        }
        return OrbitalElements(semiMajorAxis: beltInner + (beltOuter - beltInner) * spread(0.618_033_988_749_895),
                               eccentricity: beltMaxEccentricity * spread(0.414_213_562_373_095),
                               periapsisLongitude: 2 * Double.pi * spread(0.754_877_666_246_693),
                               meanAnomaly: 2 * Double.pi * spread(0.569_840_290_998_053))
    }

    /// The initial world. The star is pinned at the origin; starting angles
    /// are spread round it so the first frame isn't a line-up.
    static func makeWorld() -> World {
        let sun = Body.massive(id: star, position: .zero, mass: starMass, radius: starRadius, pinned: true)

        func planet(_ id: BodyID, orbit: Double, mass: Double, radius: Double, angle: Double) -> Body {
            let o = Scenario.circularOrbit(around: sun, radius: orbit, angle: angle, config: config)
            return .massive(id: id, position: o.position, velocity: o.velocity, mass: mass, radius: radius)
        }
        func planet(_ id: BodyID, _ elements: OrbitalElements, mass: Double, radius: Double) -> Body {
            let o = Scenario.orbit(around: sun, elements, config: config)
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

        // The resonant trio: Wisp at periapsis, Rime 90° behind it (φ = 180°);
        // Shade at periapsis on the opposite side (φ = 180° too).
        let theta = wispPeriapsisAngle
        let rimeBody = planet(rime, orbit: rimeOrbit, mass: rimeMass, radius: rimeRadius, angle: theta - Double.pi / 2)
        let wispBody = planet(wisp, OrbitalElements(semiMajorAxis: wispOrbit, eccentricity: wispEccentricity,
                                                    periapsisLongitude: theta),
                              mass: wispMass, radius: wispRadius)
        let shadeBody = planet(shade, OrbitalElements(semiMajorAxis: shadeOrbit, eccentricity: shadeEccentricity,
                                                      periapsisLongitude: theta + Double.pi),
                               mass: shadeMass, radius: shadeRadius)

        let s1 = Scenario.circularOrbit(around: sun, radius: shipInnerOrbit, angle: 4.0, config: config)
        let s2 = Scenario.circularOrbit(around: sun, radius: shipOuterOrbit, angle: 5.4, config: config)
        var bodies: [Body] = [
            sun,
            planet(ember, orbit: emberOrbit, mass: emberMass, radius: emberRadius, angle: 0.4),
            planet(tide, orbit: tideOrbit, mass: tideMass, radius: tideRadius, angle: 3.6),
            planet(dune, orbit: duneOrbit, mass: duneMass, radius: duneRadius, angle: 1.2),
            atlasBody,
            moonBody,
            rimeBody,
            wispBody,
            shadeBody,
            .ship(id: shipInner, position: s1.position, velocity: s1.velocity, radius: shipRadius),
            .ship(id: shipOuter, position: s2.position, velocity: s2.velocity, radius: shipRadius),
        ]
        for k in 0..<beltCount {
            let o = Scenario.orbit(around: sun, beltElements(k), config: config)
            bodies.append(.particle(id: BodyID(firstAsteroid + k), position: o.position, velocity: o.velocity))
        }
        do {
            return try World(config: config, bodies: bodies)
        } catch {
            // The constants above are fixed; DemoSystemTests builds this world.
            fatalError("Demo system is invalid: \(error)")
        }
    }

    /// The radius (game units) the "whole system" view frames: the belt's
    /// outer edge at its farthest (or Wisp's aphelion, if farther), plus a margin.
    static var systemExtent: Double {
        max(beltOuter * (1 + beltMaxEccentricity), wispOrbit * (1 + wispEccentricity)) + 30
    }
}
