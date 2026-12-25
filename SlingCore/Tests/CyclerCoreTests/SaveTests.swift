import Foundation
import SlingCore
import Testing
@testable import CyclerCore

/// Games written down and gone on with (0026).
struct SaveTests {
    /// Written down and read again.
    func again(_ s: CyclerSession, _ table: CyclerSave.Table = .init()) throws -> CyclerSave {
        try CyclerSave(data: CyclerSave(session: s, table: table).encoded())
    }

    /// The same moment, before either has gone on: all that a world is but what a step begins by working out.
    func expectSameMoment(_ a: CyclerSession, _ b: CyclerSession, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(a.state == b.state, sourceLocation: sourceLocation)
        #expect(a.world.step == b.world.step && a.world.config == b.world.config, sourceLocation: sourceLocation)
        #expect(a.world.bodies == b.world.bodies, sourceLocation: sourceLocation)
        #expect(a.world.pendingInputs == b.world.pendingInputs && a.world.activeBurns == b.world.activeBurns, sourceLocation: sourceLocation)
        #expect(Array(a.pending) == Array(b.pending), sourceLocation: sourceLocation)
    }

    // MARK: Exactly the same game

    /// A game a player could have had, by the log alone, in which everything
    /// happens: ten probes, nudges, seeds, stations, a turned gate, comets, all
    /// the stages. `each` is shown it before every step.
    static func play(system: CyclerSystem = .classic, steps: Int, _ each: (inout CyclerSession) throws -> Void = { _ in }) throws -> CyclerSession {
        var config = CyclerConfig()
        config.startProbes = 8
        config.stageScale = 0.04
        var s = CyclerSession(config: config, system: system), kinds = [SeedKind.relay, .gate, .relay]
        while s.step < steps {
            try each(&s)
            if s.step % 90 == 0, s.state.slotsReady > 0 {
                let k = Double(s.state.nextID.rawValue)
                try s.commit(.launch(Launch(direction: s.heading(1.3 * k), dv: 5 + (3 * k).truncatingRemainder(dividingBy: 8))), atStep: s.step + Cycler.lead)
            }
            if s.step % 400 == 50, let probe = s.state.probes.last(where: { $0.seed == nil }) {
                try s.commit(.nudge(Nudge(probe: probe.id, deltaV: Vec2(1.5, -3), startStep: s.step + Cycler.lead)))
            }
            if s.step % 60 == 0, let kind = kinds.first, s.state.seedsReady(kind) > 0, !s.state.probes.contains(where: { $0.seed != nil }) {
                try s.commit(.launch(Launch(direction: s.heading(0.15 + 0.4 * Double(kinds.count)), dv: 9, load: .seed(kind))))
            }
            if s.step % 60 == 30, let seed = s.state.probes.first(where: { $0.seed != nil }), s.step - seed.born > 700 {
                try s.commit(.deploy(seed.id))
            }
            let built = s.state.stations.count
            s.stepOnce()
            if s.state.stations.count > built {
                kinds.removeFirst()
                if let gate = s.state.stations.last, gate.kind == .gate { try s.commit(.aimGate(gate.id, turn: 0.4), atStep: s.step + 30) }
            }
        }
        return s
    }

    @Test(arguments: [false, true]) func aGameSavedAndGoneOnWithIsTheGameNeverSaved(isGenerated: Bool) throws {
        let long = 14_400, system = isGenerated ? try Self.fixture("v2-generated.sav").session.state.system : .classic
        var saves: [CyclerSession] = [], seen: Set<String> = [], marks: [CyclerSession] = []
        let whole = try Self.play(system: system, steps: long) { s in
            if s.step % 1200 == 0 { marks.append(s) }
            // At odd moments, and once in each kind of moment that is easily got wrong.
            var kinds: [String] = s.step % 1709 == 1 ? ["\(s.step)"] : []
            if !s.world.activeBurns.isEmpty { kinds.append("burning") }
            if !s.world.pendingInputs.isEmpty { kinds.append("to burn") }
            if !s.pending.isEmpty { kinds.append("asked for") }
            if s.state.probes.contains(where: { $0.insideGates.bits != 0 }) { kinds.append("in a gate") }
            if s.state.probes.contains(where: { $0.gave > 0 }) { kinds.append("handing over") }
            if s.state.probes.contains(where: { probe in (0..<Probe.Passes.count).contains { probe.passes[$0].distance.isFinite } }) { kinds.append("passing a planet") }
            if !s.state.cooling.isEmpty { kinds.append("cooling") }
            if Comet.present(at: Double(s.step) * dt, config: s.state.config, system: s.state.system) != nil { kinds.append("comet") }
            if s.state.probes.contains(where: { $0.seed != nil }) { kinds.append("seed") }
            kinds.append("stage \(s.state.stage)")
            for kind in kinds where seen.insert(kind).inserted {
                let read = try again(s).session
                expectSameMoment(read, s)
                saves.append(read)
            }
        }
        for kind in ["burning", "to burn", "asked for", "in a gate", "handing over", "passing a planet", "comet", "seed", "stage 0", "stage 8"] {
            #expect(seen.contains(kind), "\(kind) never came up")
        }
        #expect(whole.state.stations.count == 3)
        marks.append(whole)
        for save in saves {
            // For a few thousand steps (or to the end), with what the player did from then on.
            var s = CyclerSession.replay(from: save.checkpoint(), log: whole.log.filter { $0.step >= save.step })
            // (what had been asked for by then is in the save itself)
            #expect(save.pending.allSatisfy(s.log.contains))
            let mark = marks.first { $0.step >= save.step + 2400 } ?? whole
            s.advance(steps: mark.step - s.step)
            expectSame(s, mark)
        }
    }

