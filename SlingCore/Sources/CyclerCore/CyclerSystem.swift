import Foundation
import SlingCore

/// Where a game is played: the star, the planets on their rails, the rocks and
/// where comets come by. Data, and part of the game: it is in `CyclerState` and
/// in the save, and never changes while a game lasts. The rules, previews and
/// the picture all ask the game's own.
///
/// `classic` is the system the web prototype has (fixtures/cycler/golden.json).
public struct CyclerSystem: Equatable, Sendable {
    /// A planet on a circular rail round the star.
    public struct Planet: Equatable, Sendable {
        public let id: BodyID
        public let name: String
        public let mass: Double
        /// Collision radius: its solid core, smaller than it is drawn.
        public let radius: Double
        /// How big it is drawn. Slingshot zones are measured in this.
        public let drawnRadius: Double
        /// sRGB, 0…255.
        public let color: SIMD3<UInt8>
        /// Drawn with bands of cloud; with a tilted ring round it.
        public let hasBands: Bool, hasRing: Bool
        /// Its track. The star is pinned at the origin, so the track alone says where it is.
        public let rail: Rail

        /// Radius of its track.
        public var orbitRadius: Double { rail.radius }
        /// Angle on its track at step 0.
        public var phase: Double { rail.phase }
        /// The distance inside which it gives a slingshot (if it isn't home).
        public var slingRadius: Double { drawnRadius * Cycler.slingZone }
    }

    /// Rocks all the way round the star, in gentle clumps: any orbit that
    /// crosses a belt meets something.
    public struct Belt: Equatable, Sendable {
        /// Its inner edge, and how wide it is.
        public let inner: Double, width: Double
        public let count: Int
        /// Worth of each unit of its ore, and how much a rock holds.
        public let grade: Double, ore: Double
        /// How strongly its rocks bunch up, and how often.
        let clump: Double, wave: Double
        /// The least a rock is drawn at, and how much more the biggest is.
        let size: Double, sizeSpread: Double

        public var outer: Double { inner + width }
    }

    /// Rocks on a planet's own track, 60° ahead of it and behind.
    public struct Trojans: Equatable, Sendable {
        public let planet: BodyID
        /// How many there are on each side.
        public let count: Int
        public let grade: Double, ore: Double
        /// They are this far from the track at most.
        static let spread = 14.0
    }

    /// What decides which comets come by (`Comet`).
    public struct Comets: Equatable, Sendable {
        let seed: Int
        /// The nearest the star one passes, and how much further out the furthest does.
        public let nearest: Double, spread: Double
    }

    /// What `generated` made it from; nil: the classic one.
    public let seed: UInt64?
    /// The pinned star's mass (G = 1) and collision radius.
    public let starMass: Double, starRadius: Double
    /// Home first, then outward. (Never more than `mostPlanets`.)
    public let planets: [Planet]
    public let belts: [Belt]
    public let trojans: [Trojans]
    let rockSeed: Int
    public let comets: Comets
    /// The radius that shows everything.
    public let extent: Double
    /// What the opening view shows across a phone held upright, either side of the star.
    public let across: Double
    /// Every planet's L4 and L5, in the planets' order, the one ahead first.
    public let lagrangeTracks: [LagrangeTrack]
    /// Worth handed over that grows a ring here by a unit of length: `Cycler.ringsWorth` over
    /// the length of every planet's track, home's too. (About 2.5 in classic.)
    public let ringCost: Double

    /// Room there is in a probe for how its passes are going (`Probe.Passes`), and home.
    public static let mostPlanets = 5

    init(seed: UInt64?, starMass: Double, starRadius: Double, planets: [Planet], belts: [Belt], trojans: [Trojans], rockSeed: Int,
         comets: Comets, extent: Double, across: Double) {
        precondition((2...Self.mostPlanets).contains(planets.count) && planets[0].id == Cycler.tide)
        (self.seed, self.starMass, self.starRadius, self.planets) = (seed, starMass, starRadius, planets)
        (self.belts, self.trojans, self.rockSeed, self.comets) = (belts, trojans, rockSeed, comets)
        (self.extent, self.across) = (extent, across)
        ringCost = Cycler.ringsWorth / planets.reduce(0) { $0 + 2 * .pi * $1.orbitRadius }
        lagrangeTracks = planets.flatMap { p in
            [(LagrangePoint.Side.ahead, 1.0), (.behind, -1.0)].map { side, sign in
                LagrangeTrack(point: LagrangePoint(planet: p.id, side: side),
                              orbit: Orbit(semiMajorAxis: p.orbitRadius, eccentricity: 0, periapsisAngle: 0,
                                           meanMotion: Self.orbitRate(starMass: starMass, radius: p.orbitRadius),
                                           meanAnomalyAtStart: p.phase + (sign * Double.pi) / 3))
            }
        }
    }

    // MARK: Lookup

    /// Where probes leave from and hand over what they skim.
    public var home: Planet { planets[0] }
    /// The planets that give slingshots: all but home.
    public var slingers: ArraySlice<Planet> { planets.dropFirst() }
    public func planet(_ id: BodyID) -> Planet? { planets.first { $0.id == id } }

