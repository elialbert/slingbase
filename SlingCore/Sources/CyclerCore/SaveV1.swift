import Foundation
import SlingCore

/// Version 1 of the save format (0026).
///
/// **Never change what is in the JSON**: not a name, not a type, not a field
/// more or less. Files in this form are on phones. The structs below are the
/// form; they are written out in full, apart from the live types, so that a
/// change of those can't change it. When the live types change, what changes
/// here is only `save()`, which makes them from this; and once there is a
/// version 2, `init(_:)` can go, but reading stays.
///
/// A version 1 game is one in the classic system: the star and the three
/// planets of `Cycler.planets`. There is no seed or system section, because
/// there was nothing to say; a later version that has one takes a game
/// without it to be classic.
struct SaveV1: Codable {
    struct Vec: Codable {
        var x, y: SaveBits
        init(_ v: Vec2) { (x, y) = (SaveBits(v.x), SaveBits(v.y)) }
    }

    struct Engine: Codable {
        var gravitationalConstant, dt, softening, closeEncounterFactor, minimumForceDistance: SaveBits
    }

    struct Rail: Codable {
        var host: Int
        var radius, angularSpeed, phase: SaveBits
    }

    /// The star (pinned), or a planet: it is where its rail says at the world's step.
    struct Massive: Codable {
        var id: Int
        var mass, radius: SaveBits
        var pinned: Bool
        /// Nil for a body on a rail.
        var position, velocity: Vec?
        var rail: Rail?
    }

    struct Ship: Codable {
        var id: Int
        var position, velocity: Vec
        var radius: SaveBits
    }

    struct Push: Codable {
        var ship: Int
        var deltaV: Vec
        var atStep: Int
        /// Nil: all at once.
        var acceleration: SaveBits?
    }

    struct World: Codable {
        var step: Int
        var engine: Engine
        var massive: [Massive]
        var ships: [Ship]
        /// Still to come, in the order they will be done,
        var pending: [Push]
        /// and burns under way, in the order they began.
        var burning: [Push]
    }

    struct Settings: Codable {
        var skimRadius, skimRate, skimPace, cargoCap: SaveBits
        var deliveryRadius, beamRate, rechargeRate: SaveBits
        var probeTank, maxLaunchDv, maxNudgeDv, aimTimeScale, nudgeTimeScale, previewSec, speed: SaveBits
        var slingshotDrag: Bool
        var startProbes, maxProbes: Int
        var slotGoal, slotGrow, slingshotCharge: SaveBits
        /// "slow-regen" or "finite".
        var renewal: String
        var regenRate, overdriveSec, overdriveBoost: SaveBits
        var comets: Bool
        var cometEvery, cometFirst: SaveBits
        var attuneAfter: Int
        var attuneReach, gentleNudge, stageScale: SaveBits
        var seedTank, relayRadius, gateRadius, gateDv, snapRadius: SaveBits
    }

    struct Rock: Codable {
        var trackRadius, angularSpeed, phase, radius, grade, cap, ore: SaveBits
        var touched: Int
    }

    struct Pass: Codable {
        /// Infinite outside the planet's zone.
        var distance: SaveBits
        var counted: Bool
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
        var dunePass, atlasPass: Pass
        /// Slots of the gates it is inside, ascending.
        var insideGates: [Int]
    }

    struct Orbit: Codable {
        var semiMajorAxis, eccentricity, periapsisAngle, meanMotion, meanAnomalyAtStart: SaveBits
    }

    struct Snap: Codable {
        var planet: Int
        var ahead: Bool
    }

    struct Station: Codable {
        var slot: Int
        /// "relay" or "gate".
        var kind: String
        var orbit: Orbit
        var born: Int
        var snap: Snap?
        var turn, relayed: SaveBits
    }

    struct Seed: Codable {
        var kind: String
        var until: Int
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