    /// At each stage, on its own: it comes back at that one and goes on the same. (The game above leaps over some.)
    @Test func everyStageComesBack() throws {
        for stage in 0...Cycler.stages.count {
            var s = CyclerSession()
            s.state.stage = stage
            for kind in SeedKind.allCases where s.state.seedsReady(kind) > 0 { try s.launch(kind == .gate ? 0.4 : 1.2, 7, .seed(kind)) }
            s.advance(steps: 200)
            var read = try again(s).session
            #expect(read.state.stage == stage && SeedKind.allCases.allSatisfy { read.state.seedsReady($0) == s.state.seedsReady($0) })
            expectSameMoment(read, s)
            read.advance(steps: 600)
            s.advance(steps: 600)
            expectSame(read, s)
        }
    }

    /// Without going by the log of the game it came from.
    @Test func whatWasAskedForIsDoneAfterASave() throws {
        var s = CyclerSession()
        s.advance(steps: 100)
        try s.commit(.launch(Launch(direction: s.heading(1), dv: 6)), atStep: 112)
        try s.commit(.launch(Launch(direction: s.heading(2), dv: 7, load: .light)), atStep: 112)
        s.advance(steps: 5)
        var read = try again(s).session
        s.advance(steps: 4000)
        read.advance(steps: 4000)
        #expect(read.state.nextID == BodyID(102))
        expectSame(read, s)
    }

    @Test func everyActionAndTheTableComeBack() throws {
        var s = CyclerSession()
        s.advance(steps: 7)
        let id = BodyID(104), station = StationID(slot: 5)
        let actions: [CyclerAction] = [
            .launch(Launch(direction: Vec2(0.6, 0.8), dv: 0.1)), .launch(Launch(direction: Vec2(1, 0), dv: 3, load: .light)),
            .launch(Launch(direction: Vec2(-1, -0.0), dv: 3, load: .heavy)), .launch(Launch(direction: Vec2(0, 1), dv: 3, load: .seed(.relay))),
            .launch(Launch(direction: Vec2(0, 1), dv: 3, load: .seed(.gate))), .nudge(Nudge(probe: id, deltaV: Vec2(0.1, -1e-300), startStep: 99)),
            .retire(id), .deploy(id), .reclaim(station), .aimGate(station, turn: -.pi), .launch(Launch(direction: Vec2(0, -1), dv: 4, load: .builder)),
        ]
        for (k, action) in actions.enumerated() { try s.commit(action, atStep: 7 + k / 3) }
        let table = CyclerSave.Table(home: .init(frame: Cycler.star, center: Vec2(1.0 / 3, -7), scale: 0.7),
                                     followed: .init(frame: Cycler.dune, center: .zero, scale: 1.1), chosen: .gate, prefersLight: true)
        let read = try again(s, table)
        #expect(read.table == table)
        #expect(read.session.log == s.log && read.session.log.map(\.action) == actions)
        #expect(try again(s).table == .init())
        // A view that isn't one is no reason to lose the game.
        #expect(try again(s, .init(home: .init(frame: Cycler.star, center: Vec2(.nan, 0), scale: 1), prefersLight: true)).table == .init(prefersLight: true))
    }

    @Test func numbersComeBackToTheBit() throws {
        var values: [Double] = [0, -0.0, 1.0 / 3, 0.1, -.pi, 1e-300, 1e300, .infinity, -.infinity, .nan, .ulpOfOne, 1 - .ulpOfOne / 2, Double(1 << 53),
                      .leastNonzeroMagnitude, -.leastNonzeroMagnitude, .leastNormalMagnitude, .greatestFiniteMagnitude]
        var random = Mulberry32(seed: 26)
        for _ in 0..<500 {
            let high = UInt64(random.next() * 4_294_967_296), low = UInt64(random.next() * 4_294_967_296)
            values.append(Double(bitPattern: high << 32 | low))
        }
        let read = try JSONDecoder().decode([SaveBits].self, from: JSONEncoder().encode(values.map(SaveBits.init)))
        #expect(read.map(\.value.bitPattern) == values.map(\.bitPattern))
    }

    /// The config is the game's own, whatever a later build's defaults are.
    @Test func everySettingComesBack() throws {
        var c = CyclerConfig()
        // (every one that is a number is another than its default)
        let paths: [WritableKeyPath<CyclerConfig, Double>] = [
            \.skimRadius, \.skimRate, \.skimPace, \.cargoCap, \.deliveryRadius, \.beamRate, \.rechargeRate, \.probeTank, \.maxLaunchDv, \.maxNudgeDv,
            \.aimTimeScale, \.nudgeTimeScale, \.previewSec, \.speed, \.slotGoal, \.slotGrow, \.slingshotCharge, \.regenRate, \.overdriveSec,
            \.overdriveBoost, \.cometEvery, \.cometFirst, \.attuneReach, \.gentleNudge, \.stageScale, \.seedTank, \.relayRadius, \.gateRadius, \.gateDv, \.snapRadius,
        ]
        for (k, path) in paths.enumerated() { c[keyPath: path] *= 1.1 + 0.01 * Double(k) }
        (c.slingshotDrag, c.startProbes, c.maxProbes, c.renewal, c.comets, c.attuneAfter) = (false, 5, 12, .finite, false, 4)
        // (and there is none that this test doesn't know of)
        #expect(Mirror(reflecting: c).children.count == paths.count + 6)
        #expect(try again(CyclerSession(config: c)).session.state.config == c)
    }

    // MARK: The promise

    static let fixtures = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../fixtures/cycler/saves").standardizedFileURL

    static func fixture(_ name: String) throws -> CyclerSave { try CyclerSave(data: Data(contentsOf: fixtures.appending(path: name))) }

