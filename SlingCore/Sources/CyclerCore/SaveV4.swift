import Foundation
import SlingCore

/// Version 4 of the save format (0033): the ladder of stages has eight, with two more gate seeds on
/// it, and `Rules.stage` counts those. Nothing else is other than in version 3, whose `Rules` this
/// one's is again, so that a stage of the one is never taken for a stage of the other.
///
/// **Never change what is in the JSON**, nor of the types of the older versions that it is made
/// of: see `SaveV1`. A version 3 game becomes one of these on its way in (`SaveV3.upgraded`).
struct SaveV4: SaveForm {
    static let version = 4

    typealias World = SaveV1.World
    typealias Settings = SaveV1.Settings
    typealias Rock = SaveV1.Rock
    typealias Station = SaveV1.Station
    typealias Seed = SaveV1.Seed
    typealias App = SaveV1.App
    typealias System = SaveV2.System
    typealias Probe = SaveV3.Probe
    typealias Ring = SaveV3.Ring
    typealias Action = SaveV3.Action

    struct Rules: Codable {
        var rocks: [Rock]
        var probes: [Probe]
        var slots: Int
        var cooling: [Int]
        var nextID: Int
        var banked, goal, total: SaveBits
        /// How many of the eight have begun.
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

    var system: System
    var world: World
    var config: Settings
    var rules: Rules
    var asked: [Action]
    var app: App
}

// MARK: - From the live types

extension SaveV4 {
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

private extension SaveV4.Rules {
    init(_ s: CyclerState) {
        rocks = s.rocks.map(SaveV1.Rock.init)
        probes = s.probes.map { .init($0, in: s.system) }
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

extension SaveV4 {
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

private extension SaveV4.Rules {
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

private extension SaveV4.Rules {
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
