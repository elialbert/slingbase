import CyclerCore
import Foundation
import SlingCore
import Testing
@testable import Slingbase

/// A game kept on disk, and opened again as a new launch of the app would (0026).
@MainActor
final class CyclerSaveTests {
    static let dune = CyclerSystem.classic.planets[1].id
    let files = CyclerSaveFiles(folder: URL.temporaryDirectory.appending(path: "saves-\(UUID().uuidString)", directoryHint: .isDirectory))

    deinit { try? FileManager.default.removeItem(at: files.folder) }

    /// Keeps `p`'s game from now on.
    @discardableResult
    func keep(_ p: CyclerPlayer) -> CyclerKeeper {
        let keeper = CyclerKeeper(files: files)
        p.scene.keeper = keeper
        return keeper
    }

    /// The app, opened again: everything made anew from what is on disk.
    func reopen() throws -> CyclerPlayer {
        let (save, keeper) = CyclerKeeper.open(files)
        let scene = CyclerScene(try #require(save, "there is no game on disk"))
        scene.keeper = keeper
        return CyclerPlayer(scene: scene)
    }

    func expectSame(_ a: CyclerPlayer, _ b: CyclerPlayer, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(a.game.session.step == b.game.session.step, sourceLocation: sourceLocation)
        #expect(a.game.state == b.game.state, sourceLocation: sourceLocation)
        #expect(a.game.session.world.bodies == b.game.session.world.bodies, sourceLocation: sourceLocation)
    }

    var names: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: files.folder.path)) ?? []).sorted() }

    // MARK: Coming back

    @Test func aRelaunchGoesOnFromWhereItWas() async throws {
        var p = CyclerPlayer.staged()
        _ = try await p.build(.relay)
        p.scene.zoom(by: 1.4, about: Vec2(30, 40))
        p.scene.pan(by: Vec2(-25, 60))
        #expect(p.game.choose(.seed(.gate)))
        p.frames(40)
        let home = p.scene.framingForTesting.home
        keep(p)
        p.scene.leave()
        p.scene.keeper?.settle()

        var again = try reopen()
        expectSame(again, p)
        #expect(!again.game.state.stations.isEmpty && !again.game.state.probes.isEmpty && again.game.state.stage == Cycler.stages.count)
        #expect(again.game.chosen == .seed(.gate))
        #expect(again.game.picked == nil && again.game.aim == nil)
        #expect(again.scene.framingForTesting.home == home)
        #expect(again.scene.frameCamera == FrameCamera(frame: home.frame, camera: home.view))
        // And the same from there on, however different the frames.
        var ours = again.game.session, theirs = p.game.session
        ours.advance(steps: 2000)
        theirs.advance(steps: 2000)
        #expect(ours.world == theirs.world && ours.state == theirs.state)
        // It is drawn, and moves.
        let step = again.game.session.step
        again.frames(60)
        #expect((step + 100...step + 130).contains(again.game.session.step))
        #expect(again.camera == home.view)
    }

    /// The picture is of the moment it was left at: nothing is a step or more from where it was.
    @Test func thePictureIsWhereItWasLeft() throws {
        let p = CyclerPlayer.flying()
        keep(p)
        p.scene.leave()
        p.scene.keeper?.settle()
        let again = try reopen()
        for probe in p.game.state.probes {
            let step = try #require(p.game.session.world.body(probe.id)).velocity.length * p.game.dt
            #expect((try #require(again.game.place(probe.id)) - #require(p.game.place(probe.id))).length <= step * 1.01)
        }
        #expect((again.tide - p.tide).length < 1)
    }

    /// However long it was closed, it is as if it hadn't been; and nothing that happened before is told again.
    @Test func theTimeAwayIsNotPlayed() throws {
        var p = CyclerPlayer.flying(then: 60)
        #expect(p.game.state.comet.number >= 0 || Comet.present(at: p.game.now * p.game.dt, config: p.game.state.config, system: p.game.system) == nil)
        keep(p)
        p.frames(1)
        p.scene.leave()
        p.scene.keeper?.settle()
        var again = try reopen(), told: [CyclerEvent] = []
        again.scene.onEvent = { told.append($0) }
        let step = again.game.session.step
        #expect(step == p.game.session.step)
        again.frames(1, every: 0)
        #expect(told.isEmpty && again.game.session.step == step)
        again.frames(1, every: 86_400)
        #expect(again.game.session.step - step <= 12)
        #expect(!told.contains { if case .comet = $0 { true } else if case .stage = $0 { true } else if case .slot = $0 { true } else { false } })
    }

    @Test func aFollowedPlanetIsFollowedAgainAndALostProbeIsNot() throws {
        var p = CyclerPlayer.flying()
        p.scene.pan(by: Vec2(40, 10))
        let star = p.scene.framingForTesting.home
        p.scene.follow(Self.dune)
        p.frames(90)
        keep(p)
        p.scene.leave()
        p.scene.keeper?.settle()
        #expect(try reopen().scene.frameCamera.frame == Self.dune)

        // A probe is, for as long as it is there. (Here the save says so of one that isn't: no build's does, but it does no harm.)
        p.scene.follow(p.first)
        p.frames(90)
        var save = p.scene.save
        #expect(CyclerScene(save).frameCamera.frame == p.first)
        save.table.followed?.frame = BodyID(5000)
        #expect(CyclerScene(save).framingForTesting.home == star)
    }

    /// The opening view goes by the screen until the player chooses one: that isn't a choice.
    @Test func aViewNeverChosenIsStillTheOpeningOne() throws {
        var p = CyclerPlayer()
        p.frames(5)
        #expect(p.scene.save.table.home == nil)
        let wide = CyclerScene(p.scene.save, size: CGSize(width: 844, height: 390))
        #expect(wide.frameCamera.camera == CyclerScene(size: CGSize(width: 844, height: 390)).frameCamera.camera)
    }

    // MARK: Whatever a finger was doing

    @Test(arguments: [true, false]) func killedMidPullNothingIsLaunched(hasNotice: Bool) async throws {
        var p = CyclerPlayer.flying()
        let keeper = keep(p)
        try await p.aim(Vec2(70, -20))
        #expect(p.game.aim?.shown != nil)
        if hasNotice { p.scene.leave() } else { while keeper.count == 0 { p.frames(1) } }
        keeper.settle()
        let probes = p.game.state.probes.count
        var again = try reopen()
        #expect(again.game.aim == nil && again.game.picked == nil && again.launches.isEmpty)
        again.frames(60)
        #expect(again.game.state.probes.count == probes && again.launches.isEmpty)
    }

    @Test(arguments: [true, false]) func killedWithAButtonHeldNothingIsDone(hasNotice: Bool) throws {
        var p = CyclerPlayer.flying()
        p.pick(p.first)
        p.down(p.pill(.retire))
        p.frames(3)
        #expect(p.scene.isOnPillButton)
        if hasNotice {
            keep(p)
            p.scene.leave()
        } else {
            keep(p).keep(p.scene.save)
        }
        p.scene.keeper?.settle()
        var again = try reopen()
        #expect(again.game.picked == nil && !again.scene.isOnPillButton)
        again.frames(120)
        #expect(again.game.state.probes.map(\.id) == p.game.state.probes.map(\.id) && again.launches.isEmpty)
    }

    // MARK: A crash

    /// No notice at all: what the player did is there, and at most five seconds of the rest is lost.
    @Test func aCrashLosesNoActionAndLittlePlay() async throws {
        var p = CyclerPlayer.flying()
        let keeper = keep(p)
        for _ in 0..<700 {
            p.frames(1)
            guard keeper.count > 0 else { continue }
            keeper.settle()
            #expect(p.game.session.step - (try reopen()).game.session.step <= Int(CyclerKeeper.every * 120) + 3)
            break
        }
        #expect(keeper.count == 1)

        // A launch let go of leaves a moment later: it is in the save before it has.
        try await p.aim(Vec2(70, -20))
        let before = keeper.count
        p.up(try #require(p.game.aim?.finger))
        let launch = try #require(p.launches.last)
        p.frames(1, every: 0)
        #expect(keeper.count == before + 1)
        keeper.settle()
        #expect(launch.step > p.game.session.step)
        var again = try reopen()
        #expect(again.launches == [launch])
        again.frames(30)
        #expect(again.game.state.probes.count == p.game.state.probes.count + 1)

        // And so is each of the pill's buttons.
        for id in [p.first] {
            let before = keeper.count
            p.game.retire(id)
            p.frames(1, every: 0)
            #expect(keeper.count == before + 1)
        }
        p.frames(1)
        #expect(keeper.count == before + 2)
    }

    // MARK: The disk

    @Test func aBadSaveGivesWayToTheOneBefore() throws {
        var p = CyclerPlayer.flying()
        try files.write(p.scene.save)
        let first = p.game.session.step
        p.frames(30)
        try files.write(p.scene.save)
        #expect(names == ["game.sav", "game.sav.prev"])
        #expect(try files.load()?.session.step == p.game.session.step)

        // Torn: half of it is there.
        let whole = try Data(contentsOf: files.newest)
        try whole.prefix(whole.count / 2).write(to: files.newest)
        #expect(try files.load()?.session.step == first)
        #expect(names.count == 2 && names.contains { $0.hasPrefix("game.sav.unreadable.") })
        // It is played on, and saved, and the torn one is still there.
        try files.write(p.scene.save)
        #expect(names.filter { !$0.contains("unreadable") } == ["game.sav", "game.sav.prev"] && names.count == 3)

        // Both bad: a fresh game, and every one of them kept as it was.
        try Data("not a game".utf8).write(to: files.newest)
        try Data().write(to: files.previous)
        #expect(try files.load() == nil)
        let kept = try names.map { try Data(contentsOf: files.folder.appending(path: $0)) }
        #expect(kept.count == 3 && Set(kept) == [Data("not a game".utf8), Data(), whole.prefix(whole.count / 2)])
        #expect(CyclerKeeper.open(files).keeper != nil)
        try files.write(p.scene.save)
        #expect(names.count == 4)
    }

    /// Killed while writing: what was begun is ignored, and is no hindrance to the next.
    @Test func aSaveNeverFinishedLeavesTheLastOne() throws {
        let p = CyclerPlayer.flying()
        try files.write(p.scene.save)
        try Data("cycler-sa".utf8).write(to: files.folder.appending(path: "game.sav.new"))
        try Data("cycler-sa".utf8).write(to: files.folder.appending(path: "game.sav.prev.new"))
        #expect(try files.load()?.session.step == p.game.session.step)
        try files.write(p.scene.save)
        #expect(names == ["game.sav", "game.sav.prev"])
    }

    /// Another game can take this one's place, and this one is kept.
    @Test func startingOverMovesTheGameAside() throws {
        let p = CyclerPlayer.flying()
        try files.write(p.scene.save)
        try files.write(p.scene.save)
        try files.setAside(as: "replaced")
        #expect(try files.load() == nil)
        #expect(names.count == 2 && names.allSatisfy { $0.contains(".replaced.") })
        let old = try #require(names.first)
        #expect(try CyclerSave(data: Data(contentsOf: files.folder.appending(path: old))).session.state == p.game.state)
    }

    /// In the phone's backups, and readable before it is first unlocked.
    @Test func itIsKeptWhereBackupsReach() throws {
        #expect(CyclerSaveFiles.standard.folder.path.contains("/Library/Application Support/"))
        try files.write(CyclerPlayer().scene.save)
        #expect(try files.newest.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup != true)
    }

    @Test func demosAndTestsLeaveTheGameAlone() {
        func keeps(_ arguments: String...) -> Bool { CyclerKeeper.keepsGame(arguments: ["Slingbase"] + arguments, isTesting: false) }
        #expect(keeps())
        #expect(keeps("-NSDoubleLocalizedStrings", "YES"))
        #expect(keeps("-SBFresh", "YES"))
        #expect(!keeps("-SBSlots", "10"))
        #expect(!keeps("-SBFresh", "YES", "-SBSkip", "40"))
        #expect(keeps("-SBSkip", "40", "-SBSave", "YES"))
        #expect(!keeps("-SBSave", "NO"))
        #expect(!CyclerKeeper.keepsGame(arguments: ["Slingbase"], isTesting: true))
        #expect(CyclerKeeper.open().keeper == nil, "this very launch")
    }

    // MARK: Files that can't be read now

    /// `text` with the first line a whole save has, as `version`.
    static func sealed(_ body: Data, version: Int = CyclerSave.version) -> Data {
        let sum = body.reduce(UInt64(0xcbf2_9ce4_8422_2325)) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
        return Data("cycler-save \(version) \(String(format: "%016llx", sum))\n".utf8) + body
    }

    /// What is played when the game there is can't be read: a fresh one, that leaves everything on disk as it was.
    func expectLeftAlone(sourceLocation: SourceLocation = #_sourceLocation) throws {
        let before = names
        #expect(throws: (any Error).self, sourceLocation: sourceLocation) { try files.load() }
        let (save, keeper) = CyclerKeeper.open(files)
        #expect(save == nil && keeper == nil, sourceLocation: sourceLocation)
        var p = CyclerPlayer()
        p.scene.keeper = keeper
        p.frames(400)
        p.scene.leave()
        #expect(names == before, sourceLocation: sourceLocation)
    }

    @Test func aNewerBuildsSaveIsLeftForThatBuild() throws {
        let p = CyclerPlayer.flying()
        try files.write(p.scene.save)
        try files.write(p.scene.save)
        let newer = Self.sealed(Data(#"{"what":"later"}"#.utf8), version: CyclerSave.version + 1)
        try newer.write(to: files.newest)
        let older = try Data(contentsOf: files.previous)
        // (not even the previous one is played: it would be saved over the newer)
        try expectLeftAlone()
        #expect(try Data(contentsOf: files.newest) == newer && Data(contentsOf: files.previous) == older)
        try newer.write(to: files.previous)
        try expectLeftAlone()
        #expect(try Data(contentsOf: files.newest) == newer && Data(contentsOf: files.previous) == newer)

        // A bad one is moved aside even so, and the newer one behind it is left.
        try Data("not a game".utf8).write(to: files.newest)
        #expect(throws: CyclerSaveError.newer(version: CyclerSave.version + 1)) { try files.load() }
        #expect(names.count == 2 && names.contains("game.sav.prev"))
        try expectLeftAlone()
        #expect(try Data(contentsOf: files.previous) == newer)
    }

    /// As on a phone not unlocked since it was started: the file is there, can be moved, and can't be read.
    @Test(arguments: ["game.sav", "game.sav.prev"]) func aSaveTheSystemWontGiveIsLeftAndPlayedLater(name: String) throws {
        let p = CyclerPlayer.flying(), file = files.folder.appending(path: name)
        try files.write(p.scene.save)
        try files.write(p.scene.save)
        if file == files.previous { try FileManager.default.removeItem(at: files.newest) }
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        try expectLeftAlone()
        // Unlocked.
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        #expect(try reopen().game.session.step == p.game.session.step)
    }

    /// Any other trouble with reading it, too; here, that it is a folder.
    @Test func whateverElseIsInTheWayIsLeft() throws {
        try FileManager.default.createDirectory(at: files.newest, withIntermediateDirectories: true)
        try expectLeftAlone()
        #expect(names == ["game.sav"])
    }

    // MARK: Whole files that say absurd things

    static func ways(_ value: Any, _ way: [AnyHashable] = []) -> [[AnyHashable]] {
        if let object = value as? [String: Any] { return object.keys.sorted().flatMap { ways(object[$0]!, way + [$0]) } }
        if let list = value as? [Any] { return list.isEmpty ? [] : ways(list[0], way + [0]) }
        return [way]
    }
    static func at(_ way: ArraySlice<AnyHashable>, in value: Any) -> Any {
        guard let first = way.first else { return value }
        return at(way.dropFirst(), in: (first as? String).map { (value as! [String: Any])[$0]! } ?? (value as! [Any])[first as! Int])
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
    static let odd: [Double] = [-1e15, -1e9, -1e6, -1e3, -10, -1, 0, 1e-300, 1e-10, 1e-6, 1e-3, 1, 1.01, 10, 100, 600, 1e3, 1e4, 1e5, 1e6, 1e9, 1e15, .infinity]
    static let oddWholes = [-(1 << 53), -1, 0, 1, 5, 99, 100, 1000, 1_000_000, 1 << 53]

    static func built() throws -> [String: Any] {
        // (of this build's version: what is spoiled is sealed as one)
        let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../fixtures/cycler/saves/v\(CyclerSave.version)-built.sav").standardizedFileURL
        let data = try Data(contentsOf: file), start = try #require(data.firstIndex(of: 10)) + 1
        return try #require(JSONSerialization.jsonObject(with: data[start...]) as? [String: Any])
    }

    static func save(_ tree: Any) throws -> CyclerSave { try CyclerSave(data: sealed(JSONSerialization.data(withJSONObject: tree))) }

    /// The least and the most the loader lets by in the field at `way`.
    static func edges(_ way: [AnyHashable], in tree: [String: Any]) -> [Any] {
        let value = at(way[...], in: tree), all: [Any]
        if let text = value as? String {
            guard text.count == 16 else { return [] }
            all = odd.map { String(format: "%016llx", $0.bitPattern) }
        } else {
            guard CFGetTypeID(value as CFTypeRef) != CFBooleanGetTypeID() else { return [] }
            all = oddWholes
        }
        func isLetBy(_ value: Any) -> Bool { (try? save(setting(way[...], in: tree, to: value))) != nil }
        return [all.first(where: isLetBy), all.last(where: isLetBy)].compactMap { $0 }
    }

    /// Frames, with everything the picture has in it: a probe, a gate and Tide in hand, and a pull on each.
    func exercise(_ save: CyclerSave, _ what: String) {
        let clock = ContinuousClock(), start = clock.now
        var p = CyclerPlayer(scene: CyclerScene(save))
        p.frames(3)
        let things = [p.game.state.probes.first.map { CyclerThing.probe($0.id) }, p.game.state.stations.first { $0.kind == .gate }.map { .station($0.id) },
                      p.game.state.stations.first { $0.kind == .relay }.map { .station($0.id) }, .tide]
        for thing in things.compactMap({ $0 }) {
            p.game.pick(thing)
            p.frames(2)
            p.down(Vec2(0, 200))
            p.move(Vec2(70, 150))
            p.frames(2, every: 0.1)
            p.up(Vec2(70, 150))
            p.frames(1)
        }
        for probe in p.game.state.probes { _ = CyclerVoice.describe(probe, p.game.state.config) }
        for station in p.game.state.stations { _ = CyclerVoice.describe(station) }
        #expect(clock.now - start < .seconds(10), "\(what) took \(clock.now - start)")
    }

    /// A game in the endgame opens, is drawn and can be pulled on, with the builder in flight and when it is finished.
    @Test(arguments: ["v3-endgame", "v3-finished"]) func anEndgameIsDrawn(name: String) throws {
        let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../fixtures/cycler/saves/\(name).sav").standardizedFileURL
        let save = try CyclerSave(data: Data(contentsOf: file))
        #expect(!save.session.state.rings.isEmpty)
        exercise(save, name)
        var p = CyclerPlayer(scene: CyclerScene(save))
        let next = p.game.state.nextID
        if let builder = p.game.state.probes.first(where: \.isBuilder) { p.game.pick(.probe(builder.id)) }
        p.frames(1500)
        #expect(p.game.state.finished == save.session.state.finished)
        guard p.game.state.finished != nil else { return }
        // Tide has nothing to give any more.
        #expect(!p.game.canLaunch && p.game.state.nextID == next)
    }

    /// Whatever the loader lets by can be drawn and played with a finger, a field at a time and all at once.
    @Test(.timeLimit(.minutes(5)), arguments: ["config", "rules", "system", "world"]) func everyFieldAtTheEdgeOfWhatIsLetByIsDrawn(section: String) throws {
        let tree = try Self.built()
        var least: Any = tree, most: Any = tree, tried = 0
        for way in Self.ways(tree[section]!, [section]) {
            let edges = Self.edges(way, in: tree)
            for edge in edges {
                exercise(try Self.save(Self.setting(way[...], in: tree, to: edge)), "\(way): \(edge)")
                tried += 1
            }
            if edges.count == 2, edges[0] is String {
                least = Self.setting(way[...], in: least, to: edges[0])
                most = Self.setting(way[...], in: most, to: edges[1])
            }
        }
        #expect(tried > 20)
        // (whole numbers go together: a step with a probe's birth. The rest are each their own.)
        guard section != "world" else { return }
        exercise(try Self.save(least), "all at the least")
        exercise(try Self.save(most), "all at the most")
    }

    /// The live code by itself, whatever it is given.
    @Test func thePictureAndTheClockTakeAnyNumber() {
        for load in [Double.nan, .infinity, -.infinity, 1e300, -5, 0, 0.5, 1] { _ = WakeColors.attuned[load] }
        #expect(WakeColors.attuned[.infinity] == WakeColors.attuned[1] && WakeColors.attuned[.nan] == WakeColors.attuned[0])
        #expect([2.4, 2.5, 99, -3, .nan].map { Int(showing: $0, in: 0...16) } == [2, 3, 16, 0, 0])
        #expect(Int(showing: 1234.5) == 1235 && Int(showing: 1e300) == 1_000_000_000_000)
        for want in [-10, 1e9, .nan, .infinity] {
            var clock = CyclerClock()
            for _ in 0..<50 {
                let ran = clock.advance(seconds: 0.1, toward: want, dt: 1.0 / 120)
                #expect((0...1201).contains(ran.steps))
            }
        }
        for scale in [-10, 1e9] {
            var config = CyclerConfig()
            config.aimTimeScale = scale
            var p = CyclerPlayer(config: config)
            p.down(p.tide)
            p.move(p.tide + Vec2(70, -20))
            #expect(p.game.aim != nil)
            p.frames(4, every: 0.02)
        }
        let circle = CircleNode(.white, width: 1, z: 0)
        for radius in [Double.nan, .infinity, 0, -1, 1e9, 20] { circle.show(.zero, radius: radius, .dashes(3, 7)) }
        #expect(!circle.node.isHidden)
    }

    // MARK: Costs

    /// Everything built: nine probes, two relays and a gate. Logs timing only; never gates.
    @Test func whatTheMainThreadPays() throws {
        let built = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../fixtures/cycler/saves/v2-built.sav").standardizedFileURL
        var p = CyclerPlayer(scene: CyclerScene(try CyclerSave(data: Data(contentsOf: built))))
        #expect(p.game.state.probes.count == 9 && p.game.state.stations.count == 3)
        p.frames(60)
        let keeper = keep(p), clock = ContinuousClock()
        p.scene.keeper = nil
        var copy = Duration.seconds(1), plain = copy, saving = copy, sumPlain = Duration.zero, sumSaving = Duration.zero
        for _ in 0..<120 {
            let one = clock.measure { p.frames(1) }
            let hand = clock.measure { keeper.keep(p.scene.save) }
            // (the frame after a copy pays for what of it the game goes on to change)
            let other = clock.measure { p.frames(1) }
            keeper.settle()
            copy = min(copy, hand)
            plain = min(plain, one)
            saving = min(saving, other)
            sumPlain += one
            sumSaving += other
        }
        print("benchmark: taking a save and handing it over: \(copy); a frame \(plain) (mean \(sumPlain / 120)), the one after a save \(saving) (mean \(sumSaving / 120))")
        print("benchmark: the file: \(try Data(contentsOf: files.newest).count) bytes")
    }
}
