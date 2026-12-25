import CyclerCore
import Foundation
import SlingCore
import SpriteKit
import Synchronization
import Testing
@testable import Slingbase

/// Ending a game and beginning another in a new system (0027).
@MainActor
final class CyclerStartOverTests {
    let files = CyclerSaveFiles(folder: URL.temporaryDirectory.appending(path: "over-\(UUID().uuidString)", directoryHint: .isDirectory))
    deinit { try? FileManager.default.removeItem(at: files.folder) }

    /// A system of five planets, at once (making one takes a debug build seconds).
    nonisolated static func generated() -> CyclerSystem {
        let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../fixtures/cycler/saves/v2-generated.sav").standardizedFileURL
        return try! CyclerSave(data: Data(contentsOf: file)).session.state.system
    }

    nonisolated static func next() -> CyclerSave { CyclerSave(session: CyclerSession(system: generated())) }

    var names: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: files.folder.path)) ?? []).sorted() }

    /// Tide in hand, and its pill all the way up.
    static func onTide(_ p: inout CyclerPlayer) {
        p.game.pick(.tide)
        p.frames(30)
    }

    static func button(_ p: CyclerPlayer) -> Vec2 { p.scene.pill.place(of: .startOver)! }

    /// Frames of whatever scene there is, until `done`.
    func play(_ games: CyclerGames, clock: inout Double, until done: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while !done() {
            try #require(ContinuousClock.now < deadline, "it never came")
            clock += 1.0 / 60
            games.scene.update(clock)
            try await Task.sleep(for: .milliseconds(1))
        }
    }

    // MARK: The button

    @Test func itIsAtTheFarEndOfTidesPillAlone() {
        for (player, count) in [(CyclerPlayer(), 2), (CyclerPlayer.staged(), 6)] {
            var p = player
            Self.onTide(&p)
            #expect(p.scene.pill.buttons.count == count && p.scene.pill.buttons.last == .startOver)
            // Room for each: none on another, or on the number at the left.
            let at = p.scene.pill.buttons.map { p.scene.pill.offset(of: $0)! }
            #expect(at.first == -p.scene.pill.outer && at.last == p.scene.pill.outer)
            #expect(zip(at, at.dropFirst()).allSatisfy { $1 - $0 >= 2 * CyclerPill.disc + 4 } && at[1] - CyclerPill.disc >= -p.scene.pill.halfWidth + 94)
        }
        let p = CyclerPlayer.flying()
        #expect(!CyclerPill.buttons(for: .probe(p.first), in: p.game.state).contains(.startOver))
    }

    /// Everything that isn't the whole hold: nothing happens, and the light and the clock come back.
    @Test(arguments: ["tap", "early", "slid off", "second finger", "app left"]) func anythingLessDoesNothing(way: String) {
        var p = CyclerPlayer.flying(), over = 0, wound = 0
        p.scene.onStartOver = { over += 1 }
        p.scene.onWindDown = { wound += 1 }
        Self.onTide(&p)
        let at = Self.button(p), probes = p.game.state.probes.map(\.id)
        p.down(at)
        p.frames(way == "tap" ? 4 : 80)     // (90 would do it)
        if way != "tap" {
            // It shows: darker, and slower.
            #expect(p.scene.curtain.dark > 0.45 && p.scene.pill.held(.startOver) > 0.8 && wound == 1)
            let step = p.game.session.step
            p.frames(1)
            #expect(p.game.session.step - step <= 1)
        }
        switch way {
        case "slid off": p.move(at + Vec2(0, 90))
        case "second finger": p.secondFinger(at + Vec2(-60, 200))
        case "app left": p.scene.leave()
        default: p.up(at)
        }
        p.frames(120)
        #expect(over == 0 && p.scene.curtain.dark == 0 && p.scene.curtain.act == .playing)
        #expect(p.game.state.probes.map(\.id) == probes && p.game.clock.rate > 0.99)
        if way == "second finger" { p.secondUp(at) }
        if way != "app left" { p.up(at) }
        p.frames(30)
        #expect(over == 0)
    }

    @Test func onlyTheWholeHoldDoesIt() {
        var p = CyclerPlayer(), over = 0
        p.scene.onStartOver = { over += 1 }
        Self.onTide(&p)
        p.down(Self.button(p))
        p.frames(87)
        #expect(over == 0)
        p.frames(6)
        #expect(over == 1 && p.scene.curtain.act == .leaving)
        // (once: however long the finger stays, and wherever it goes)
        p.frames(200)
        p.up(p.tide)
        p.frames(10)
        #expect(over == 1 && p.launches.isEmpty)
    }

    /// A pull that goes over the button is a pull.
    @Test func aPullNeverStartsOver() async throws {
        var p = CyclerPlayer(), over = 0
        p.scene.onStartOver = { over += 1 }
        Self.onTide(&p)
        let at = Self.button(p)
        p.down(p.tide)
        p.move(at)
        p.frames(200)
        #expect(over == 0 && p.scene.pill.held == 0 && p.scene.curtain.dark == 0)
        // From empty space, with Tide in hand, too.
        p.up(at)
        p.frames(30)
        Self.onTide(&p)
        p.down(Vec2(0, 250))
        p.move(at)
        p.frames(200)
        #expect(over == 0 && p.scene.curtain.dark == 0)
    }

    @Test func voiceOverAsksFirst() throws {
        var p = CyclerPlayer(), over = 0
        p.scene.onStartOver = { over += 1 }
        let view = SKView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        view.presentScene(p.scene)
        Self.onTide(&p)
        func element() throws -> LiveElement {
            try #require((p.scene.accessibilityElements as? [LiveElement])?.first { $0.accessibilityLabel == "Start over" })
        }
        let button = try element()
        #expect(button.accessibilityHint == "Hold to end this game and begin in a new system" && button.accessibilityValue == nil)
        #expect(button.accessibilityActivate())
        #expect(over == 0 && button.accessibilityValue == "Double-tap again to end this game")
        // Not at once, nor long after.
        let voice = try #require(p.scene.voiceForTesting)
        var now = ContinuousClock.now
        voice.now = { now }
        now += .seconds(0.2)
        _ = button.accessibilityActivate()
        #expect(over == 0)
        // (by the time of day, and not the game's: that stands still here)
        now += .seconds(11)
        #expect(button.accessibilityValue == nil)
        _ = button.accessibilityActivate()
        #expect(over == 0 && button.accessibilityValue != nil)
        now += .seconds(1)
        _ = button.accessibilityActivate()
        #expect(over == 1)
    }

    /// Locked, or in another app, however shortly: it asks anew.
    @Test func whatVoiceOverAskedIsForgottenWhenTheAppLeaves() throws {
        var p = CyclerPlayer(), over = 0
        p.scene.onStartOver = { over += 1 }
        let view = SKView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        view.presentScene(p.scene)
        Self.onTide(&p)
        let button = try #require((p.scene.accessibilityElements as? [LiveElement])?.first { $0.accessibilityLabel == "Start over" })
        let voice = try #require(p.scene.voiceForTesting)
        var now = ContinuousClock.now
        voice.now = { now }
        _ = button.accessibilityActivate()
        now += .seconds(1)
        p.scene.leave()
        #expect(button.accessibilityValue == nil)
        _ = button.accessibilityActivate()
        #expect(over == 0 && button.accessibilityValue != nil)
        now += .seconds(1)
        _ = button.accessibilityActivate()
        #expect(over == 1)
    }

    // MARK: The change

    @Test func theNextGameTakesItsPlace() async throws {
        var p = CyclerPlayer.flying()
        p.scene.zoom(by: 1.7, about: Vec2(30, 40))
        let old = p.scene, keeper = CyclerKeeper(files: files)
        // (heard, but by nobody)
        var cues: [CyclerCue] = []
        let feedback = CyclerFeedback(speaker: CyclerSpeaker(), haptics: CyclerHaptics(), sound: CyclerSound(note: { _ in }, buzz: { _ in }, pad: { _ in }))
        feedback.onCue = { cues.append($0) }
        feedback.touched()
        let games = CyclerGames(scene: old, keeper: keeper, feedback: feedback, make: Self.next)
        Self.onTide(&p)
        p.down(Self.button(p))
        p.frames(95)
        #expect(old.curtain.act == .leaving)
        var clock = p.clock
        let left = old.game.session.step

        // On disk before it is on screen: with the new scene here, there is nothing to wait for.
        try await play(games, clock: &clock) { games.scene !== old }
        #expect(try files.load()?.session.state.system == Self.generated())
        #expect(names == ["game.sav", "game.sav.last", "game.sav.prev"])
        let last = try CyclerSave(data: Data(contentsOf: files.last))
        #expect(last.session.state.system == .classic && last.session.step >= left && last.session.state.probes == old.game.state.probes)

        let new = games.scene
        #expect(new.game.system == Self.generated() && new.game.state.probes.isEmpty && new.game.session.step < 5)
        #expect(new.curtain.act == .arriving && new.curtain.dark == 1 && new.size == old.size)
        #expect(cues.contains(.dissolve) && cues.last == .deploy(gate: false, snapped: true))
        // The view is the opening one of its own system, whatever the last one's was.
        #expect(new.framingForTesting.home.frame == Cycler.star && new.save.table == .init())
        #expect(abs(new.frameCamera.camera.scale - 195 / Self.generated().across) < 1e-9)
        try await play(games, clock: &clock) { new.curtain.act == .playing }
        #expect(new.curtain.dark == 0)

        // The finger that did it is still down, and lifts here: that is nothing.
        new.fingersForTesting.up(ObjectIdentifier(CyclerPlayer.self), at: .zero, time: clock)
        #expect(new.game.picked == nil && new.game.session.log.isEmpty)

        // It is kept as any other, and can be left in turn: one last game, never two.
        #expect(new.keeper === keeper)
        new.leave()
        keeper.settle()
        #expect(try files.load()?.session.step == new.game.session.step)
        var q = CyclerPlayer(scene: new)
        Self.onTide(&q)
        q.down(Self.button(q))
        q.frames(95)
        clock = q.clock
        try await play(games, clock: &clock) { games.scene !== new }
        keeper.settle()
        #expect(names == ["game.sav", "game.sav.last", "game.sav.prev"])
        #expect(try CyclerSave(data: Data(contentsOf: files.last)).session.state.system == Self.generated())
    }

    /// What the disk is told to do in the middle of it all, on the queue that saves.
    final class Disk: Sendable {
        private let state = Mutex<(fails: String?, seen: [URL])>((nil, []))
        let gate = DispatchSemaphore(value: 0)
        /// The name of the file no game but the old one can be moved onto.
        var fails: String? {
            get { state.withLock { $0.fails } }
            set { state.withLock { $0.fails = newValue } }
        }
        /// Copies of the folder, each as a kill at that moment would leave it.
        var seen: [URL] { state.withLock { $0.seen } }

        func photograph(_ folder: URL) throws {
            let copy = folder.appendingPathExtension("\(seen.count)")
            try FileManager.default.copyItem(at: folder, to: copy)
            state.withLock { $0.seen.append(copy) }
        }

        deinit { for copy in seen { try? FileManager.default.removeItem(at: copy) } }
    }

    static func system(_ file: URL) throws -> CyclerSystem { try CyclerSave(data: Data(contentsOf: file)).session.state.system }

    /// A game of a third system, so that it can be told from the other two: the last game before the one that is left.
    nonisolated static func older() -> CyclerSave { CyclerSave(session: CyclerSession(system: third)) }
    /// (made once: it takes a debug build a while)
    nonisolated static let third = CyclerSystem.generated(seed: 3)

    /// The start-over button held to the end, in a game that goes on from `files`.
    func startedOver(_ files: CyclerSaveFiles) -> (games: CyclerGames, old: CyclerScene, keeper: CyclerKeeper, clock: Double) {
        var p = CyclerPlayer.flying()
        let keeper = CyclerKeeper(files: files), games = CyclerGames(scene: p.scene, keeper: keeper, feedback: nil, make: Self.next)
        Self.onTide(&p)
        p.down(Self.button(p))
        p.frames(95)
        return (games, p.scene, keeper, p.clock)
    }

    /// The disk is slow: until the new game is on it, the old one is the one on screen, however dark.
    @Test func theOldGameStaysUntilTheNewOneIsOnDisk() async throws {
        let disk = Disk()
        var slow = files
        slow.onStep = { [files] step in
            guard case let .move(from, to) = step, to == files.newest, try CyclerSave(data: Data(contentsOf: from)).session.state.system != .classic else { return }
            try disk.photograph(files.folder)
            disk.gate.wait()
        }
        let (games, old, _, start) = startedOver(slow)
        var clock = start
        defer { disk.gate.signal() }
        try await play(games, clock: &clock) { old.curtain.dark == 1 && !disk.seen.isEmpty }
        for _ in 0..<60 {
            clock += 1.0 / 60
            games.scene.update(clock)
            try await Task.sleep(for: .milliseconds(2))
        }
        #expect(games.scene === old && old.curtain.act == .leaving)
        // (left now, it must not save over what is on its way)
        old.leave()
        // Killed here, just before the move: the game on screen is the one that comes back.
        let killed = CyclerSaveFiles(folder: disk.seen[0])
        #expect(try killed.load()?.session.state.probes == old.game.state.probes)

        disk.gate.signal()
        try await play(games, clock: &clock) { games.scene !== old }
        #expect(try Self.system(files.newest) == Self.generated() && Self.system(files.last) == .classic)
    }

    /// It can't be saved: the old game goes on, on screen and on disk, and can be left later.
    @Test(arguments: ["game.sav", "read-only"]) func aStartOverThatCantBeSavedIsCalledOff(what: String) async throws {
        try files.startOver(leaving: Self.older(), with: CyclerPlayer.flying().scene.save)
        let disk = Disk(), folder = files.folder.path
        func allow(_ isAllowed: Bool) throws {
            if what == "read-only" {
                try FileManager.default.setAttributes([.posixPermissions: isAllowed ? 0o755 : 0o555], ofItemAtPath: folder)
            } else {
                disk.fails = isAllowed ? nil : what
            }
        }
        var bad = files
        bad.onStep = { step in
            guard case let .move(from, to) = step, to.lastPathComponent == disk.fails else { return }
            if try CyclerSave(data: Data(contentsOf: from)).session.state.system != .classic { throw CocoaError(.fileWriteOutOfSpace) }
        }
        try allow(false)
        defer { try? allow(true) }
        let (games, old, keeper, start) = startedOver(bad)
        var clock = start, denied = 0
        old.onHand = { if $0 == .deny { denied += 1 } }
        try await play(games, clock: &clock) { old.curtain.act != .leaving }
        try await play(games, clock: &clock) { old.curtain.act == .playing }
        #expect(games.scene === old && old.curtain.dark == 0 && old.keeper === keeper && denied == 1)
        let step = old.game.session.step
        for _ in 0..<30 {
            clock += 1.0 / 60
            old.update(clock)
        }
        #expect(old.game.session.step > step + 20)
        keeper.settle()
        #expect(names == ["game.sav", "game.sav.last", "game.sav.prev"])
        #expect(try Self.system(files.newest) == .classic && Self.system(files.last) == Self.older().session.state.system)

        // The disk is well again, and so is the button.
        try allow(true)
        old.leave()
        keeper.settle()
        #expect(try files.load()?.session.step == old.game.session.step)
        var p = CyclerPlayer(scene: old)
        p.up(p.tide)
        p.frames(10)
        Self.onTide(&p)
        p.down(Self.button(p))
        p.frames(95)
        clock = p.clock
        try await play(games, clock: &clock) { games.scene !== old }
        #expect(try Self.system(files.newest) == Self.generated() && Self.system(files.last) == .classic)
    }

    /// Fails the steps it is told to, counted from when it is told.
    final class Faults: Sendable {
        private let state = Mutex<(fails: Set<Int>, count: Int)?>(nil)
        func fail(_ steps: Set<Int>) { state.withLock { $0 = (steps, 0) } }
        /// How many there were; none fail any more.
        @discardableResult func stop() -> Int {
            state.withLock { state in
                defer { state = nil }
                return state?.count ?? 0
            }
        }
        func step() throws {
            let isFailing = state.withLock { state -> Bool in
                guard let now = state else { return false }
                state?.count += 1
                return now.fails.contains(now.count)
            }
            if isFailing { throw CocoaError(.fileWriteUnknown) }
        }
    }

    /// Every game there is in `folder`, whatever its file is called.
    static func games(in folder: URL) -> [CyclerSave] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).compactMap { try? CyclerSave(data: Data(contentsOf: $0)) }
    }

    /// Any step fails, by itself, with any other, or with all that come after it. Then the game that goes on is the one in
    /// `game.sav`, the one that was left is there, and nothing is lost by the next launch or the next start-over.
    @Test func whateverFailsTheDiskSaysWhichGameItIs() throws {
        let old = CyclerPlayer.flying().scene.save, new = Self.next(), older = Self.older(), faults = Faults(), disk = FileManager.default
        try disk.createDirectory(at: files.folder, withIntermediateDirectories: true)
        func run(_ fails: Set<Int>) throws -> (count: Int, isOver: Bool) {
            var files = CyclerSaveFiles(folder: self.files.folder.appending(path: "one", directoryHint: .isDirectory))
            defer { try? disk.removeItem(at: files.folder) }
            try files.startOver(leaving: older, with: old)
            files.onStep = { _ in try faults.step() }
            faults.fail(fails)
            let isOver = (try? files.startOver(leaving: old, with: new)) != nil, count = faults.stop()
            let played = isOver ? new : old, said = "\(fails.sorted()), over: \(isOver)"
            #expect(try CyclerSave(data: Data(contentsOf: files.newest)).session.state == played.session.state, "\(said)")
            #expect(Self.games(in: files.folder).contains { $0.session.state == old.session.state }, "\(said)")
            if !isOver { #expect(try CyclerSave(data: Data(contentsOf: files.last)).session.state == older.session.state, "\(said)") }
            // Straight on to another, or by way of a launch: the last game is the one that was left.
            let copy = files.folder.appendingPathExtension("too")
            try disk.copyItem(at: files.folder, to: copy)
            defer { try? disk.removeItem(at: copy) }
            let launched = CyclerSaveFiles(folder: copy)
            #expect(try launched.load()?.session.state == played.session.state, "\(said)")
            #expect(try CyclerSave(data: Data(contentsOf: launched.last)).session.state == (isOver ? old : older).session.state, "\(said)")
            try files.startOver(leaving: played, with: older)
            #expect(try CyclerSave(data: Data(contentsOf: files.last)).session.state == played.session.state, "\(said)")
            return (count, isOver)
        }
        let whole = try run([])
        #expect(whole.isOver && whole.count >= 10)
        var over = 0, off = 0
        for first in 0..<whole.count {
            for fails in [Set([first]), Set(first..<100)] + (first + 1..<whole.count).map({ [first, $0] }) {
                if try run(fails).isOver { over += 1 } else { off += 1 }
            }
        }
        #expect(over > 5 && off > 5)
    }

    /// The same with the scenes: the one on screen is the one a launch would open.
    @Test func whateverFailsTheScreenIsWhatTheDiskHolds() async throws {
        let faults = Faults()
        var bad = files
        bad.onStep = { _ in try faults.step() }
        func run(_ fails: Set<Int>) async throws -> (count: Int, isOver: Bool) {
            try? FileManager.default.removeItem(at: files.folder)
            try files.startOver(leaving: Self.older(), with: CyclerPlayer.flying().scene.save)
            let (games, old, keeper, start) = startedOver(bad)
            // (what was saved on the way here is done; the start-over itself waits for the main actor)
            keeper.settle()
            faults.fail(fails)
            var clock = start
            try await play(games, clock: &clock) { games.scene !== old || old.curtain.act != .leaving }
            keeper.settle()
            let count = faults.stop(), isOver = games.scene !== old, said = "\(fails.min() ?? -1) of \(fails.count), over: \(isOver)"
            #expect(try Self.system(files.newest) == games.scene.game.system, "\(said)")
            #expect(try files.load()?.session.state.system == games.scene.game.system, "\(said)")
            #expect(try Self.system(files.last) == (isOver ? .classic : Self.older().session.state.system), "\(said)")
            if isOver {
                #expect(try CyclerSave(data: Data(contentsOf: files.last)).session.state == old.game.state, "\(said)")
            } else {
                // (if the disk took nothing at all it has the same game a little earlier, and the next save makes up for it)
                old.leave()
                keeper.settle()
                #expect(try files.load()?.session.state == old.game.state, "\(said)")
            }
            return (count, isOver)
        }
        let whole = try await run([])
        #expect(whole.isOver && whole.count >= 10)
        var over = 0, off = 0
        for k in 0..<whole.count {
            for fails in [Set([k]), Set(k..<100)] {
                if try await run(fails).isOver { over += 1 } else { off += 1 }
            }
        }
        #expect(over > 3 && off > 3)
    }

    /// A pull that was in hand goes with the game: it isn't flung after the end.
    @Test func aPullInHandEndsWithTheGame() {
        var p = CyclerPlayer(), over = 0
        p.scene.onStartOver = { over += 1 }
        p.down(p.tide)
        p.move(p.tide + Vec2(-70, 60))
        p.frames(20)
        #expect(p.game.aim != nil)
        p.scene.act(.startOver)
        let end = p.game.session.step
        p.up(p.tide + Vec2(-70, 60))
        p.frames(30)
        #expect(over == 1 && p.game.aim == nil && p.launches.isEmpty && p.game.session.step == end)
    }

    /// Accepted between two frames, with the game at full speed: not one step more.
    @Test(arguments: [true, false]) func voiceOverEndsItWhereItStands(isSaved: Bool) async throws {
        var p = CyclerPlayer.flying()
        let faults = Faults(), old = p.scene, view = SKView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        view.presentScene(old)
        // (the view is only for VoiceOver's sake: left running it gives the scene frames of its own, on the wall
        // clock, whenever this test waits, and a game that has just been called off takes steps)
        view.isPaused = true
        var bad = files
        bad.onStep = { _ in try faults.step() }
        let keeper = CyclerKeeper(files: bad), games = CyclerGames(scene: old, keeper: keeper, feedback: nil, make: Self.next)
        Self.onTide(&p)
        let button = try #require((old.accessibilityElements as? [LiveElement])?.first { $0.accessibilityLabel == "Start over" })
        let voice = try #require(old.voiceForTesting)
        var now = ContinuousClock.now
        voice.now = { now }
        _ = button.accessibilityActivate()
        p.frames(10)
        #expect(p.game.clock.rate > 0.99)
        now += .seconds(1)
        let before = old.game.session.step
        _ = button.accessibilityActivate()
        let end = old.game.state
        #expect(old.curtain.act == .leaving)
        // (frames before the save is even asked for)
        p.frames(20)
        #expect(old.game.session.step == before && old.game.state == end)
        keeper.settle()
        if !isSaved { faults.fail(Set(0..<100)) }
        var clock = p.clock
        try await play(games, clock: &clock) { games.scene !== old || old.curtain.act != .leaving }
        #expect((games.scene !== old) == isSaved)
        if isSaved {
            let last = try CyclerSave(data: Data(contentsOf: files.last))
            #expect(last.session.step == before && last.session.state == end)
        } else {
            // Called off: it goes on from the very same step, with the next frames.
            #expect(old.game.session.step == before)
            clock += 1.0 / 60
            old.update(clock)
            clock += 1.0 / 60
            old.update(clock)
            #expect(old.game.session.step > before)
        }
        keeper.settle()
        faults.stop()
    }

    /// Killed before any step, or after the last: a whole game comes back, and no other is lost.
    @Test func killedAnywhereNoGameIsLost() throws {
        let old = CyclerPlayer.flying().scene.save, new = Self.next(), older = Self.older(), disk = Disk()
        try files.startOver(leaving: older, with: old)
        #expect(names == ["game.sav", "game.sav.last", "game.sav.prev"])
        var watched = files
        watched.onStep = { [files] _ in try disk.photograph(files.folder) }
        try watched.startOver(leaving: old, with: new)
        try disk.photograph(files.folder)
        var came: [Bool] = []
        for folder in disk.seen {
            let killed = CyclerSaveFiles(folder: folder), back = try #require(try killed.load())
            let isNew = back.session.state == new.session.state
            came.append(isNew)
            #expect(isNew || back.session.state == old.session.state)
            // The game before it: the one that was left, or while that one is still being played, the one before.
            let last = try CyclerSave(data: Data(contentsOf: killed.last))
            #expect(last.session.state == (isNew ? old : older).session.state)
            // And it can go on from there.
            try killed.startOver(leaving: back, with: older)
            #expect(try killed.load()?.session.state == older.session.state)
            #expect(try CyclerSave(data: Data(contentsOf: killed.last)).session.state == back.session.state)
        }
        // (one moment, and no way back)
        let moment = try #require(came.firstIndex(of: true))
        #expect(moment > 3 && came.count > moment + 3 && came[moment...].allSatisfy { $0 })

        // The new one turns out bad: not the old game, but the new one's other copy.
        try Data("torn".utf8).write(to: files.newest)
        #expect(try files.load()?.session.state == new.session.state)
    }

    /// A new game's clock and steps begin at nothing again, and its sounds aren't taken for ones just played.
    @Test func theNextGameIsHeard() {
        var notes = 0
        var sound = CyclerSound(note: { _ in notes += 1 }, buzz: { _ in }, pad: { _ in })
        let home = CyclerCue.home(probe: BodyID(100), step: 90_000, worth: 1, rich: false, far: false, flow: 0)
        sound.play(.skim(grade: 1), at: 5000)
        sound.play(.surf, at: 5000)
        sound.play(home, at: 5000)
        sound.beginAgain()
        for cue in [CyclerCue.skim(grade: 1), .surf, .home(probe: BodyID(100), step: 900, worth: 1, rich: false, far: false, flow: 0)] {
            let before = notes
            sound.play(cue, at: 3)
            #expect(notes > before, "\(cue)")
        }
    }

    // MARK: A system of another size

    @Test(arguments: [CGSize(width: 390, height: 844), CGSize(width: 844, height: 390), CGSize(width: 375, height: 667), CGSize(width: 1024, height: 1366)])
    func theOpeningViewHasAllOfIt(size: CGSize) {
        let system = Self.generated(), scene = CyclerScene(game: CyclerGame(system: system), size: size)
        scene.update(1)
        let scale = scene.frameCamera.camera.scale, half = min(size.width, size.height) / 2
        for planet in system.planets { #expect((planet.orbitRadius + planet.drawnRadius) * scale <= half, "\(planet.name)") }
        for rock in scene.game.state.rocks { #expect((rock.track.radius + rock.radius) * scale <= half) }
        #expect(system.extent * scale > half * 0.9)
    }

    /// The active camera, on a pull at home and a road to the furthest planet, in a system wider than classic.
    @Test func theActiveCameraFramesItsRoads() async throws {
        var p = CyclerPlayer(scene: CyclerScene(game: CyclerGame(system: Self.generated())))
        p.frames(20)
        for pull in [Vec2(70, -20), Vec2(-110, 40), Vec2(20, 125)] {
            try await p.aim(pull)
            p.frames(240)
            let box = try #require(p.scene.subjectForTesting), room = p.scene.roomForTesting, camera = p.scene.frameCamera.camera
            for corner in [box.low, box.high] {
                let at = camera.worldToScreen(corner)
                #expect(at.x > room.low.x && at.x < room.high.x && at.y > room.low.y && at.y < room.high.y, "\(pull): \(at)")
            }
            p.move(p.tide)
            p.up(p.tide)
            p.frames(400)
        }
    }

    /// Drawn with everything in it, stations and all, each planet with a lens of its own.
    @Test func aWholeGameInAnotherSystemIsDrawn() throws {
        let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../fixtures/cycler/saves/v2-generated.sav").standardizedFileURL
        var p = CyclerPlayer(scene: CyclerScene(try CyclerSave(data: Data(contentsOf: file))))
        #expect(p.scene.frameCamera.frame == BodyID(6))
        p.frames(600)
        #expect(p.scene.flashes.lens.count >= p.game.system.slingers.count)
    }

    /// What it costs beside classic, everything built in both. Logs timing only; never gates.
    @Test func whatAnotherSystemCosts() throws {
        let clock = ContinuousClock()
        for name in ["v2-built", "v2-generated", "v2-built", "v2-generated"] {
            let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../fixtures/cycler/saves/\(name).sav").standardizedFileURL
            let save = try CyclerSave(data: Data(contentsOf: file)), start = clock.now
            var p = CyclerPlayer(scene: CyclerScene(save))
            let made = clock.now - start
            p.frames(120)
            let all = (0..<600).map { _ in clock.measure { p.frames(1) } }.sorted()
            print("benchmark: \(name): its scene made in \(made); a frame, median \(all[300]), 95% \(all[570])")
        }
    }
}