    /// Something the player asked for that isn't done yet. Which fields there are goes by `what`.
    struct Action: Codable {
        var step: Int
        /// "launch": `direction`, `dv`, `load` (nil: whatever is due). "nudge":
        /// `probe`, `deltaV`, `startStep`. "retire", "deploy": `probe`.
        /// "reclaim": `station`. "aim-gate": `station`, `turn`.
        var what: String
        var direction: Vec?
        var dv: SaveBits?
        /// "light", "heavy", "relay" or "gate" (a seed).
        var load: String?
        var probe: Int?
        var deltaV: Vec?
        var startStep: Int?
        var station: Int?
        var turn: SaveBits?
    }

    struct View: Codable {
        var frame: Int
        var center: Vec
        var scale: SaveBits
    }

    struct App: Codable {
        var home, followed: View?
        var chosenSeed: String?
        var prefersLight: Bool
    }

    var world: World
    var config: Settings
    var rules: Rules
    var asked: [Action]
    var app: App

    // MARK: JSON

    func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    static func read(_ body: Data) throws(CyclerSaveError) -> SaveV1 {
        do {
            let form = try JSONDecoder().decode(SaveV1.self, from: body)
            // Is all of it there again? Compared as values, not as text, which is the library's affair.
            let was = try JSONSerialization.jsonObject(with: body) as? NSDictionary
            let now = try JSONSerialization.jsonObject(with: form.json()) as? NSDictionary
            guard let was, was == now else { throw CyclerSaveError.invalid("there is something in it that version 1 doesn't have") }
            return form
        } catch let error as CyclerSaveError {
            throw error
        } catch {
            throw .invalid("\(error)")
        }
    }
}

// MARK: - From the live types

private extension SeedKind {
    var saved: String {
        switch self {
        case .relay: "relay"
        case .gate: "gate"
        }
    }
}

private extension Load {
    var saved: String {
        switch self {
        case .light: "light"
        case .heavy: "heavy"
        case let .seed(kind): kind.saved
        }
    }
}

extension SaveV1 {
    init(_ save: CyclerSave) {
        let session = save.session, w = session.world, s = session.state
        world = World(w)
        config = Settings(s.config)
        rules = Rules(s)
        asked = session.pending.map(Action.init)
        let table = save.table
        app = App(home: table.home.map(View.init), followed: table.followed.map(View.init),
                  chosenSeed: table.chosen?.saved, prefersLight: table.prefersLight)
    }
}

private extension SaveV1.World {
    init(_ w: SlingCore.World) {
        step = w.step
        let c = w.config
        engine = .init(gravitationalConstant: SaveBits(c.gravitationalConstant), dt: SaveBits(c.dt), softening: SaveBits(c.softening),
                       closeEncounterFactor: SaveBits(c.closeEncounterFactor), minimumForceDistance: SaveBits(c.minimumForceDistance))
        massive = w.bodies.filter { $0.kind == .massive }.map { b in
            .init(id: b.id.rawValue, mass: SaveBits(b.mass), radius: SaveBits(b.radius), pinned: b.pinned,
                  position: b.rail == nil ? .init(b.position) : nil, velocity: b.rail == nil ? .init(b.velocity) : nil,
                  rail: b.rail.map { .init(host: $0.host.rawValue, radius: SaveBits($0.radius), angularSpeed: SaveBits($0.angularSpeed), phase: SaveBits($0.phase)) })
        }
        // (none has crashed: the rules take one away in the step it does)
        ships = w.bodies.filter(\.isShip).map { .init(id: $0.id.rawValue, position: .init($0.position), velocity: .init($0.velocity), radius: SaveBits($0.radius)) }
        pending = w.pendingInputs.map(SaveV1.Push.init)
        burning = w.activeBurns.map { SaveV1.Push($0.impulse) }
    }
}

private extension SaveV1.Push {
    init(_ i: Impulse) {
        ship = i.shipID.rawValue
        deltaV = .init(i.deltaV)
        atStep = i.atStep
        if case let .finite(a) = i.thrust { acceleration = SaveBits(a) }
    }
}

private extension SaveV1.Settings {
    init(_ c: CyclerConfig) {
        func n(_ value: Double) -> SaveBits { SaveBits(value) }
        self.init(
            skimRadius: n(c.skimRadius), skimRate: n(c.skimRate), skimPace: n(c.skimPace), cargoCap: n(c.cargoCap),
            deliveryRadius: n(c.deliveryRadius), beamRate: n(c.beamRate), rechargeRate: n(c.rechargeRate),
            probeTank: n(c.probeTank), maxLaunchDv: n(c.maxLaunchDv), maxNudgeDv: n(c.maxNudgeDv),
            aimTimeScale: n(c.aimTimeScale), nudgeTimeScale: n(c.nudgeTimeScale), previewSec: n(c.previewSec), speed: n(c.speed),
            slingshotDrag: c.slingshotDrag, startProbes: c.startProbes, maxProbes: c.maxProbes,
            slotGoal: n(c.slotGoal), slotGrow: n(c.slotGrow), slingshotCharge: n(c.slingshotCharge),
            renewal: c.renewal == .finite ? "finite" : "slow-regen",
            regenRate: n(c.regenRate), overdriveSec: n(c.overdriveSec), overdriveBoost: n(c.overdriveBoost),
            comets: c.comets, cometEvery: n(c.cometEvery), cometFirst: n(c.cometFirst),
            attuneAfter: c.attuneAfter, attuneReach: n(c.attuneReach), gentleNudge: n(c.gentleNudge), stageScale: n(c.stageScale),
            seedTank: n(c.seedTank), relayRadius: n(c.relayRadius), gateRadius: n(c.gateRadius), gateDv: n(c.gateDv), snapRadius: n(c.snapRadius))
    }
}

private extension SaveV1.Rules {
    init(_ s: CyclerState) {
        rocks = s.rocks.map { r in
            .init(trackRadius: SaveBits(r.track.radius), angularSpeed: SaveBits(r.track.angularSpeed), phase: SaveBits(r.track.phase),
                  radius: SaveBits(r.radius), grade: SaveBits(r.grade), cap: SaveBits(r.cap), ore: SaveBits(r.ore), touched: r.touched)
        }
        probes = s.probes.map { p in
            func pass(_ pass: Probe.Pass) -> SaveV1.Pass { .init(distance: SaveBits(pass.distance), counted: pass.counted) }
            return .init(id: p.id.rawValue, born: p.born, heavy: p.heavy, seed: p.seed?.saved,
                         cargo: SaveBits(p.cargo), worth: SaveBits(p.worth), fuel: SaveBits(p.fuel), streak: p.streak, gave: SaveBits(p.gave),
                         overdriveEnd: p.overdriveEnd, brought: SaveBits(p.brought), dunePass: pass(p.dunePass), atlasPass: pass(p.atlasPass),
                         insideGates: (0..<8).filter { p.insideGates.bits & (1 << $0) != 0 })
        }
        slots = s.slots
        cooling = s.cooling
        nextID = s.nextID.rawValue
        (banked, goal, total) = (SaveBits(s.banked), SaveBits(s.goal), SaveBits(s.total))
        stage = s.stage
        cometNumber = s.comet.number
        cometOre = s.comet.ore.map(SaveBits.init)
        stations = s.stations.map { t in
            let o = t.orbit
            return .init(slot: t.id.slot, kind: t.kind.saved,
                         orbit: .init(semiMajorAxis: SaveBits(o.semiMajorAxis), eccentricity: SaveBits(o.eccentricity),
                                      periapsisAngle: SaveBits(o.periapsisAngle), meanMotion: SaveBits(o.meanMotion),
                                      meanAnomalyAtStart: SaveBits(o.meanAnomalyAtStart)),
                         born: t.born, snap: t.snap.map { .init(planet: $0.planet.rawValue, ahead: $0.side == .ahead) },
                         turn: SaveBits(t.turn), relayed: SaveBits(t.relayed))
        }
        returningSeeds = s.returningSeeds.map { .init(kind: $0.kind.saved, until: $0.until) }
        flowSecond = s.flow.second
        flowBuckets = s.flow.buckets.map(SaveBits.init)
        (flowRate, flowPeak) = (SaveBits(s.flow.rate), SaveBits(s.flow.peak))
    }
}

private extension SaveV1.Action {
    init(_ entry: CyclerSession.LogEntry) {
        step = entry.step
        switch entry.action {
        case let .launch(launch):
            what = "launch"
            (direction, dv, load) = (.init(launch.direction), SaveBits(launch.dv), launch.load?.saved)
        case let .nudge(nudge):
            what = "nudge"
            (probe, deltaV, startStep) = (nudge.probe.rawValue, .init(nudge.deltaV), nudge.startStep)
        case let .retire(id): (what, probe) = ("retire", id.rawValue)
        case let .deploy(id): (what, probe) = ("deploy", id.rawValue)
        case let .reclaim(id): (what, station) = ("reclaim", id.slot)
        case let .aimGate(id, turn): (what, station, self.turn) = ("aim-gate", id.slot, SaveBits(turn))
        }
    }
}

private extension SaveV1.View {
    init(_ v: CyclerSave.View) { self.init(frame: v.frame.rawValue, center: .init(v.center), scale: SaveBits(v.scale)) }
}

// MARK: - To the live types

/// Refuses what would trap, hang or make no sense somewhere in the rules or the
/// app, and nothing else: a check too many would lose somebody's game. So each
/// range is far wider than any game has been, but not so wide that a number in
/// it, multiplied and divided as the rules and the picture do, comes to
/// infinity or nothing over nothing, that a loop goes by it for long, or that it is too big
/// for an `Int`. (`everyFieldSpoiled…`, here and in the app's tests, tries them all.)
private enum Sound {
    /// Whole numbers (steps, ids, counts) up to here can be added to and turned
    /// into a `Double` without a second thought: two million years of steps.
    static let most = 1 << 53

