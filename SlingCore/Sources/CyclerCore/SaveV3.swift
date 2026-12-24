import Foundation
import SlingCore

/// Version 3 of the save format (0028): the endgame. A probe may be the builder, a launch asked
/// for may be of it, and there are the rings, when the builder is back, and when the game was finished.
///
/// **Never change what is in the JSON**, nor of the types of the older versions that it is made
/// of: see `SaveV1`. A version 2 game becomes one of these on its way in (`SaveV2.upgraded`).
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

// MARK: - From the live types

extension SaveV3 {
    init(_ save: CyclerSave) {
        let session = save.session, s = session.state
        system = System(s.system)
        world = World(session.world)
        config = Settings(s.config)
        rules = Rules(s)
        asked = session.pending.map(Action.init)
        let table = save.table
        app = App(home: table.home.map(SaveV1.View.init), followed: table.followed.map(SaveV1.View.init),
                  chosenSeed: table.chosen?.saved, prefersLight: table.prefersLight)
    }
}

private extension SaveV3.Rules {
    init(_ s: CyclerState) {
        rocks = s.rocks.map(SaveV1.Rock.init)
        probes = s.probes.map { p in
            .init(id: p.id.rawValue, born: p.born, heavy: p.heavy, seed: p.seed?.saved, builder: p.isBuilder,
                  cargo: SaveBits(p.cargo), worth: SaveBits(p.worth), fuel: SaveBits(p.fuel), streak: p.streak, gave: SaveBits(p.gave),
                  overdriveEnd: p.overdriveEnd, brought: SaveBits(p.brought),
                  passes: s.system.slingers.indices.map { .init(p.passes[$0 - 1]) },
                  insideGates: (0..<8).filter { p.insideGates.bits & (1 << $0) != 0 })
        }
        slots = s.slots
        cooling = s.cooling
        nextID = s.nextID.rawValue
        (banked, goal, total) = (SaveBits(s.banked), SaveBits(s.goal), SaveBits(s.total))
        stage = s.stage
        cometNumber = s.comet.number
        cometOre = s.comet.ore.map(SaveBits.init)
        stations = s.stations.map(SaveV1.Station.init)
        returningSeeds = s.returningSeeds.map { .init(kind: $0.kind.saved, until: $0.until) }
        flowSecond = s.flow.second
        flowBuckets = s.flow.buckets.map(SaveBits.init)
        (flowRate, flowPeak) = (SaveBits(s.flow.rate), SaveBits(s.flow.peak))
        rings = s.rings.map { .init(planet: $0.planet.rawValue, born: $0.born, built: SaveBits($0.built)) }
        (builderBack, finished) = (s.builderBack, s.finished)
    }
}

// MARK: - To the live types
// (what is refused, and why no more than that: see `Sound`)

extension SaveV3 {
    func save() throws(CyclerSaveError) -> CyclerSave {
        let system = try self.system.live(), world = try self.world.live(in: system), state = try rules.live(config: config.live(), system: system)
        // The rules look a probe's body up, and a body's probe: they come and go together.
        let ships = world.bodies.filter(\.isShip).map(\.id.rawValue), probes = state.probes.map(\.id.rawValue)
        try Sound.check(ships.sorted() == probes.sorted() && Set(probes).count == probes.count, "probes \(probes) and ships \(ships)")
        try Sound.check(state.flow.second <= world.step, "flow at second \(state.flow.second)")
        try Sound.check(state.finished ?? 0 <= world.step, "finished at \(state.finished ?? 0)")
        var log: [CyclerSession.LogEntry] = []
        // (each is a pull or a tap within the last fraction of a second)
        try Sound.few(asked, "things asked for", atMost: 4096)
        for action in asked {
            let entry = try action.live()
            try Sound.check(entry.step >= log.last?.step ?? world.step, "something asked for out of order")
            log.append(entry)
        }
        func view(_ v: SaveV1.View?) -> CyclerSave.View? {
            guard let v else { return nil }
            let view = CyclerSave.View(frame: BodyID(v.frame), center: Vec2(v.center.x.value, v.center.y.value), scale: v.scale.value)
            // (a bad view is no reason to lose the game)
            return view.isSound ? view : nil
        }
        return CyclerSave(session: CyclerSession(world: world, state: state, log: log),
                          table: .init(home: view(app.home), followed: view(app.followed), chosen: try Sound.seed(ifAny: app.chosenSeed),
                                       prefersLight: app.prefersLight))
    }
}

