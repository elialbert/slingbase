import Foundation
import SlingCore

/// Version 2 of the save format (0027): the system the game is played in is in
/// it, and a probe has a pass for each planet of that.
///
/// **Never change what is in the JSON**, nor of the types of version 1 that it
/// is made of: see `SaveV1`. A version 1 game becomes one of these on its way
/// in (`SaveV1.upgraded`).
struct SaveV2: SaveForm {
    static let version = 2

    typealias World = SaveV1.World
    typealias Settings = SaveV1.Settings
    typealias Rock = SaveV1.Rock
    typealias Pass = SaveV1.Pass
    typealias Station = SaveV1.Station
    typealias Seed = SaveV1.Seed
    typealias Action = SaveV1.Action
    typealias App = SaveV1.App

    struct Planet: Codable {
        var id: Int
        var name: String
        var mass, radius, drawnRadius: SaveBits
        /// Red, green and blue, 0...255.
        var color: [Int]
        var bands, ring: Bool
        /// Of its rail, round the star.
        var trackRadius, angularSpeed, phase: SaveBits
    }

    struct Belt: Codable {
        var inner, width: SaveBits
        var count: Int
        var grade, ore, clump, wave, size, sizeSpread: SaveBits
    }

    struct Trojans: Codable {
        var planet, count: Int
        var grade, ore: SaveBits
    }

    /// The whole of it, and not only its seed: a later build may make another system of that.
    struct System: Codable {
        /// Sixteen hex digits; nil: the classic one.
        var seed: String?
        var starMass, starRadius: SaveBits
        /// Home first.
        var planets: [Planet]
        var belts: [Belt]
        var trojans: [Trojans]
        var rockSeed: Int
        var cometSeed: Int
        var cometNearest, cometSpread, extent, across: SaveBits
    }

    struct Probe: Codable {
        var id, born: Int
        var heavy: Bool
        /// "relay" or "gate"; nil for a probe.
        var seed: String?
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
    }

    var system: System
    var world: World
    var config: Settings
    var rules: Rules
    var asked: [Action]
    var app: App
}

// MARK: - From the live types