    /// Past this distance from the star a probe is gone.
    public var lost: Double { extent * 1.4 }

    /// Angular speed (rad/s) of a circular orbit of `radius` round a star of `starMass`.
    static func orbitRate(starMass: Double, radius r: Double) -> Double { (starMass / (r * r * r)).squareRoot() }
    /// And round this star.
    public func orbitRate(radius r: Double) -> Double { Self.orbitRate(starMass: starMass, radius: r) }

    // MARK: Classic

    /// The system of the web prototype, and of every game before there were others.
    ///
    /// Its planets are light, and solid only at the core: planets at 2–5% of
    /// the star's mass undo any loop in a lap or two, and a heavy Tide pulls in
    /// a loop that comes home slowly. Tide is a net, not a well.
    public static let classic: CyclerSystem = {
        let star = 270_000.0
        func planet(_ id: Int, _ name: String, orbitRadius r: Double, mass: Double, radius: Double, drawnRadius: Double, phase: Double,
                    color: SIMD3<UInt8>, isGiant: Bool = false) -> Planet {
            Planet(id: BodyID(id), name: name, mass: mass, radius: radius, drawnRadius: drawnRadius, color: color, hasBands: isGiant, hasRing: isGiant,
                   rail: Rail(host: Cycler.star, radius: r, angularSpeed: orbitRate(starMass: star, radius: r), phase: phase))
        }
        return CyclerSystem(
            seed: nil, starMass: star, starRadius: 16,
            planets: [
                planet(2, "Tide", orbitRadius: 165, mass: 1, radius: 0.5, drawnRadius: 10, phase: -1.2, color: [92, 170, 255]),
                planet(3, "Dune", orbitRadius: 265, mass: 2000, radius: 5, drawnRadius: 9, phase: 0.6, color: [240, 176, 92]),
                planet(4, "Atlas", orbitRadius: 390, mass: 6000, radius: 8, drawnRadius: 13, phase: 2.4, color: [132, 122, 235], isGiant: true),
            ],
            // Inside Tide's track; between Tide and Dune; the rich one between Dune and Atlas.
            belts: [
                Belt(inner: 112, width: 18, count: 14, grade: 1, ore: 60, clump: 0.35, wave: 1.8, size: 1.8, sizeSpread: 0.8),
                Belt(inner: 205, width: 30, count: 28, grade: 1, ore: 80, clump: 0.35, wave: 1.8, size: 2, sizeSpread: 1),
                Belt(inner: 315, width: 45, count: 24, grade: 3, ore: 140, clump: 0.5, wave: 1.3, size: 2.5, sizeSpread: 1.5),
            ],
            trojans: [Trojans(planet: BodyID(4), count: 6, grade: 5, ore: 200)],
            rockSeed: 20261, comets: Comets(seed: 7919, nearest: 80, spread: 100), extent: 410, across: 285)
    }()

    // MARK: A game's beginning

    /// The star and the planets on their rails at step 0, no ships.
    func makeWorld() -> World {
        let bodies = [Body.massive(id: Cycler.star, position: .zero, mass: starMass, radius: starRadius, pinned: true)]
            + planets.map { Body.massive(id: $0.id, mass: $0.mass, radius: $0.radius, rail: $0.rail) }
        do { return try World(config: Cycler.engine, bodies: bodies) } catch {
            preconditionFailure("a system that is none: \(error)")
        }
    }

    /// The rocks a game here starts with, all of them full: belt by belt, then
    /// the trojans, of each planet those ahead first.
    func makeRocks() -> [Rock] {
        var random = Mulberry32(seed: rockSeed)
        var rocks: [Rock] = []
        /// The angle of rock `k` of `n`: evenly spaced, then clumped and jittered.
        func angle(_ k: Int, of n: Int, clump: Double, wave: Double) -> Double {
            let k = Double(k)
            return ((k + clump * sin(k * wave) + 0.3 * random.next()) / Double(n)) * 2 * Double.pi
        }
        // (the order values are drawn in is part of the layout: distance, angle, size)
        for belt in belts {
            for k in 0..<belt.count {
                let r = belt.inner + belt.width * random.next(), phase = angle(k, of: belt.count, clump: belt.clump, wave: belt.wave)
                rocks.append(Rock(track: Track(radius: r, angularSpeed: orbitRate(radius: r), phase: phase),
                                  radius: belt.size + belt.sizeSpread * random.next(), grade: belt.grade, cap: belt.ore, ore: belt.ore))
            }
        }
        // Trojans keep their planet's pace whatever their distance, so they stay 60° ahead of it and behind.
        for group in trojans {
            guard let planet = planet(group.planet) else { continue }
            for side in [1.0, -1.0] {
                for k in 0..<group.count {
                    let r = planet.orbitRadius - Trojans.spread + 2 * Trojans.spread * random.next()
                    let phase = planet.phase + side * (Double.pi / 3) + (Double(k) - Double(group.count - 1) / 2) * 0.055
                    let track = Track(radius: r, angularSpeed: orbitRate(radius: planet.orbitRadius), phase: phase)
                    rocks.append(Rock(track: track, radius: 3 + random.next(), grade: group.grade, cap: group.ore, ore: group.ore))
                }
            }
        }
        return rocks
    }
}