private extension SaveV3.Rules {
    func live(config: CyclerConfig, system: CyclerSystem) throws(CyclerSaveError) -> CyclerState {
        func n(_ value: SaveBits, _ what: String) throws(CyclerSaveError) -> Double { try Sound.real(value, what) }
        var s = CyclerState(config: config, system: system)

        // (the app draws each of these stones)
        try Sound.check(rocks.count == s.rocks.count, "\(rocks.count) rocks")
        s.rocks = []
        for r in rocks { s.rocks.append(try r.live()) }

        for p in probes { s.probes.append(try p.live(config: config, system: system)) }
        try Sound.check((0...100).contains(slots), "\(slots) slots")
        s.slots = slots
        try Sound.few(cooling, "slots cooling", atMost: 1000)
        for step in cooling { s.cooling.append(try Sound.whole(step, "a slot cooling until")) }
        s.nextID = BodyID(try Sound.whole(nextID, "next probe", from: Cycler.firstProbe))
        try Sound.check(probes.allSatisfy { $0.id < nextID }, "next probe \(nextID)")

        s.banked = try n(banked, "banked")
        s.goal = try n(goal, "goal")
        // (what is banked is paid out a goal at a time)
        try Sound.check(s.goal == 0 || s.goal >= 1e-6, "goal \(s.goal)")
        s.total = try n(total, "total")
        try Sound.check((0...Cycler.stages.count).contains(stage), "stage \(stage)")
        s.stage = stage

        try Sound.check(cometNumber < 0 ? cometOre.isEmpty : cometOre.count == Cycler.cometMotes, "\(cometOre.count) motes")
        var ore: [Double] = []
        for mote in cometOre { ore.append(try Sound.real(mote, "a mote's ore", in: 0...1e6)) }
        s.comet = .init(number: try Sound.whole(cometNumber, "comet", from: -1), ore: ore)

        for t in stations { s.stations.append(try t.live()) }
        try Sound.check(Set(stations.map(\.slot)).count == stations.count, "two stations in one slot")
        try Sound.few(returningSeeds, "seeds on their way back", atMost: 1000)
        for seed in returningSeeds {
            s.returningSeeds.append(.init(kind: try Sound.seed(seed.kind), until: try Sound.whole(seed.until, "a seed back at")))
        }

        try Sound.check(flowBuckets.count == Cycler.flowWindow, "\(flowBuckets.count) seconds of flow")
        var buckets: [Double] = []
        for bucket in flowBuckets { buckets.append(try n(bucket, "a second of flow")) }
        s.flow = .init(second: try Sound.whole(flowSecond, "flow at second", from: 0), buckets: buckets, rate: try n(flowRate, "flow"), peak: try n(flowPeak, "peak flow"))
        try endgame(&s)
        return s
    }
}

private extension SaveV3.Rules {
    /// The rings go by what the rules make of them and nothing puts right: each planet has one at
    /// most; home's is there when all the others are closed, and not before; and when it is closed the game is finished.
    func endgame(_ s: inout CyclerState) throws(CyclerSaveError) {
        try Sound.few(rings, "rings", atMost: Rings.most)
        for r in rings {
            guard let planet = s.system.planet(BodyID(r.planet)), s.rings[planet.id] == nil else { throw .invalid("a ring of \(r.planet)") }
            try Sound.check(planet.id != s.system.home.id || s.isHomeDue, "home's ring before its time")
            var ring = Ring(planet, born: try Sound.whole(r.born, "a ring begun at"))
            ring.built = try Sound.real(r.built, "a ring of \(r.planet)", in: 0...ring.length)
            s.rings.append(ring)
        }
        try Sound.check(!s.isHomeDue, "no ring at home")
        s.finished = try finished.map { step throws(CyclerSaveError) in try Sound.whole(step, "finished at", from: 0) }
        try Sound.check((s.rings[s.system.home.id]?.isClosed ?? false) == (s.finished != nil), "finished at \(finished ?? -1)")
        s.builderBack = try builderBack.map { step throws(CyclerSaveError) in try Sound.whole(step, "the builder back at") }
        // There is one, for as long as there is a planet left for it.
        let builders = s.probes.count { $0.isBuilder } + (s.builderBack == nil ? 0 : 1)
        // It comes with its stage, and rings by it: no stage is ever undone.
        try Sound.check(s.stage >= Cycler.builderStage || (builders == 0 && s.rings.isEmpty), "\(builders) builders and \(s.rings.count) rings at stage \(s.stage)")
        try Sound.check(builders <= (s.hasPlanetToConvert ? 1 : 0), "\(builders) builders")
    }
}

private extension SaveV3.Probe {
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