extension SaveV2 {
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

extension SaveV2.System {
    init(_ s: CyclerSystem) {
        seed = s.seed.map(SaveBits.hex)
        (starMass, starRadius) = (SaveBits(s.starMass), SaveBits(s.starRadius))
        planets = s.planets.map { p in
            .init(id: p.id.rawValue, name: p.name, mass: SaveBits(p.mass), radius: SaveBits(p.radius), drawnRadius: SaveBits(p.drawnRadius),
                  color: [Int(p.color.x), Int(p.color.y), Int(p.color.z)], bands: p.hasBands, ring: p.hasRing,
                  trackRadius: SaveBits(p.rail.radius), angularSpeed: SaveBits(p.rail.angularSpeed), phase: SaveBits(p.rail.phase))
        }
        belts = s.belts.map { b in
            .init(inner: SaveBits(b.inner), width: SaveBits(b.width), count: b.count, grade: SaveBits(b.grade), ore: SaveBits(b.ore),
                  clump: SaveBits(b.clump), wave: SaveBits(b.wave), size: SaveBits(b.size), sizeSpread: SaveBits(b.sizeSpread))
        }
        trojans = s.trojans.map { .init(planet: $0.planet.rawValue, count: $0.count, grade: SaveBits($0.grade), ore: SaveBits($0.ore)) }
        (rockSeed, cometSeed) = (s.rockSeed, s.comets.seed)
        (cometNearest, cometSpread) = (SaveBits(s.comets.nearest), SaveBits(s.comets.spread))
        (extent, across) = (SaveBits(s.extent), SaveBits(s.across))
    }
}

private extension SaveV2.Rules {
    init(_ s: CyclerState) {
        rocks = s.rocks.map(SaveV1.Rock.init)
        probes = s.probes.map { p in
            .init(id: p.id.rawValue, born: p.born, heavy: p.heavy, seed: p.seed?.saved,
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
    }
}

// MARK: - To the live types
// (what is refused, and why no more than that: see `Sound`)

extension SaveV2 {
    func save() throws(CyclerSaveError) -> CyclerSave {
        let system = try self.system.live(), world = try self.world.live(in: system), state = try rules.live(config: config.live(), system: system)
        // The rules look a probe's body up, and a body's probe: they come and go together.
        let ships = world.bodies.filter(\.isShip).map(\.id.rawValue), probes = state.probes.map(\.id.rawValue)
        try Sound.check(ships.sorted() == probes.sorted() && Set(probes).count == probes.count, "probes \(probes) and ships \(ships)")
        try Sound.check(state.flow.second <= world.step, "flow at second \(state.flow.second)")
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

private extension SaveV2.System {
    func live() throws(CyclerSaveError) -> CyclerSystem {
        // (The picture has a texture for each planet and belt, and the bigger ones reach the edge.)
        let length = 1.0...1e4
        var worlds: [CyclerSystem.Planet] = []
        try Sound.check((2...CyclerSystem.mostPlanets).contains(planets.count), "\(planets.count) planets")
        for p in planets {
            // (home is home, and the rest are told from it, from each other and from a probe)
            try Sound.check(p.id == Cycler.tide.rawValue + worlds.count, "planet \(p.id)")
            try Sound.check(p.color.count == 3 && p.color.allSatisfy((0...255).contains), "colour of \(p.id)")
            try Sound.check(p.name.count <= 100, "a name of \(p.name.count) letters")
            worlds.append(.init(
                id: BodyID(p.id), name: p.name, mass: try Sound.real(p.mass, "mass of \(p.id)", in: 0...1e9),
                radius: try Sound.real(p.radius, "radius of \(p.id)", in: 0...1e3), drawnRadius: try Sound.real(p.drawnRadius, "size of \(p.id)", in: 0.1...1e3),
                color: SIMD3(UInt8(p.color[0]), UInt8(p.color[1]), UInt8(p.color[2])), hasBands: p.bands, hasRing: p.ring,
                rail: Rail(host: Cycler.star, radius: try Sound.real(p.trackRadius, "track of \(p.id)", in: length),
                           angularSpeed: try Sound.real(p.angularSpeed, "pace of \(p.id)", within: 1e3), phase: try Sound.real(p.phase, "phase of \(p.id)", within: 1e9))))
        }
        try Sound.few(belts, "belts", atMost: 10)
        try Sound.few(trojans, "groups of trojans", atMost: 10)
        var bands: [CyclerSystem.Belt] = [], groups: [CyclerSystem.Trojans] = []
        for b in belts {
            try Sound.check((0...1000).contains(b.count), "\(b.count) rocks in a belt")
            bands.append(.init(inner: try Sound.real(b.inner, "a belt's edge", in: length), width: try Sound.real(b.width, "a belt's width", in: 0...1e4),
                               count: b.count, grade: try Sound.real(b.grade, "a belt's grade", in: 0...1e3), ore: try Sound.real(b.ore, "a belt's ore", in: 1e-3...1e6),
                               clump: try Sound.real(b.clump, "a belt's clumps", within: 1e3), wave: try Sound.real(b.wave, "a belt's waves", within: 1e3),
                               size: try Sound.real(b.size, "a belt's stones", in: 0...100), sizeSpread: try Sound.real(b.sizeSpread, "a belt's stones", in: 0...100)))
        }
        for t in trojans {
            try Sound.check((0...1000).contains(t.count), "\(t.count) trojans")
            groups.append(.init(planet: BodyID(t.planet), count: t.count, grade: try Sound.real(t.grade, "a trojan's grade", in: 0...1e3),
                                ore: try Sound.real(t.ore, "a trojan's ore", in: 1e-3...1e6)))
        }
        var number: UInt64?
        if let seed {
            guard seed.utf8.count == 16, let bits = UInt64(seed, radix: 16) else { throw .invalid("seed \(seed)") }
            number = bits
        }
        return CyclerSystem(
            seed: number, starMass: try Sound.real(starMass, "the star's mass", in: 1...1e9), starRadius: try Sound.real(starRadius, "the star's radius", in: 0.1...1e3),
            planets: worlds, belts: bands, trojans: groups, rockSeed: rockSeed,
            comets: .init(seed: cometSeed, nearest: try Sound.real(cometNearest, "comets", in: length), spread: try Sound.real(cometSpread, "comets", in: 0...1e4)),
            extent: try Sound.real(extent, "the edge", in: 10...1e4), across: try Sound.real(across, "the opening view", in: 10...1e4))
    }
}

private extension SaveV2.Rules {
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
        return s
    }
}

private extension SaveV2.Probe {
    func live(config: CyclerConfig, system: CyclerSystem) throws(CyclerSaveError) -> Probe {
        func n(_ value: SaveBits, _ what: String) throws(CyclerSaveError) -> Double { try Sound.real(value, "\(what) of probe \(id)") }
        let kind = try Sound.seed(ifAny: seed)
        try Sound.check(!heavy || kind == nil, "a heavy seed")
        var p = Probe(id: BodyID(id), born: try Sound.whole(born, "launched at"), load: kind.map { .seed($0) } ?? (heavy ? .heavy : .light), config: config)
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