    /// What a save holds, for a glance: every number that isn't whole to six places.
    /// `stage`: as the file has it, which in an older one is on the ladder there was then.
    static func describe(_ save: CyclerSave, stage: Int? = nil) -> [String] {
        func n(_ value: Double) -> String { String(format: "%.6f", value) }
        func at(_ v: Vec2) -> String { "(\(n(v.x)), \(n(v.y)))" }
        let s = save.session.state, w = save.session.world
        var lines = ["step \(w.step), stage \(stage ?? s.stage), \(s.slots) slots, next \(s.nextID), cooling \(s.cooling), stages at \(n(s.config.stageScale))"]
        // (a line version 1 had no need of; what is said of those files stays as it was)
        if s.system != .classic {
            let y = s.system
            lines.append("system \(y.seed.map(String.init) ?? "none"), star \(n(y.starMass)), reach \(n(y.extent)) and \(n(y.across)), "
                + "belts " + y.belts.map { "\(n($0.inner)) + \(n($0.width)) x \($0.count)" }.joined(separator: ", ")
                + ", trojans " + y.trojans.map { "\($0.planet) x \($0.count)" }.joined(separator: ", "))
            for p in y.planets { lines.append("\(p.id) \(p.name) at \(n(p.orbitRadius)) from \(n(p.phase)), mass \(n(p.mass)), drawn \(n(p.drawnRadius)), \(p.color.x) \(p.color.y) \(p.color.z)") }
        }
        lines.append("total \(n(s.total)), banked \(n(s.banked)) of \(n(s.goal)), flow \(n(s.flow.rate)), peak \(n(s.flow.peak))")
        lines.append("\(s.rocks.count) rocks with \(n(s.rocks.reduce(0) { $0 + $1.ore })), comet \(s.comet.number) with \(n(s.comet.ore.reduce(0, +)))")
        for p in s.probes {
            let body = w.body(p.id)!
            lines.append("\(p.id) \(p.seed.map { "\($0) seed" } ?? (p.isBuilder ? "builder" : p.heavy ? "heavy" : "light")) at \(at(body.position)) going \(at(body.velocity)), "
                + "cargo \(n(p.cargo)) worth \(n(p.worth)), fuel \(n(p.fuel)), streak \(p.streak), brought \(n(p.brought))")
        }
        for t in s.stations {
            lines.append("\(t.kind) \(t.id.slot) a \(n(t.orbit.semiMajorAxis)) e \(n(t.orbit.eccentricity)), turn \(n(t.turn)), relayed \(n(t.relayed)), snap \(t.snap.map { "\($0.planet) \($0.side)" } ?? "none")")
        }
        // (nor had versions 1 and 2 of this)
        for r in s.rings { lines.append("ring of \(r.planet) from \(r.born), built \(n(r.built)) of \(n(r.length))") }
        if !s.rings.isEmpty { lines.append("builder back \(s.builderBack.map(String.init) ?? "none"), finished \(s.finished.map(String.init) ?? "no")") }
        lines.append("burns \(w.pendingInputs.count) + \(w.activeBurns.count), asked for \(save.session.pending.map(\.step))")
        let table = save.table
        lines.append("home \(table.home.map { "\($0.frame) \(at($0.center)) \(n($0.scale))" } ?? "none"), followed \(table.followed.map { "\($0.frame) \(n($0.scale))" } ?? "none"), "
            + "chosen \(table.chosen.map { "\($0)" } ?? "none"), light \(table.prefersLight)")
        return lines
    }

