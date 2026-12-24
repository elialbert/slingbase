import CyclerCore
import Foundation
import SlingCore
import Testing
@testable import Slingbase

/// A game kept on disk, and opened again as a new launch of the app would (0026).
@MainActor
final class CyclerSaveTests {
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
        #expect(p.game.choose(.gate))
        p.frames(40)
        let home = p.scene.framingForTesting.home
        keep(p)
        p.scene.leave()
        p.scene.keeper?.settle()

        var again = try reopen()
        expectSame(again, p)
        #expect(!again.game.state.stations.isEmpty && !again.game.state.probes.isEmpty && again.game.state.stage == 5)
        #expect(again.game.chosen == .gate)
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
        #expect(p.game.state.comet.number >= 0 || Comet.present(at: p.game.now * p.game.dt, config: p.game.state.config) == nil)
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
        p.scene.follow(Cycler.dune)
        p.frames(90)
        keep(p)
        p.scene.leave()
        p.scene.keeper?.settle()
        #expect(try reopen().scene.frameCamera.frame == Cycler.dune)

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

    // MARK: Costs

    /// Everything built: nine probes, two relays and a gate. Logs timing only; never gates.
    @Test func whatTheMainThreadPays() throws {
        let built = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../fixtures/cycler/saves/v1-built.sav").standardizedFileURL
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
