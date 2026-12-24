import Foundation
import SlingCore

/// The constants of cycler (`CYCLER` in web/src/game/cycler.ts): the system
/// and everything about the rules that isn't in `CyclerConfig`.
public enum Cycler {
    // MARK: The system

    public static let star = BodyID(1)
    /// Home: probes leave from it and hand over what they skim.
    public static let tide = BodyID(2)
    public static let dune = BodyID(3)
    public static let atlas = BodyID(4)

    /// The pinned star's mass (G = 1) and collision radius.
    public static let starMass = 270_000.0
    public static let starRadius = 16.0

    /// A planet on a circular rail round the star.
    public struct Planet: Equatable, Sendable {
        public let id: BodyID
        public let name: String
        /// Radius of its track.
        public let orbitRadius: Double
        public let mass: Double
        /// Collision radius: its solid core, smaller than it is drawn.
        public let radius: Double
        /// How big it is drawn. Slingshot zones are measured in this.
        public let drawnRadius: Double
        /// Angle on its track at step 0.
        public let phase: Double
        /// sRGB, 0…255.
        public let color: SIMD3<UInt8>

        /// Its track. The star is pinned at the origin, so the track alone says where it is.
        public var rail: Rail {
            Rail(host: Cycler.star, radius: orbitRadius,
                 angularSpeed: Cycler.orbitRate(radius: orbitRadius), phase: phase)
        }
    }

    /// Light, and solid only at the core: planets at 2–5% of the star's mass
    /// undo any loop in a lap or two, and a heavy Tide pulls in a loop that
    /// comes home slowly. Tide is a net, not a well.
    public static let planets = [
        Planet(id: tide, name: "Tide", orbitRadius: 165, mass: 1, radius: 0.5, drawnRadius: 10, phase: -1.2, color: [92, 170, 255]),
        Planet(id: dune, name: "Dune", orbitRadius: 265, mass: 2000, radius: 5, drawnRadius: 9, phase: 0.6, color: [240, 176, 92]),
        Planet(id: atlas, name: "Atlas", orbitRadius: 390, mass: 6000, radius: 8, drawnRadius: 13, phase: 2.4, color: [132, 122, 235]),
    ]
    static let tideRail = planets[0].rail

    /// Angular speed (rad/s) of a circular orbit of `radius` round the star.
    public static func orbitRate(radius r: Double) -> Double { (starMass / (r * r * r)).squareRoot() }

    /// The engine's settings: its standard ones, without encounter events
    /// (a ship touches a planet and it's over; everything else is a flyby).
    public static let engine = Config(closeEncounterFactor: 0)

    /// The star and the planets on their rails at step 0, no ships.
    static func makeWorld(planets: [Planet] = planets) -> World {
        let bodies = [Body.massive(id: star, position: .zero, mass: starMass, radius: starRadius, pinned: true)]
            + planets.map { Body.massive(id: $0.id, mass: $0.mass, radius: $0.radius, rail: $0.rail) }
        do { return try World(config: engine, bodies: bodies) } catch {
            preconditionFailure("cycler's own system is invalid: \(error)")
        }
    }

    /// The radius that shows everything.
    public static let extent = 410.0
    /// Past this distance from the star a probe is gone.
    public static let lost = 410 * 1.4

    // MARK: Probes

    /// Probes and seeds in flight are numbered from this on, never reused.
    public static let firstProbe = 100
    /// Collision radius of a probe.
    public static let probeRadius = 0.5
    /// A probe starts this far from Tide's middle.
    public static let pad = 18.0
    /// No delivery at Tide this soon after launch, s.
    public static let launchGrace = 3.0
    /// A slot lights again this long after its probe is lost, s.
    public static let cooldown = 2.0
    /// How many steps ahead the app plans a launch or nudge, so that what flies is what was drawn.
    public static let lead = 12
    /// Steps between a preview's samples.
    public static let sampleEvery = 8
    /// Thrust of a nudge, u/s².
    public static let nudgeAccel = 60.0
    /// Of a heavy probe's nudge: slower to turn.
    public static let heavyAccel = 24.0
    /// How many times more a heavy probe holds.
    public static let heavyHold = 3.0
    /// How many times further it skims.
    public static let heavyReach = 1.5
    /// One slot in this many can fly a heavy probe, from `heavyStage` on.
    static let heavyShare = 4
    public static let heavyStage = 3

    // MARK: Slingshots

    /// A slingshot counts inside this many drawn planet radii.
    public static let slingZone = 5.5
    /// The planets that give one.
    static let slingers = [planets[1], planets[2]]
    /// The distance inside which `planet` gives a slingshot.
    public static func slingRadius(_ planet: Planet) -> Double { planet.drawnRadius * slingZone }

    // MARK: Stages

    /// What starts a stage: all Tide has ever banked, or (where there is a
    /// `flow`) the most it has ever taken in a minute, whichever comes first.
    public struct Stage: Equatable, Sendable {
        public let total: Double
        public let flow: Double?
    }

    /// 1: a wider aura; 2: a relay seed; 3: every fourth slot can fly a heavy
    /// probe; 4: a gate seed; 5: a second relay seed.
    public static let stages = [
        Stage(total: 120, flow: nil), Stage(total: 400, flow: nil), Stage(total: 900, flow: nil),
        Stage(total: 1800, flow: 700), Stage(total: 3200, flow: 1100),
    ]
    /// Tide has one more seed of the kind from each of these stages on.
    public static func seedStages(_ kind: SeedKind) -> [Int] {
        switch kind {
        case .relay: [2, 5]
        case .gate: [4]
        }
    }
    /// How many times wider Tide's aura is from stage 1.
    public static let auraGrow = 1.25
    /// The flow (worth a minute) that lights Tide all the way. For the app: no rule reads it.
    public static let flowFull = 1300.0
    /// Seconds in the window flow is measured over.
    static let flowWindow = 60

    // MARK: Seeds and stations

    /// A seed is back at Tide this long after it is lost or called home, s.
    public static let seedCooldown = 3.0
    /// And this long after its station is folded up, s.
    public static let reclaimCooldown = 8.0
    /// Most stations there can be at once.
    public static let stationSlots = 6
    /// A station's track has to stay this far from the star,
    public static let orbitNear = 70.0
    /// inside `lost` by this factor,
    public static let orbitFar = 0.93
    /// and no more stretched (eccentric) than this.
    public static let orbitMaxEccentricity = 0.8

    // MARK: Rocks

    /// A rock regrows after being left alone this long, s.
    public static let regenAfter = 60.0
    /// Rocks in the belt inside Tide's track.
    public static let innerRocks = 14
    /// The belt between Tide and Dune: its inner edge and its width.
    public static let belt = (inner: 205.0, width: 30.0)

    // MARK: Comets

    /// Dust motes of a comet, the head included.
    public static let cometMotes = 10
    /// How far apart they follow each other, s.
    public static let cometLag = 0.2
    /// Ore in the head,
    public static let cometHeadOre = 16.0
    /// and in each mote behind it.
    public static let cometMoteOre = 8.0
    /// How many times further than a rock's its dust reaches.
    public static let cometReach = 1.5
    /// Further than this from the head, nothing of a comet is in reach.
    static let cometTail = 320.0

    // MARK: Events

    /// Steps between one probe's skim and deliver events: a stream of sparks, not one a step.
    public static let eventEvery = 12
}
