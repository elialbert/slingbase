import Foundation
import SlingCore

/// Version 3 of the save format (0028): the endgame. A probe may be the builder, a launch asked
/// for may be of it, and there are the rings, when the builder is back, and when the game was finished.
///
/// **Never change what is in the JSON**, nor of the types of the older versions that it is made
/// of: see `SaveV1`. A version 2 game becomes one of these on its way in (`SaveV2.upgraded`), and one of
/// these a version 4 game (`upgraded`): that makes the live types, and no build writes this one any more.
///
/// Version 4 is made of all of these types but `Rules`. Those have their ways from and to the live types here.
struct SaveV3: SaveForm {
    static let version = 3

    typealias World = SaveV1.World
    typealias Settings = SaveV1.Settings
    typealias Rock = SaveV1.Rock
    typealias Pass = SaveV1.Pass
    typealias Station = SaveV1.Station
    typealias Seed = SaveV1.Seed
    typealias App = SaveV1.App
    typealias System = SaveV2.System

    struct Probe: Codable {
        var id, born: Int
        var heavy: Bool
        /// "relay" or "gate"; nil for a probe or the builder.
        var seed: String?
        var builder: Bool
        var cargo, worth, fuel: SaveBits
        var streak: Int
        var gave: SaveBits
        var overdriveEnd: Int
        var brought: SaveBits
        /// One for each planet but home, in the system's order.
        var passes: [Pass]
        /// Slots of the gates it is inside, ascending.
        var insideGates: [Int]
    }

    struct Ring: Codable {
        var planet, born: Int
        /// The length of it there is: 2π times its planet's track is a closed one.
        var built: SaveBits
    }

    struct Rules: Codable {
        var rocks: [Rock]
        var probes: [Probe]
        var slots: Int
        var cooling: [Int]
        var nextID: Int
        var banked, goal, total: SaveBits
        var stage: Int
        var cometNumber: Int
        var cometOre: [SaveBits]
        var stations: [Station]
        var returningSeeds: [Seed]
        var flowSecond: Int
        var flowBuckets: [SaveBits]
        var flowRate, flowPeak: SaveBits
        /// In the order they were begun; home's last.
        var rings: [Ring]
        /// The step it is back at Tide; nil: it isn't on its way.
        var builderBack: Int?
        /// The step home's ring closed at; nil: it hasn't.
        var finished: Int?
    }

    /// As version 1's (which says what goes with what), and a launch's `load` may be "builder".
    struct Action: Codable {
        var step: Int
        var what: String
        var direction: SaveV1.Vec?
        var dv: SaveBits?
        var load: String?
        var probe: Int?
        var deltaV: SaveV1.Vec?
        var startStep: Int?
        var station: Int?
        var turn: SaveBits?
    }

    var system: System
    var world: World
    var config: Settings
    var rules: Rules
    var asked: [Action]
    var app: App
}

extension SaveV3.Action {
    /// The same, as version 1 says it.
    init(_ a: SaveV1.Action) {
        self.init(step: a.step, what: a.what, direction: a.direction, dv: a.dv, load: a.load, probe: a.probe, deltaV: a.deltaV,
                  startStep: a.startStep, station: a.station, turn: a.turn)
    }

    init(_ entry: CyclerSession.LogEntry) { self.init(SaveV1.Action(entry)) }

    func live() throws(CyclerSaveError) -> CyclerSession.LogEntry {
        let isBuilder = what == "launch" && load == "builder"
        // (version 1 knows no builder: the launch is read as one that doesn't say, and then it is said)
        let entry = try SaveV1.Action(step: step, what: what, direction: direction, dv: dv, load: isBuilder ? nil : load, probe: probe, deltaV: deltaV,
                                      startStep: startStep, station: station, turn: turn).live()
        guard isBuilder, case var .launch(launch) = entry.action else { return entry }
        launch.load = .builder
        return .init(step: entry.step, action: .launch(launch))
    }
}

// MARK: - To version 4

extension SaveV3 {
    /// The stage of version 4's ladder at which Tide has all it had at each stage of this one's, from
    /// none on: a wider aura, a relay seed, heavy probes, a gate seed, a second relay seed, the builder.
    /// Two more gate seeds came between those (0033), at less than what the next took: so a game past one has earned it.
    static let stages = [0, 1, 2, 4, 5, 6, 8]

    /// The same game on the longer ladder. A gate seed that it stands before the stage of, and has the
    /// total or the flow for, comes as any stage does: with its next step.
    func upgraded() throws(CyclerSaveError) -> SaveV4 {
        let r = rules
        try Sound.check(Self.stages.indices.contains(r.stage), "stage \(r.stage)")
        return SaveV4(system: system, world: world, config: config,
                      rules: .init(rocks: r.rocks, probes: r.probes, slots: r.slots, cooling: r.cooling, nextID: r.nextID, banked: r.banked, goal: r.goal,
                                   total: r.total, stage: Self.stages[r.stage], cometNumber: r.cometNumber, cometOre: r.cometOre, stations: r.stations,
                                   returningSeeds: r.returningSeeds, flowSecond: r.flowSecond, flowBuckets: r.flowBuckets, flowRate: r.flowRate, flowPeak: r.flowPeak,
                                   rings: r.rings, builderBack: r.builderBack, finished: r.finished),
                      asked: asked, app: app)
    }
}

// MARK: - From and to the live types
// (what is refused, and why no more than that: see `Sound`)

extension SaveV3.Probe {
    init(_ p: Probe, in system: CyclerSystem) {
        self.init(id: p.id.rawValue, born: p.born, heavy: p.heavy, seed: p.seed?.saved, builder: p.isBuilder,
                  cargo: SaveBits(p.cargo), worth: SaveBits(p.worth), fuel: SaveBits(p.fuel), streak: p.streak, gave: SaveBits(p.gave),
                  overdriveEnd: p.overdriveEnd, brought: SaveBits(p.brought),
                  passes: system.slingers.indices.map { .init(p.passes[$0 - 1]) },
                  insideGates: (0..<8).filter { p.insideGates.bits & (1 << $0) != 0 })
    }

    func live(config: CyclerConfig, system: CyclerSystem) throws(CyclerSaveError) -> Probe {
        func n(_ value: SaveBits, _ what: String) throws(CyclerSaveError) -> Double { try Sound.real(value, "\(what) of probe \(id)") }
        let kind = try Sound.seed(ifAny: seed)
        try Sound.check((heavy ? 1 : 0) + (kind == nil ? 0 : 1) + (builder ? 1 : 0) <= 1, "probe \(id) of two kinds")
        var p = Probe(id: BodyID(id), born: try Sound.whole(born, "launched at"), load: kind.map { .seed($0) } ?? (builder ? .builder : heavy ? .heavy : .light), config: config)
        p.cargo = try Sound.real(cargo, "cargo of probe \(id)", in: 0...1e9)
        p.worth = try n(worth, "worth")
        p.fuel = try Sound.real(fuel, "fuel of probe \(id)", in: 0...1e9)
        p.streak = try Sound.whole(streak, "streak", from: 0)
        p.gave = try n(gave, "what was given")
        p.overdriveEnd = try Sound.whole(overdriveEnd, "overdrive until")
        p.brought = try n(brought, "what was brought")
        try Sound.check(passes.count == system.slingers.count, "\(passes.count) passes of probe \(id)")
        for (k, pass) in passes.enumerated() { p.passes[k] = try pass.live() }
        for slot in insideGates { p.insideGates[try Sound.slot(slot)] = true }
        return p
    }
}