    static func check(_ isSo: Bool, _ what: String) throws(CyclerSaveError) {
        guard isSo else { throw .invalid(what) }
    }

    static func whole(_ n: Int, _ what: String, from least: Int = -most) throws(CyclerSaveError) -> Int {
        try check(n >= least && n <= most, "\(what): \(n)")
        return n
    }

    static func real(_ n: SaveBits, _ what: String, within most: Double = 1e15) throws(CyclerSaveError) -> Double {
        try check(abs(n.value) <= most, "\(what): \(n.value)")
        return n.value
    }

    static func real(_ n: SaveBits, _ what: String, in range: ClosedRange<Double>) throws(CyclerSaveError) -> Double {
        try check(range.contains(n.value), "\(what): \(n.value)")
        return n.value
    }

    /// How many there are of something the rules or the app go through.
    static func few(_ list: [some Any], _ what: String, atMost most: Int) throws(CyclerSaveError) {
        try check(list.count <= most, "\(list.count) \(what)")
    }

    static func vector(_ v: SaveV1.Vec, _ what: String) throws(CyclerSaveError) -> Vec2 {
        Vec2(try real(v.x, what), try real(v.y, what))
    }

    static func seed(_ name: String) throws(CyclerSaveError) -> SeedKind {
        switch name {
        case "relay": .relay
        case "gate": .gate
        default: throw .invalid("seed \(name)")
        }
    }

