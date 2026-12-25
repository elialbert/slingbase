import SlingCore

/// What a seed unfolds into.
public enum SeedKind: Equatable, Sendable, CaseIterable {
    /// Takes ore and recharges, far from home.
    case relay
    /// Pushes whatever threads it.
    case gate
}

/// What a launch flings.
public enum Load: Equatable, Sendable {
    case light, heavy, seed(SeedKind)
    /// Converts the first planet it touches. It unfolds into nothing.
    case builder

    var seedKind: SeedKind? { if case let .seed(kind) = self { kind } else { nil } }
}

/// A station is not an engine body. Its id is its slot, `0..<Cycler.stationSlots`;
/// the lowest free one is used again.
public struct StationID: Hashable, Sendable {
    public let slot: Int
}

/// One flag per station slot.
struct SlotSet: Equatable, Sendable {
    private(set) var bits: UInt8 = 0

    init(bits: UInt8 = 0) { self.bits = bits }

    subscript(id: StationID) -> Bool {
        get { bits & (1 << id.slot) != 0 }
        set { if newValue { bits |= 1 << id.slot } else { bits &= ~(1 << id.slot) } }
    }
}

/// A probe, a seed or the builder in flight. Its motion is the engine's, under the same id;
/// this is everything else about it.
public struct Probe: Equatable, Sendable {
    /// How a pass by one slinger is going.
    struct Pass: Equatable, Sendable {
        /// Distance a step ago while inside its zone; infinite outside.
        var distance = Double.infinity
        /// This pass has given its slingshot.
        var counted = false

        /// The probe is now `d` away. If it was at its nearest a step ago, how
        /// close that was (0 at the edge of the zone, 1 in the middle): once a pass.
        mutating func move(to d: Double, zone: Double) -> Double? {
            guard d < zone else {
                self = Pass()
                return nil
            }
            let nearest = distance
            distance = d
            guard d > nearest, !counted else { return nil }
            counted = true
            return 1 - nearest / zone
        }
    }

    /// One for each slinger there can be, in the planets' order. (In place, and
    /// not in an array: a copy of a game is made for every preview.)
    struct Passes: Equatable, Sendable {
        private var first = Pass(), second = Pass(), third = Pass(), fourth = Pass()
        static let count = CyclerSystem.mostPlanets - 1

        subscript(k: Int) -> Pass {
            get {
                switch k {
                case 0: first
                case 1: second
                case 2: third
                default: fourth
                }
            }
            set {
                switch k {
                case 0: first = newValue
                case 1: second = newValue
                case 2: third = newValue
                default: fourth = newValue
                }
            }
        }
    }

    public let id: BodyID
    /// Step it was launched at.
    public let born: Int
    public let heavy: Bool
    /// A seed in flight skims nothing and carries nothing, and can be unfolded.
    public internal(set) var seed: SeedKind?
    /// The builder skims and carries nothing either, and neither slingshots nor gates do anything to it.
    public let isBuilder: Bool
    /// Ore in its hold,
    public internal(set) var cargo = 0.0
    /// and what that is worth (ore × grade).
    public internal(set) var worth = 0.0
    /// Nudge Δv it has left, less what its committed nudges will use.
    public internal(set) var fuel: Double
    /// Deliveries in a row with no nudge between.
    public internal(set) var streak = 0
    /// Ore handed over during the pass it is in.
    var gave = 0.0
    /// Step its overdrive ends.
    public internal(set) var overdriveEnd = -1
    /// All it has ever handed over, as worth.
    public internal(set) var brought = 0.0
    /// Its passes by each planet that gives a slingshot (`CyclerSystem.slingers`).
    var passes = Passes()
    /// The gates it is inside now (a gate pushes once a pass).
    var insideGates = SlotSet()

    init(id: BodyID, born: Int, load: Load, config: CyclerConfig) {
        self.id = id
        self.born = born
        heavy = load == .heavy
        seed = load.seedKind
        isBuilder = load == .builder
        fuel = load.seedKind == nil && load != .builder ? config.probeTank : config.seedTank
    }

    /// Neither a seed nor the builder: it has a slot, skims, and brings what it skims home.
    public var isProbe: Bool { seed == nil && !isBuilder }

    public func isAttuned(_ c: CyclerConfig) -> Bool { streak >= c.attuneAfter }
    /// Most nudge Δv it holds.
    public func tank(_ c: CyclerConfig) -> Double { isProbe ? c.probeTank : c.seedTank }
    /// Most ore it holds.
    public func hold(_ c: CyclerConfig) -> Double { c.cargoCap * (heavy ? Cycler.heavyHold : 1) }
    /// How far it skims from.
    public func reach(_ c: CyclerConfig) -> Double {
        c.skimRadius * (heavy ? Cycler.heavyReach : 1) * (isAttuned(c) ? c.attuneReach : 1)
    }
    /// Does its hold take ore of this grade now? (A full one only trades up.) A seed takes none, nor does the builder.
    public func takes(grade: Double, _ c: CyclerConfig) -> Bool {
        isProbe && Hold(cargo: cargo, worth: worth, capacity: hold(c)).takes(grade: grade)
    }
    /// Thrust of its nudges, u/s².
    public var acceleration: Double { isBuilder ? Cycler.builderAccel : heavy ? Cycler.heavyAccel : Cycler.nudgeAccel }
}

/// Something unfolded from a seed. Not an engine body: it rides `orbit`.
public struct Station: Equatable, Sendable {
    public let id: StationID
    public let kind: SeedKind
    public let orbit: Orbit
    /// Step it was unfolded at.
    public let born: Int
    /// The planet's L4 or L5 it sits at, if it does.
    public let snap: LagrangePoint?
    /// A gate: which way it pushes, radians round from the way it is going itself.
    public internal(set) var turn = 0.0
    /// A relay: all it has ever sent home, as worth.
    public internal(set) var relayed = 0.0
}