    /// What a fixture is, as the JSON it is: its version, and what is in it.
    static func form(_ name: String) throws -> (version: Int, tree: [String: Any]) {
        let data = try Data(contentsOf: fixtures.appending(path: name)), end = try #require(data.firstIndex(of: UInt8(ascii: "\n")))
        let version = try #require(Int(String(decoding: data[..<end], as: UTF8.self).split(separator: " ")[1]))
        return (version, try #require(JSONSerialization.jsonObject(with: data[(end + 1)...]) as? [String: Any]))
    }

    static func stage(in tree: [String: Any]) throws -> Int { try #require((tree["rules"] as? [String: Any])?["stage"] as? Int) }

    /// **The promise: every save ever made by a build that was out opens in this
    /// one.** If a change makes this fail, the change is wrong, not the test:
    /// add a version and a way to it from the older ones (`CyclerSave`). Never
    /// change or drop a file here, nor what is said of it below.
    @Test(arguments: SaveFixtures.held.keys.sorted()) func everySaveEverMadeOpens(name: String) throws {
        let save = try Self.fixture(name)
        // What it holds is what was said of it; and it has come to the stage where it has all that.
        let (version, tree) = try Self.form(name), said = try Self.stage(in: tree)
        #expect(Self.describe(save, stage: said) == SaveFixtures.held[name])
        #expect(save.session.state.stage == (version < 4 ? Self.sixStages[said].now : said))
        // It can be played on, looked ahead in, and saved.
        var s = save.session
        for probe in s.state.probes.prefix(2) {
            var ahead = try #require(s.predictor(probe: probe.id))
            #expect(try ahead.run(seconds: 10).steps.count > 1)
        }
        let id = s.state.nextID
        try s.commit(.launch(Launch(direction: Vec2(1, 0), dv: 5, load: .light)), atStep: s.step + Cycler.lead)
        var read = try again(s, save.table)
        #expect(read.table == save.table)
        read.session.advance(steps: 3000)
        s.advance(steps: 3000)
        expectSame(read.session, s)
        #expect(s.state.nextID > id || save.session.state.slotsReady == 0 || save.session.state.finished != nil)
    }

    /// Before there were others, every game was played in the classic system; and it goes on in it, written down anew.
    @Test func aGameFromBeforeThereWereSystemsIsClassic() throws {
        for name in SaveFixtures.held.keys.sorted() where name.hasPrefix("v1-") {
            let save = try Self.fixture(name)
            #expect(save.session.state.system == .classic && save.session.state.system.seed == nil)
            #expect(try again(save.session).session.state == save.session.state)
        }
    }

    // MARK: From the ladder of six stages

    /// What Tide had at each of the six stages of versions 1 to 3 (from none on), written out as it was
    /// then; and the stage a game is at now that had come to it.
    static let sixStages: [(now: Int, aura: Double, relays: Int, gates: Int, heavy: Bool, builder: Bool)] = [
        (0, 50, 0, 0, false, false), (1, 62.5, 0, 0, false, false), (2, 62.5, 1, 0, false, false), (4, 62.5, 1, 0, true, false),
        (5, 62.5, 1, 1, true, false), (6, 62.5, 2, 1, true, false), (8, 62.5, 2, 1, true, true),
    ]

    /// Nothing that an older game had earned is taken from it: not as it opens, and not in its first step.
    func expectNothingLost(_ s: CyclerSession, from old: Int, _ what: Comment, sourceLocation: SourceLocation = #_sourceLocation) {
        let had = Self.sixStages[old], now = s.state
        #expect(now.aura == had.aura && now.seedsOwned(.relay) == had.relays && now.seedsOwned(.gate) >= had.gates, what, sourceLocation: sourceLocation)
        #expect((now.stage >= Cycler.heavyStage) == had.heavy && (now.stage >= Cycler.builderStage) == had.builder, what, sourceLocation: sourceLocation)
        #expect(SeedKind.allCases.allSatisfy { now.seedsReady($0) >= 0 }, what, sourceLocation: sourceLocation)
    }

    /// Every way an older game can stand on the ladder: `then` is its stage, with its total and its best minute;
    /// `opens` the stage it opens at; `told` what its first step brings it, as any stage is brought.
    @Test(arguments: [
        (then: 0, total: 119.0, peak: 0.0, opens: 0, told: []), (1, 399, 0, 1, []), (2, 400, 0, 2, []), (2, 649, 0, 2, []), (2, 650, 0, 2, [3]), (2, 899, 0, 2, [3]),
        // (a minute this good before the heavy probes counts only once they have come: as it did)
        (2, 649, 1300, 2, []), (3, 900, 0, 4, []), (3, 1799, 699, 4, []), (4, 1800, 0, 5, []), (4, 1000, 700, 5, []), (5, 3200, 0, 6, []), (5, 3999, 1249, 6, []),
        (5, 4000, 0, 6, [7]), (5, 3200, 1250, 6, [7]), (5, 4999, 1399, 6, [7]), (6, 5000, 0, 8, []), (6, 2000, 1400, 8, []),
    ] as [(then: Int, total: Double, peak: Double, opens: Int, told: [Int])])
    func anOlderGameHasWhatItHadAndGetsTheGatesItHasEarned(then: Int, total: Double, peak: Double, opens: Int, told: [Int]) throws {
        for name in ["v1-early.sav", "v2-early.sav", "v3-early.sav"] {
            let (version, form) = try Self.form(name)
            var tree: Any = form
            tree = Self.setting(["rules", "stage"], in: tree, to: then)
            tree = Self.setting(["rules", "total"], in: tree, to: SaveBits.hex(total.bitPattern))
            tree = Self.setting(["rules", "flowPeak"], in: tree, to: SaveBits.hex(peak.bitPattern))
            var s = try CyclerSave(data: sealed(JSONSerialization.data(withJSONObject: tree), version: version)).session
            #expect(s.state.stage == opens && s.state.total == total && s.state.flow.peak == peak, "\(name)")
            expectNothingLost(s, from: then, "\(name)")
            s.stepOnce()
            #expect(s.takeEvents().filter { $0.kind == "stage" } == told.map { .stage($0) }, "\(name)")
            #expect(s.state.stage == told.last ?? opens, "\(name)")
            expectNothingLost(s, from: then, "\(name), a step on")
            // All of the gates its total or its best minute has earned, and no others.
            let earned = [650 <= total || then >= 3, then >= 4, then >= 6 || (then == 5 && (4000 <= total || 1250 <= peak))].count { $0 }
            #expect(s.state.seedsReady(.gate) == earned, "\(name)")
        }
    }

    /// The games there are: with what is out in them, out.
    @Test func everyOlderFixtureKeepsWhatItHad() throws {
        for name in SaveFixtures.held.keys.sorted() {
            let (version, tree) = try Self.form(name)
            guard version < 4 else { continue }
            var s = try Self.fixture(name).session
            let old = try Self.stage(in: tree), opened = s.state
            expectNothingLost(s, from: old, "\(name)")
            s.stepOnce()
            // (one at the second relay seed with the best minute for all the rest goes straight on to the builder: that was due it anyway)
            #expect(s.state.stage >= opened.stage && s.state.stations == opened.stations && s.state.rings.map(\.planet) == opened.rings.map(\.planet), "\(name)")
        }
    }

    /// A stage that the older ladder hadn't got is no stage of this one's.
    @Test(arguments: ["v1-early.sav", "v2-early.sav", "v3-early.sav"]) func aStageThereWasNotIsRefused(name: String) throws {
        let (version, tree) = try Self.form(name)
        for stage in [-1, 7, 8, Int.max, Int.min] {
            let data = try sealed(JSONSerialization.data(withJSONObject: Self.setting(["rules", "stage"], in: tree, to: stage)), version: version)
            #expect(throws: CyclerSaveError.self, "\(stage)") { try CyclerSave(data: data) }
        }
    }

    /// An endgame under way goes on under way: its ring is as it was to the bit, and grows.
    @Test func anOldRingUnderWayGoesOn() throws {
        let (_, tree) = try Self.form("v3-endgame.sav"), old = try #require((tree["rules"] as? [String: Any])?["rings"] as? [[String: Any]])
        var s = try Self.fixture("v3-endgame.sav").session
        #expect(try Self.stage(in: tree) == 6 && s.state.stage == 8 && Cycler.builderStage == 8)
        #expect(old.count == 2 && s.state.rings.map { SaveBits.hex($0.built.bitPattern) } == old.map { $0["built"] as? String })
        #expect(s.state.rings.map(\.planet.rawValue) == old.map { $0["planet"] as? Int } && s.state.rings.map(\.born) == old.map { $0["born"] as? Int })
        #expect(s.state.probes.contains { $0.isBuilder } && s.state.rings[0].isClosed && !s.state.rings[1].isClosed)
        // Both of the new gates are at home, beside whatever is out.
        #expect(s.state.seedsOwned(.gate) == 3 && s.state.seedsReady(.gate) == 2 && s.state.stations.count { $0.kind == .gate } == 1)
        let built = s.state.rings[1].built
        try EndgameTests.deliver(&s, worth: 50)
        #expect(s.state.rings[1].built > built && !s.takeEvents().contains { if case .stage = $0 { true } else { false } })
    }

    /// What a game has come to, in a few numbers: total, banked, the ore left, and where each probe is.
    static func gist(_ s: CyclerSession) -> [Double] {
        [s.state.total, s.state.banked, s.state.rocks.reduce(0) { $0 + $1.ore }]
            + s.state.probes.flatMap { p in s.world.body(p.id).map { [$0.position.x, $0.position.y] } ?? [] }
    }

    /// Games from before the endgame go on as they did in the build that wrote them: what
    /// they came to 3000 steps on was written down with the rules as they were before it (at b742086).
    @Test(arguments: SaveFixtures.goneOn.keys.sorted()) func anOldGameGoesOnAsItDid(name: String) throws {
        var s = try Self.fixture(name).session
        s.advance(steps: 3000)
        let now = Self.gist(s), then = try #require(SaveFixtures.goneOn[name])
        if ProcessInfo.processInfo.environment["CYCLER_GIST"] != nil {
            print("GIST \"\(name)\": \(now),")
            var bits = s.world.bodies.flatMap { [$0.position.x, $0.position.y, $0.velocity.x, $0.velocity.y] } + s.state.rocks.map(\.ore) + s.state.flow.buckets
            bits += s.state.probes.flatMap { [$0.cargo, $0.worth, $0.fuel, $0.brought, $0.gave, Double($0.streak), Double($0.overdriveEnd)] } + s.state.stations.map(\.relayed) + now
            print("DIGEST \(name) \(SaveBits.hex(CyclerSave.checksum(bits.flatMap { SaveBits.hex($0.bitPattern).utf8 })))")
        }
        // Another machine's sines may differ in the last bit: see `GoldenTests.flight`, which this is.
        #expect(now.count == then.count && zip(now, then).allSatisfy { abs($0 - $1) <= GoldenTests.flight * max(1, abs($1)) }, "\(now)")
    }

    /// Every fixture is looked at, and there are some of every version there has been.
    @Test func noSaveIsForgotten() throws {
        let files = try FileManager.default.contentsOfDirectory(atPath: Self.fixtures.path).filter { $0.hasSuffix(".sav") }
        #expect(Set(files) == Set(SaveFixtures.held.keys))
        for version in 1...CyclerSave.version { #expect(files.contains { $0.hasPrefix("v\(version)-") }) }
    }

    /// Writes this version's fixtures, those that aren't there, and says what they hold:
    /// `CYCLER_WRITE_SAVES=1 swift test --filter writeTheFixtures`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CYCLER_WRITE_SAVES"] != nil)) func writeTheFixtures() throws {
        func write(_ name: String, _ save: CyclerSave) throws {
            let file = Self.fixtures.appending(path: "v\(CyclerSave.version)-\(name).sav")
            if !FileManager.default.fileExists(atPath: file.path) { try save.encoded().write(to: file) }
            print("        \"\(file.lastPathComponent)\": [")
            for line in Self.describe(save) { print("            \"\(line)\",") }
            print("        ],")
        }
        var early = CyclerSession()
        early.advance(steps: 240)
        try early.launch(1.2, 6)
        early.advance(steps: 700)
        try early.launch(0.4, 9)
        early.advance(steps: 300)
        try early.commit(.nudge(Nudge(probe: BodyID(100), deltaV: Vec2(2, 1.5), startStep: early.step + Cycler.lead)))
        early.advance(steps: 1)
        try early.commit(.launch(Launch(direction: early.heading(2), dv: 7)), atStep: early.step + Cycler.lead)
        try write("early", CyclerSave(session: early))

        var built: CyclerSession?, comet: CyclerSession?
        let last = try Self.play(steps: 14_400) { s in
            if built == nil, s.state.stations.count == 3, !s.world.activeBurns.isEmpty { built = s }
            if comet == nil, s.state.stage >= Cycler.heavyStage, s.state.comet.ore.contains(where: { $0 > 0 && $0 < Cycler.cometMoteOre }) { comet = s }
        }
        try write("built", CyclerSave(session: built ?? last, table: .init(home: .init(frame: Cycler.star, center: Vec2(40, -25), scale: 0.8), prefersLight: true)))
        // One in a system from a seed with as many planets as there can be, everything built and a slingshot under way.
        let seed = UInt64(try #require((1...).first { CyclerSystem.generated(seed: UInt64($0)).planets.count == CyclerSystem.mostPlanets }))
        var far: CyclerSession?
        _ = try Self.play(system: .generated(seed: seed), steps: 14_400) { s in
            let isPassing = s.state.probes.contains { probe in (0..<Probe.Passes.count).contains { probe.passes[$0].distance.isFinite } }
            if far == nil, s.state.stations.count == 3, isPassing { far = s }
        }
        try write("generated", CyclerSave(session: #require(far), table: .init(followed: .init(frame: BodyID(6), center: .zero, scale: 1.1), chosen: .relay)))
        try write("comet", CyclerSave(session: #require(comet), table: .init(followed: .init(frame: Cycler.dune, center: .zero, scale: 1.25), chosen: .relay)))
        let endgame = try EndgameTests.inTheMiddle(), finished = try EndgameTests.finished()
        try write("endgame", CyclerSave(session: endgame, table: .init(home: .init(frame: Cycler.star, center: Vec2(3, 4), scale: 0.6))))
        try write("finished", CyclerSave(session: finished))
        // Every station there are seeds for, and a probe on its way through the gates (from version 4 on).
        var gates = try LadderTests.threeGates(relays: 2).session
        gates.advance(steps: 150)
        try write("gates", CyclerSave(session: gates, table: .init(chosen: .gate)))
    }

    // MARK: Bad files

    /// Every way a file can be torn or worn, and none is taken for a game.
    @Test func aDamagedFileIsRefused() throws {
        let good = try CyclerSave(session: Self.play(steps: 600)).encoded()
        #expect(throws: Never.self) { try CyclerSave(data: good) }
        for bytes in [Data(), Data([0]), Data("\n".utf8), Data(count: 5000), Data("cycler-save 1\n".utf8), Data("cycler-save 99999999999999999999 0\n".utf8)] {
            #expect(throws: CyclerSaveError.self) { try CyclerSave(data: bytes) }
        }
        var random = Mulberry32(seed: 5)
        func pick(_ n: Int) -> Int { Int(random.next() * Double(n)) }
        for k in 0..<400 {
            // (all of the header, and places all over the rest)
            var flipped = good
            flipped[k < 40 ? k : pick(good.count)] ^= UInt8(1 << pick(8))
            #expect(throws: CyclerSaveError.self) { try CyclerSave(data: flipped) }
            #expect(throws: CyclerSaveError.self) { try CyclerSave(data: good.prefix(k < 60 ? k : pick(good.count))) }
        }
        #expect(throws: CyclerSaveError.self) { try CyclerSave(data: good + good) }
    }

    /// `body` as a file, whole as far as anyone can tell.
    func sealed(_ body: Data, version: Int = CyclerSave.version) -> Data {
        Data("cycler-save \(version) \(SaveBits.hex(CyclerSave.checksum(body)))\n".utf8) + body
    }

    @Test func aNewerBuildsFileIsAnErrorAndNotAGuess() throws {
        let form = SaveV4(CyclerSave(session: CyclerSession()))
        #expect(throws: CyclerSaveError.newer(version: 5)) { try CyclerSave(data: sealed(form.json(), version: 5)) }
        var tree = try #require(JSONSerialization.jsonObject(with: form.json()) as? [String: Any])
        #expect(throws: Never.self) { try CyclerSave(data: sealed(JSONSerialization.data(withJSONObject: tree))) }
        tree["weather"] = ["wind": 7]
        #expect(throws: CyclerSaveError.self) { try CyclerSave(data: sealed(JSONSerialization.data(withJSONObject: tree))) }
    }

    /// Files that are whole and say absurd things: refused, or a game that can be played.
    @Test func anAbsurdFileNeverCrashes() throws {
        let game = try Self.play(steps: 3000)
        let body = try SaveV4(CyclerSave(session: game, table: .init(home: .init(frame: Cycler.star, center: .zero, scale: 1), chosen: .relay))).json()
        var random = Mulberry32(seed: 11), refused = 0, played = 0
        func pick(_ n: Int) -> Int { min(n - 1, Int(random.next() * Double(n))) }
        let odd: [Double] = [0, -0.0, 1, -1, 1e-300, 1e8, 1e15, 1e300, .infinity, -.infinity, .nan], hexes = odd.map { SaveBits.hex($0.bitPattern) }
        func spoiled(_ value: Any) -> Any {
            // Down a random branch, to a leaf or something on the way.
            if var object = value as? [String: Any], !object.isEmpty {
                let key = object.keys.sorted()[pick(object.count)]
                if pick(12) == 0 { object[key] = nil } else { object[key] = spoiled(object[key]!) }
                return object
            }
            if var list = value as? [Any], !list.isEmpty {
                switch pick(8) {
                case 0: list.remove(at: pick(list.count))
                case 1: list.append(list[pick(list.count)])
                case 2: list = Array(repeating: list[0], count: 5000)
                default:
                    let k = pick(list.count)
                    list[k] = spoiled(list[k])
                }
                return list
            }
            if value is String { return pick(6) == 0 ? "?" : hexes[pick(hexes.count)] }
            return [0, 1, -1, 7, 99, 1_000_000, 1 << 53, Int.max, Int.min][pick(9)]
        }
        let tree = try JSONSerialization.jsonObject(with: body)
        for _ in 0..<500 {
            let data = try sealed(JSONSerialization.data(withJSONObject: spoiled(tree)))
            do {
                var s = try CyclerSave(data: data).session
                played += 1
                s.advance(steps: 130)
                for probe in s.state.probes.prefix(1) {
                    var ahead = s.predictor(probe: probe.id)
                    if let road = try ahead?.run(seconds: 3) { _ = s.state.readPath(road) }
                }
                _ = try CyclerSave(session: s).encoded()
            } catch is CyclerSaveError { refused += 1 }
        }
        #expect(played > 50 && refused > 50, "\(played) played, \(refused) refused")
    }

    /// The game the spoiled files are made from: everything built, a planet converted and the
    /// builder on its way back, a burn under way, and something of each kind asked for.
    static func spoilable() throws -> [String: Any] {
        var save = try fixture("v1-built.sav"), s = save.session
        let probe = s.state.probes[1].id
        s.state.stage = Cycler.builderStage
        s.state.rings.append(Ring(s.state.system.planets[1], born: s.step - 100))
        s.state.builderBack = s.step + 10
        try s.commit(.launch(Launch(direction: Vec2(1, 0), dv: 5, load: .light)), atStep: s.step + 3)
        try s.commit(.nudge(Nudge(probe: probe, deltaV: Vec2(1, 1), startStep: s.step + 2)))
        try s.commit(.aimGate(StationID(slot: 1), turn: 1))
        s.advance(steps: 1)
        try s.commit(.nudge(Nudge(probe: s.state.probes[2].id, deltaV: Vec2(1, 1), startStep: s.step + 2)))
        save.session = s
        save.table.followed = .init(frame: Cycler.dune, center: .zero, scale: 1)
        return try #require(JSONSerialization.jsonObject(with: SaveV4(save).json()) as? [String: Any])
    }

    /// The ways to every number, text and flag in `value`, and to every list. (Of a list, its first and last will do.)
    static func ways(_ value: Any, _ way: [AnyHashable] = []) -> [[AnyHashable]] {
        if let object = value as? [String: Any] { return object.keys.sorted().flatMap { ways(object[$0]!, way + [$0]) } }
        guard let list = value as? [Any] else { return [way] }
        return [way] + Set([0, list.count - 1]).filter { list.indices.contains($0) }.sorted().flatMap { ways(list[$0], way + [$0]) }
    }

    static func at(_ way: ArraySlice<AnyHashable>, in value: Any) -> Any {
        guard let first = way.first else { return value }
        if let key = first as? String { return at(way.dropFirst(), in: (value as! [String: Any])[key]!) }
        return at(way.dropFirst(), in: (value as! [Any])[first as! Int])
    }

    static func setting(_ way: ArraySlice<AnyHashable>, in value: Any, to new: Any) -> Any {
        guard let first = way.first else { return new }
        if let key = first as? String {
            var object = value as! [String: Any]
            object[key] = setting(way.dropFirst(), in: object[key]!, to: new)
            return object
        }
        var list = value as! [Any]
        list[first as! Int] = setting(way.dropFirst(), in: list[first as! Int], to: new)
        return list
    }

    static let oddNumbers: [Double] = [.nan, -.infinity, -1e300, -1e15, -1e9, -1e6, -1e3, -10, -1, -1e-10, -0.0, 0, 1e-300, 1e-10, 1e-6, 1e-3, 0.5, 1, 1.01, 10, 100,
                                       600, 1e3, 1e4, 1e5, 1e6, 1e9, 1e15, 1e300, .infinity]
    static let oddWholes = [Int.min, -(1 << 53), -10, -1, 0, 1, 5, 7, 60, 99, 100, 1000, 1_000_000, 1 << 53, Int.max]

    /// What to put in place of `value`.
    static func odd(for value: Any) -> [Any] {
        if let list = value as? [Any] {
            return [[Any]()] + (list.isEmpty ? [] : [100, 1000, 20_000].map { Array(repeating: list[0], count: $0) })
        }
        if let text = value as? String { return text.count == 16 ? oddNumbers.map { SaveBits.hex($0.bitPattern) } : ["?", "relay", "finite"] }
        if CFGetTypeID(value as CFTypeRef) == CFBooleanGetTypeID() { return [true, false] }
        return oddWholes
    }

    /// Plays a game a little, in every way the rules know, and saves it.
    func exercise(_ save: CyclerSave, _ what: String) throws {
        let clock = ContinuousClock(), start = clock.now
        var s = save.session, happened = 0
        s.advance(steps: 13)
        try s.commit(.launch(Launch(direction: s.heading(1), dv: 5)), atStep: s.step + 1)
        try s.commit(.launch(Launch(direction: s.heading(2), dv: 5, load: .builder)), atStep: s.step + 1)
        for probe in s.state.probes.prefix(2) { try s.commit(.nudge(Nudge(probe: probe.id, deltaV: Vec2(1, 0), startStep: s.step + 1))) }
        s.advance(steps: 13)
        happened = s.takeEvents().count
        if let probe = s.state.probes.last {
            var ahead = try #require(s.predictor(probe: probe.id))
            _ = s.state.readPath(try ahead.run(seconds: 1))
        }
        _ = try CyclerSave(session: s, table: save.table).encoded()
        #expect(happened < 20_000 && clock.now - start < .seconds(10), "\(what): \(happened) events in \(clock.now - start)")
    }

    /// Every field there is, with every odd thing in it: refused, or a game that can be played.
    @Test(.timeLimit(.minutes(3)), arguments: ["app", "asked", "config", "rules", "system", "world"]) func everyFieldSpoiledIsRefusedOrPlays(section: String) throws {
        let tree = try Self.spoilable()
        var refused = 0, played = 0
        for way in Self.ways(tree[section]!, [section]) {
            for value in Self.odd(for: Self.at(way[...], in: tree)) {
                let data = try sealed(JSONSerialization.data(withJSONObject: Self.setting(way[...], in: tree, to: value)))
                guard let save = try? CyclerSave(data: data) else {
                    refused += 1
                    continue
                }
                played += 1
                try exercise(save, "\(way)")
            }
        }
        // (a view that makes no sense is no reason to lose a game: it is only not gone back to)
        #expect(played > 20 && (refused > 5 || section == "app"), "\(section): \(played) played, \(refused) refused")
    }

    /// Every number of the config and the rules at once at the least the loader lets by, and at the most.
    @Test(arguments: [true, false]) func everythingAtTheEdgeOfWhatIsLetByPlays(isLeast: Bool) throws {
        let tree = try Self.spoilable()
        var edge: Any = tree
        for way in Self.ways(tree["config"]!, ["config"]) + Self.ways(tree["rules"]!, ["rules"]) {
            guard let text = Self.at(way[...], in: tree) as? String, text.count == 16 else { continue }
            let hexes = Self.oddNumbers.map { SaveBits.hex($0.bitPattern) }
            let last = (isLeast ? hexes : hexes.reversed()).first { hex in
                (try? CyclerSave(data: sealed(JSONSerialization.data(withJSONObject: Self.setting(way[...], in: tree, to: hex))))) != nil
            }
            edge = Self.setting(way[...], in: edge, to: try #require(last, "\(way)"))
        }
        try exercise(CyclerSave(data: sealed(JSONSerialization.data(withJSONObject: edge))), "the edge")
    }

    /// Files that once hung or ended the app: whole, and refused.
    @Test(arguments: [
        ["config.slotGrow": 1, "rules.goal": 1e-10, "rules.banked": 1e10], ["config.slotGrow": 1 + 1e-9, "rules.goal": 1e-300, "rules.banked": 1],
        ["rules.goal": 1e-10], ["config.cargoCap": 0], ["config.cargoCap": 1e-10], ["config.cargoCap": -1], ["config.probeTank": 0], ["config.seedTank": 0],
        ["config.aimTimeScale": -10], ["config.aimTimeScale": 1e9], ["config.nudgeTimeScale": -10], ["config.nudgeTimeScale": 1e9], ["config.speed": -1],
        ["config.skimPace": 0], ["config.maxLaunchDv": 0], ["config.maxNudgeDv": 0], ["config.skimRadius": 0], ["config.gateRadius": 1e9],
    ] as [[String: Double]]) func whatCouldTrapOrHangIsRefused(values: [String: Double]) throws {
        var tree: Any = try Self.spoilable()
        for (name, value) in values {
            tree = Self.setting(name.split(separator: ".").map { AnyHashable(String($0)) }[...], in: tree, to: SaveBits.hex(value.bitPattern))
        }
        let data = try sealed(JSONSerialization.data(withJSONObject: tree))
        #expect(throws: CyclerSaveError.self) { try CyclerSave(data: data) }
    }

    @Test func thousandsOfCoolingSlotsAreRefusedAndManyGoAtOnce() throws {
        let tree = try Self.spoilable()
        func load(_ count: Int) throws -> CyclerSave {
            try CyclerSave(data: sealed(JSONSerialization.data(withJSONObject: Self.setting(["rules", "cooling"], in: tree, to: Array(repeating: 0, count: count)))))
        }
        #expect(throws: CyclerSaveError.self) { try load(50_000) }
        var s = try load(1000).session
        s.stepOnce()
        #expect(s.state.cooling.isEmpty)
    }

    /// The rules themselves end, whatever the numbers: no file is needed for that to matter.
    @Test func slotsThatCostNothingDontHangAStep() {
        var config = CyclerConfig()
        config.slotGrow = 1
        var s = CyclerSession(config: config)
        (s.state.goal, s.state.banked) = (1e-10, 1e10)
        s.advance(steps: 3)
        #expect(s.state.slots == config.maxProbes && s.takeEvents().count < 5000)
    }

    // MARK: Long games

    /// Nobody's log grows for ever, and trimming it changes nothing that is still to come.
    @Test func theLogOfWhatIsDoneIsBounded() throws {
        var s = CyclerSession(), untrimmed = s, most = 0
        for k in 0..<400 {
            let action = CyclerAction.launch(Launch(direction: s.heading(Double(k)), dv: 6))
            try s.commit(action, atStep: s.step + 40)
            try untrimmed.commit(action, atStep: s.step + 40)
            s.advance(steps: 10)
            untrimmed.advance(steps: 10)
            s.trimLog(keeping: 20)
            most = max(most, s.log.count)
        }
        #expect(most <= 46 && untrimmed.log.count == 400)
        #expect(Array(s.log.suffix(20)) == Array(untrimmed.log.suffix(20)))
        s.advance(steps: 50)
        untrimmed.advance(steps: 50)
        expectSame(s, untrimmed)
    }

    /// A hundred years of play without a pause, at 120 steps a second. Angles
    /// have then grown to about 1e9 rad, whose last bit is 1.2e-7: at the edge
    /// of the system, 1e-4 units, where a planet moves 0.2 a step and more.
    @Test func aHundredYearsOnTheSystemStillRunsSmoothly() throws {
        let years = 100 * 365 * 86_400 * 120
        for planet in CyclerSystem.classic.planets {
            var last = planet.rail.state(atStep: years, dt: dt).position
            let stride = planet.rail.radius * planet.rail.angularSpeed * dt
            for step in (years + 1)...(years + 500) {
                let at = planet.rail.state(atStep: step, dt: dt).position
                #expect(abs((at - last).length - stride) < 1e-3)
                last = at
            }
        }
        // The same game then as now, but for where everything is: made by hand, saved, and played.
        var s = CyclerSession()
        s.world = try World(resuming: s.world.bodies, at: years, config: s.world.config, pendingInputs: [], burning: [])
        s.state.flow.second = years / 120
        s.advance(steps: 1)
        for k in 0..<3 { try s.launch(2 * Double(k), 6) }
        s.advance(steps: 1200)
        #expect(!s.state.probes.isEmpty && s.state.flow.second == s.step / 120)
        var ahead = try #require(s.predictor(probe: s.state.probes[0].id))
        let road = try ahead.run(seconds: 20)
        var read = try again(s).session
        expectFlown(road, by: &read)
        // (comets still come, too: one every minute or so)
        read.advance(steps: 9600)
        #expect(read.state.comet.number > 1_000_000)
        s.advance(steps: read.step - s.step)
        expectSame(read, s)
    }

    /// Logs size and timing only; never gates.
    @Test func whatASaveCosts() throws {
        let clock = ContinuousClock(), start = try Self.play(steps: 12_000), save = CyclerSave(session: start), data = try save.encoded()
        var write = Duration.seconds(1e6), read = write, step = write, stepAfterCopy = write, s = start
        for _ in 0..<20 {
            write = min(write, try clock.measure { _ = try save.encoded() })
            read = min(read, try clock.measure { _ = try CyclerSave(data: data) })
            step = min(step, clock.measure { s.stepOnce() })
            // A copy costs nothing until the game goes on, and then what the step touches.
            var copy: CyclerSave?
            stepAfterCopy = min(stepAfterCopy, clock.measure {
                copy = CyclerSave(session: s)
                s.stepOnce()
            })
            #expect(copy != nil)
        }
        print("benchmark: a save with \(start.state.probes.count) probes and \(start.state.stations.count) stations: \(data.count) bytes; written \(write), read \(read)")
        print("benchmark: a step \(step); taking a copy and a step \(stepAfterCopy)")
    }
}