    static func seed(ifAny name: String?) throws(CyclerSaveError) -> SeedKind? {
        guard let name else { return nil }
        return try seed(name)
    }

    static func needed<T>(_ value: T?, _ what: String) throws(CyclerSaveError) -> T {
        guard let value else { throw .invalid("no \(what)") }
        return value
    }

    static func slot(_ n: Int) throws(CyclerSaveError) -> StationID {
        try check((0..<Cycler.stationSlots).contains(n), "station \(n)")
        return StationID(slot: n)
    }
}

extension SaveV1 {
    func save() throws(CyclerSaveError) -> CyclerSave {
        let world = try self.world.live(), state = try rules.live(config: config.live())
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
        func view(_ v: View?) -> CyclerSave.View? {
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

private extension SaveV1.World {
    func live() throws(CyclerSaveError) -> SlingCore.World {
        let config = Config(gravitationalConstant: try Sound.real(engine.gravitationalConstant, "gravity", in: 0...1e3),
                            dt: try Sound.real(engine.dt, "dt", in: 1e-4...0.1),
                            softening: try Sound.real(engine.softening, "softening", in: 0...1e3),
                            closeEncounterFactor: try Sound.real(engine.closeEncounterFactor, "close encounters", in: 0...1e3),
                            minimumForceDistance: try Sound.real(engine.minimumForceDistance, "least distance", in: 1e-9...1))
        try Sound.few(ships, "ships", atMost: 200)
        try Sound.few(pending, "pushes to come", atMost: 4096)
        try Sound.few(burning, "burns", atMost: 200)
        var bodies: [Body] = []
        for m in massive {
            let id = BodyID(m.id), mass = try Sound.real(m.mass, "mass of \(id)", in: 0...1e9), radius = try Sound.real(m.radius, "radius of \(id)", in: 0...1e3)
            if let r = m.rail {
                bodies.append(.massive(id: id, mass: mass, radius: radius,
                                       rail: .init(host: BodyID(r.host), radius: try Sound.real(r.radius, "track of \(id)", in: 1e-3...1e4),
                                                   angularSpeed: try Sound.real(r.angularSpeed, "pace of \(id)", within: 1e3),
                                                   phase: try Sound.real(r.phase, "phase of \(id)", within: 1e9))))
            } else {
                bodies.append(.massive(id: id, position: try Sound.vector(Sound.needed(m.position, "place for \(id)"), "place of \(id)"),
                                       velocity: try Sound.vector(Sound.needed(m.velocity, "velocity for \(id)"), "velocity of \(id)"),
                                       mass: mass, radius: radius, pinned: m.pinned))
            }
        }
        let ids = bodies.map(\.id)
        try Sound.check(ids == [Cycler.star] + Cycler.planets.map(\.id) && bodies[0].pinned && bodies.dropFirst().allSatisfy { $0.rail != nil },
                        "not the star and its planets: \(ids)")
        for s in ships {
            _ = try Sound.whole(s.id, "ship", from: Cycler.firstProbe)
            bodies.append(.ship(id: BodyID(s.id), position: try Sound.vector(s.position, "place of a ship"),
                                velocity: try Sound.vector(s.velocity, "velocity of a ship"), radius: try Sound.real(s.radius, "radius of a ship", in: 0...100)))
        }
        var inputs: [Impulse] = [], burns: [Impulse] = []
        for push in pending { inputs.append(try push.live()) }
        for push in burning { burns.append(try push.live()) }
        do {
            return try SlingCore.World(resuming: bodies, at: try Sound.whole(step, "step", from: 0), config: config, pendingInputs: inputs, burning: burns)
        } catch let error as CyclerSaveError {
            throw error
        } catch {
            throw .invalid("\(error)")
        }
    }
}

private extension SaveV1.Push {
    func thrust() throws(CyclerSaveError) -> Impulse.Thrust {
        guard let acceleration else { return .instant }
        return .finite(acceleration: try Sound.real(acceleration, "thrust", in: 1e-3...1e6))
    }

    func live() throws(CyclerSaveError) -> Impulse {
        Impulse(shipID: BodyID(ship), deltaV: try Sound.vector(deltaV, "a push"), atStep: try Sound.whole(atStep, "a push at step"),
                thrust: try thrust())
    }
}

private extension SaveV1.Settings {
    func live() throws(CyclerSaveError) -> CyclerConfig {
        func n(_ value: SaveBits, _ what: String, in range: ClosedRange<Double>) throws(CyclerSaveError) -> Double { try Sound.real(value, what, in: range) }
        // What is divided by, and what a circle is drawn at, is not nothing; and no
        // circle is so big that its dashes are too many to draw.
        let length = 1e-3...1e3, amount = 0...1e6, divisor = 1e-3...1e6
        // A frame is up to 0.1 s, and all its steps are taken in it.
        let rate = 0.0...100
        var c = CyclerConfig()
        c.skimRadius = try n(skimRadius, "skimRadius", in: length)
        c.skimRate = try n(skimRate, "skimRate", in: amount)
        c.skimPace = try n(skimPace, "skimPace", in: divisor)
        c.cargoCap = try n(cargoCap, "cargoCap", in: divisor)
        c.deliveryRadius = try n(deliveryRadius, "deliveryRadius", in: length)
        c.beamRate = try n(beamRate, "beamRate", in: amount)
        c.rechargeRate = try n(rechargeRate, "rechargeRate", in: amount)
        c.probeTank = try n(probeTank, "probeTank", in: divisor)
        c.maxLaunchDv = try n(maxLaunchDv, "maxLaunchDv", in: divisor)
        c.maxNudgeDv = try n(maxNudgeDv, "maxNudgeDv", in: divisor)
        c.aimTimeScale = try n(aimTimeScale, "aimTimeScale", in: rate)
        c.nudgeTimeScale = try n(nudgeTimeScale, "nudgeTimeScale", in: rate)
        c.previewSec = try n(previewSec, "previewSec", in: 0...600)
        c.speed = try n(speed, "speed", in: rate)
        c.slingshotDrag = slingshotDrag
        c.startProbes = startProbes
        c.maxProbes = maxProbes
        c.slotGoal = try n(slotGoal, "slotGoal", in: 0...1e9)
        c.slotGrow = try n(slotGrow, "slotGrow", in: 1.01...1e3)
        c.slingshotCharge = try n(slingshotCharge, "slingshotCharge", in: amount)
        switch renewal {
        case "slow-regen": c.renewal = .slowRegen
        case "finite": c.renewal = .finite
        default: throw .invalid("renewal \(renewal)")
        }
        c.regenRate = try n(regenRate, "regenRate", in: amount)
        c.overdriveSec = try n(overdriveSec, "overdriveSec", in: 0...1e5)
        c.overdriveBoost = try n(overdriveBoost, "overdriveBoost", in: amount)
        c.comets = comets
        c.cometEvery = try Sound.real(cometEvery, "cometEvery", within: 1e9)
        c.cometFirst = try Sound.real(cometFirst, "cometFirst", within: 1e9)
        c.attuneAfter = try Sound.whole(attuneAfter, "attuneAfter", from: 0)
        c.attuneReach = try n(attuneReach, "attuneReach", in: 1e-3...10)
        c.gentleNudge = try n(gentleNudge, "gentleNudge", in: amount)
        c.stageScale = try n(stageScale, "stageScale", in: 0...1e6)
        c.seedTank = try n(seedTank, "seedTank", in: divisor)
        c.relayRadius = try n(relayRadius, "relayRadius", in: length)
        c.gateRadius = try n(gateRadius, "gateRadius", in: length)
        c.gateDv = try n(gateDv, "gateDv", in: amount)
        c.snapRadius = try n(snapRadius, "snapRadius", in: length)
        // (the app makes something for each probe there can be; and comets are counted)
        try Sound.check((0...100).contains(maxProbes) && (0...100).contains(startProbes), "\(startProbes) to \(maxProbes) probes")
        try Sound.check(c.cometEvery <= 0 || c.cometEvery >= 1, "comets every \(c.cometEvery) s")
        try Sound.check(c.stageScale == 0 || c.stageScale >= 1e-6, "stages at \(c.stageScale)")
        return c
    }
}

private extension SaveV1.Rules {
    func live(config: CyclerConfig) throws(CyclerSaveError) -> CyclerState {
        func n(_ value: SaveBits, _ what: String) throws(CyclerSaveError) -> Double { try Sound.real(value, what) }
        var s = CyclerState(config: config)

        // (the app draws each of these stones)
        try Sound.check(rocks.count == CyclerCore.Rock.field.count, "\(rocks.count) rocks")
        s.rocks = []
        for r in rocks {
            s.rocks.append(CyclerCore.Rock(
                track: Track(radius: try Sound.real(r.trackRadius, "a rock's track", in: 1e-3...1e4),
                             angularSpeed: try Sound.real(r.angularSpeed, "a rock's pace", within: 1e3),
                             phase: try Sound.real(r.phase, "a rock's phase", within: 1e9)),
                radius: try Sound.real(r.radius, "a rock's radius", in: 0...100), grade: try Sound.real(r.grade, "a rock's grade", in: 0...1e3),
                cap: try Sound.real(r.cap, "a rock's cap", in: 1e-3...1e6), ore: try Sound.real(r.ore, "a rock's ore", in: 0...1e6),
                touched: try Sound.whole(r.touched, "a rock touched at")))
        }

        for p in probes { s.probes.append(try p.live(config: config)) }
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

private extension SaveV1.Probe {
    func live(config: CyclerConfig) throws(CyclerSaveError) -> Probe {
        func n(_ value: SaveBits, _ what: String) throws(CyclerSaveError) -> Double { try Sound.real(value, "\(what) of probe \(id)") }
        func pass(_ saved: SaveV1.Pass) throws(CyclerSaveError) -> Probe.Pass {
            try Sound.check(saved.distance.value >= 0, "a pass at \(saved.distance.value)")
            return .init(distance: saved.distance.value, counted: saved.counted)
        }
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
        p.dunePass = try pass(dunePass)
        p.atlasPass = try pass(atlasPass)
        for slot in insideGates { p.insideGates[try Sound.slot(slot)] = true }
        return p
    }
}

private extension SaveV1.Station {
    func live() throws(CyclerSaveError) -> Station {
        func n(_ value: SaveBits, _ what: String) throws(CyclerSaveError) -> Double { try Sound.real(value, "\(what) of station \(slot)") }
        // (Kepler's equation is solved in a fixed number of turns, enough for any orbit a seed can settle on)
        let e = try Sound.real(orbit.eccentricity, "eccentricity of station \(slot)", in: 0...0.95)
        return Station(
            id: try Sound.slot(slot), kind: try Sound.seed(kind),
            orbit: CyclerCore.Orbit(semiMajorAxis: try Sound.real(orbit.semiMajorAxis, "size of station \(slot)'s orbit", in: 1...1e4), eccentricity: e,
                                    periapsisAngle: try n(orbit.periapsisAngle, "periapsis"), meanMotion: try Sound.real(orbit.meanMotion, "pace of station \(slot)", within: 1e3),
                                    meanAnomalyAtStart: try n(orbit.meanAnomalyAtStart, "anomaly")),
            born: try Sound.whole(born, "unfolded at"), snap: snap.map { LagrangePoint(planet: BodyID($0.planet), side: $0.ahead ? .ahead : .behind) },
            turn: try Sound.real(turn, "turn of station \(slot)", within: 1e6), relayed: try n(relayed, "what was relayed"))
    }
}

private extension SaveV1.Action {
    func live() throws(CyclerSaveError) -> CyclerSession.LogEntry {
        func who() throws(CyclerSaveError) -> BodyID { BodyID(try Sound.whole(Sound.needed(probe, "probe to \(what)"), "probe")) }
        func which() throws(CyclerSaveError) -> StationID { try Sound.slot(Sound.needed(station, "station to \(what)")) }
        let action: CyclerAction
        switch what {
        case "launch":
            let flung: Load? = switch load {
            case nil: nil
            case "light": .light
            case "heavy": .heavy
            case let name?: .seed(try Sound.seed(name))
            }
            action = .launch(Launch(direction: try Sound.vector(Sound.needed(direction, "direction"), "direction"),
                                    dv: try Sound.real(Sound.needed(dv, "speed"), "speed", in: 0...1e6), load: flung))
        case "nudge":
            action = .nudge(Nudge(probe: try who(), deltaV: try Sound.vector(Sound.needed(deltaV, "push"), "push"),
                                  startStep: try Sound.whole(Sound.needed(startStep, "start"), "start")))
        case "retire": action = .retire(try who())
        case "deploy": action = .deploy(try who())
        case "reclaim": action = .reclaim(try which())
        case "aim-gate": action = .aimGate(try which(), turn: try Sound.real(Sound.needed(turn, "turn"), "turn", within: 1e6))
        default: throw .invalid("something asked for: \(what)")
        }
        return .init(step: try Sound.whole(step, "asked for at"), action: action)
    }
}