/// Everything the rules know. Together with the `World` it is the whole game:
/// a value, so a copy is a snapshot.
public struct CyclerState: Equatable, Sendable {
    /// The comet last seen (-1: none yet) and the ore left in its head and motes.
    public struct CometState: Equatable, Sendable {
        public internal(set) var number = -1
        public internal(set) var ore: [Double] = []
    }

    /// A seed on its way back to Tide, there at step `until`.
    public struct ReturningSeed: Equatable, Sendable {
        public let kind: SeedKind
        public let until: Int
    }

    /// What Tide is taking in.
    public struct Flow: Equatable, Sendable {
        /// The second the newest bucket is for.
        var second = 0
        /// Worth by the second for the last minute (`buckets[second % 60]`).
        var buckets = Array(repeating: 0.0, count: Cycler.flowWindow)
        /// Their sum: worth a minute, now.
        public internal(set) var rate = 0.0
        /// The most a whole minute has ever held.
        public internal(set) var peak = 0.0
    }

    public let config: CyclerConfig
    /// Where it is played.
    public let system: CyclerSystem
    public internal(set) var rocks: [Rock]
    /// In launch order.
    public internal(set) var probes: [Probe] = []
    /// How many probes there can be.
    public internal(set) var slots: Int
    /// Steps at which lost probes' slots light again, ascending.
    public internal(set) var cooling: [Int] = []
    /// What the next probe or seed launched will be called.
    public internal(set) var nextID = BodyID(Cycler.firstProbe)
    /// Worth toward the next slot,
    public internal(set) var banked = 0.0
    /// what it takes,
    public internal(set) var goal: Double
    /// and all ever brought home.
    public internal(set) var total = 0.0
    /// How many of `Cycler.stages` have begun.
    public internal(set) var stage = 0
    public internal(set) var comet = CometState()
    /// What has been unfolded, in the order it was.
    public internal(set) var stations: [Station] = []
    public internal(set) var returningSeeds: [ReturningSeed] = []
    public internal(set) var flow = Flow()
    /// The planets converted, in the order they were, and how far their panels have grown.
    public internal(set) var rings = Rings()
    /// The step the builder is back at Tide, if it is on its way.
    public internal(set) var builderBack: Int?
    /// The step the last ring, home's, closed at: the game is finished. Nothing can be launched
    /// from then on, and all else here stays as it was then, but for what is still in flight.
    public internal(set) var finished: Int?

    public init(config: CyclerConfig = CyclerConfig(), system: CyclerSystem = .classic) {
        self.config = config
        self.system = system
        rocks = system.makeRocks()
        slots = config.startProbes
        goal = config.slotGoal
    }

    // MARK: Lookup

    func index(ofProbe id: BodyID) -> Int? { probes.firstIndex { $0.id == id } }
    public func probe(_ id: BodyID) -> Probe? { probes.first { $0.id == id } }
    public func station(_ id: StationID) -> Station? { stations.first { $0.id == id } }

    // MARK: What Tide has

    /// Probes Tide can launch now. Seeds have no slot, nor has the builder: they are their own.
    public var slotsReady: Int { slots - cooling.count - probes.count { $0.isProbe } }

    /// Seeds of a kind Tide has been given so far.
    public func seedsOwned(_ kind: SeedKind) -> Int { Cycler.seedStages(kind).count { stage >= $0 } }

    /// And how many of them are at Tide now: not in flight, not unfolded, not on their way back.
    public func seedsReady(_ kind: SeedKind) -> Int {
        seedsOwned(kind) - probes.count { $0.seed == kind } - stations.count { $0.kind == kind }
            - returningSeeds.count { $0.kind == kind }
    }

    /// Is there a planet left for the builder?
    public var hasPlanetToConvert: Bool { system.slingers.contains { rings[$0.id] == nil } }

    /// Is it time for home's own ring? When every other planet's is closed.
    var isHomeDue: Bool { rings.count == system.planets.count - 1 && rings.allSatisfy { $0.isClosed } }

    /// Is the builder at Tide now? From `builderStage` on there is one, as long as there is a planet left for it.
    public var isBuilderReady: Bool {
        stage >= Cycler.builderStage && builderBack == nil && !probes.contains { $0.isBuilder } && hasPlanetToConvert
    }

    /// Can the next launch be a heavy probe? From `heavyStage` on every fourth slot can.
    public var nextIsHeavy: Bool {
        stage >= Cycler.heavyStage && probes.count { $0.heavy } < slots / Cycler.heavyShare
    }

    /// Can Tide fling this now? Nothing, once the game is finished.
    public func canLaunch(_ load: Load) -> Bool {
        guard finished == nil else { return false }
        return switch load {
        case .light: slotsReady > 0
        case .heavy: slotsReady > 0 && nextIsHeavy
        case let .seed(kind): seedsReady(kind) > 0
        case .builder: isBuilderReady
        }
    }

    /// What a launch that doesn't say flings: a heavy probe when one is due, else a light one.
    public var defaultLoad: Load { nextIsHeavy ? .heavy : .light }

    /// Radius of Tide's aura: wider from stage 1.
    public var aura: Double { config.deliveryRadius * (stage >= 1 ? Cycler.auraGrow : 1) }

    /// Has the next stage been earned?
    var stageDue: Bool {
        guard config.stageScale > 0, stage < Cycler.stages.count else { return false }
        let next = Cycler.stages[stage]
        return total >= next.total * config.stageScale || next.flow.map { flow.peak >= $0 * config.stageScale } == true
    }
}
