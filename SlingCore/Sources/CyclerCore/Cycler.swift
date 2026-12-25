import Foundation
import SlingCore

/// The constants of cycler (`CYCLER` in web/src/game/cycler.ts): everything
/// about the rules that isn't in `CyclerConfig` and is the same in every system
/// (what isn't is in `CyclerSystem`).
public enum Cycler {
    // MARK: The system

    public static let star = BodyID(1)
    /// Home, in every system: probes leave from it and hand over what they skim.
    public static let tide = BodyID(2)

    /// The engine's settings: its standard ones, without encounter events
    /// (a ship touches a planet and it's over; everything else is a flyby).
    public static let engine = Config(closeEncounterFactor: 0)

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
    public static let heavyStage = 4

    // MARK: Slingshots

    /// A slingshot counts inside this many drawn planet radii.
    public static let slingZone = 5.5

    // MARK: Stages

    /// What starts a stage: all Tide has ever banked, or (where there is a
    /// `flow`) the most it has ever taken in a minute, whichever comes first.
    public struct Stage: Equatable, Sendable {
        public let total: Double
        public let flow: Double?
    }

    /// 1: a wider aura; 2: a relay seed; 3: a gate seed; 4: every fourth slot can fly a heavy
    /// probe; 5: a second gate seed; 6: a second relay seed; 7: a third gate seed; 8: the builder.
    /// (The web has neither 3, 7 nor 8.) A saved game holds its stage as a number of these: if they
    /// move, that takes a new version of the save format (`SaveV3.upgraded`).
    public static let stages = [
        Stage(total: 120, flow: nil), Stage(total: 400, flow: nil), Stage(total: 650, flow: nil), Stage(total: 900, flow: nil),
        Stage(total: 1800, flow: 700), Stage(total: 3200, flow: 1100), Stage(total: 4000, flow: 1250), Stage(total: 5000, flow: 1400),
    ]
    /// Tide has one more seed of the kind from each of these stages on.
    public static func seedStages(_ kind: SeedKind) -> [Int] {
        switch kind {
        case .relay: [2, 6]
        case .gate: [3, 5, 7]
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

    // MARK: The endgame

    /// From this stage on Tide has a builder: a ship the size of a planet. The first planet it
    /// touches is converted, and becomes the hub of a panel that ore grows into a ring.
    public static let builderStage = 8
    /// How big it is: it touches a planet this far, and the planet's drawn radius, from its middle.
    /// (To crash it is as small as a probe, `probeRadius`: what it can crash into is all cores.)
    public static let builderRadius = 10.0
    /// Thrust of its nudges, u/s²: slow, it is the size of a planet.
    public static let builderAccel = 12.0
    /// It is back at Tide this long after it is lost, called home or has converted a planet, s.
    public static let builderCooldown = 10.0
    /// A panel begins as this much of its track, with the planet in the middle.
    public static let firstArc = 40.0
    /// Worth handed over that all the rings of a system take together, whatever its size: so the
    /// endgame is about as long with four other planets as with two (`CyclerSystem.ringCost`).
    /// In classic, 10 to 15 minutes from then for a practised player (`EndgameBot`).
    public static let ringsWorth = 13_000.0
    /// A panel takes ore, and recharges, this far to either side of its track.
    public static let panelReach = 12.0

    // MARK: Rocks

    /// A rock regrows after being left alone this long, s.
    public static let regenAfter = 60.0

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
