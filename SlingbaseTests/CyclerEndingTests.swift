import CyclerCore
import Foundation
import SlingCore
import SpriteKit
import Synchronization
import Testing
@testable import Slingbase

/// The end of a finished game, and the next one (0030).
@MainActor
final class CyclerEndingTests {
    let files = CyclerSaveFiles(folder: URL.temporaryDirectory.appending(path: "ending-\(UUID().uuidString)", directoryHint: .isDirectory))
    deinit { try? FileManager.default.removeItem(at: files.folder) }

    nonisolated static func finished() -> CyclerSave {
        let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../fixtures/cycler/saves/v3-finished.sav").standardizedFileURL
        return try! CyclerSave(data: Data(contentsOf: file))
    }

    private func saved(_ file: URL) throws -> CyclerSave { try CyclerSave(data: Data(contentsOf: file)) }

    private func games(size: CGSize = CGSize(width: 390, height: 844), reducesMotion: Bool = false) -> CyclerGames {
        let scene = CyclerScene(Self.finished(), size: size)
        scene.reducesMotion = { reducesMotion }
        return CyclerGames(scene: scene, keeper: CyclerKeeper(files: files), feedback: nil, make: { CyclerStartOverTests.next() })
    }

    private func play(_ games: CyclerGames, clock: inout Double, until done: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while !done() {
            try #require(ContinuousClock.now < deadline, "it never came")
            clock += 1.0 / 60
            games.scene.update(clock)
            try await Task.sleep(for: .milliseconds(1))
        }
    }

    // MARK: The timings

    @Test func theBeatsFollowOneAnotherInAboutNineSeconds() {
        var end = CyclerEnding(reducesMotion: false), phases = [end.phase], seconds = 0.0, pull = 1.0
        while end.phase != .done {
            seconds += 1.0 / 120
            if end.frame(1.0 / 120) { phases.append(end.phase) }
            #expect(end.pull <= pull)
            pull = end.pull
        }
        #expect(phases == [.power, .fall, .wink, .grow, .done])
        #expect((8...10).contains(seconds + CyclerCurtain.fall))
        #expect(end.pull == 0 && end.dim == 0 && end.isStarOut)
    }

    @Test func theRingsLightFromTheInsideOutAndThenAllTogether() {
        var end = CyclerEnding(reducesMotion: false)
        _ = end.frame(0.6)
        let early = (0..<4).map { end.surge(rank: $0, of: 4) }
        #expect(early == early.sorted(by: >) && early[0] > early[3])
        _ = end.frame(CyclerEnding.power - 0.6)
        #expect((0..<4).allSatisfy { end.surge(rank: $0, of: 4) == 1 })
    }

    @Test func reduceMotionOnlyBrightens() {
        var end = CyclerEnding(reducesMotion: true), phases = [end.phase]
        while end.phase != .done {
            if end.frame(1.0 / 60) { phases.append(end.phase) }
            #expect(end.pull == 1 && !end.isStarOut && end.hole(covering: 500) == nil)
        }
        #expect(phases == [.power, .done])
    }

    // MARK: In the scene

    /// The smallest phone and the largest, both ways up.
    @Test(arguments: [(375.0, 667.0), (667, 375), (440, 956), (956, 440)]) func theBlackCoversTheWholeScreen(width: Double, height: Double) async throws {
        let games = games(size: CGSize(width: width, height: height))
        var clock = 100.0
        try await play(games, clock: &clock) { games.scene.ending?.phase == .done }
        let hole = try #require(games.scene.holeForTesting)
        for x in [-width / 2, width / 2] {
            for y in [-height / 2, height / 2] { #expect((Vec2(x, y) - hole.middle).length < hole.radius) }
        }
        // (and it is still the finished game that is under it)
        #expect(games.scene.game.state.finished != nil)
    }

    /// What is drawn, not what was asked for: black in the middle, a bright rim, the sky left beyond it.
    @Test func theHoleIsSeen() throws {
        let side = 200.0, hole = CyclerHole(CyclerTextures(rocks: []), z: 1)
        let scene = SKScene(size: CGSize(width: side, height: side))
        scene.backgroundColor = SKColor(red: 0, green: 0, blue: 1, alpha: 1)
        scene.addChild(hole.node)
        hole.show(60, at: CGPoint(x: side / 2, y: side / 2), warm: false)
        let view = SKView(frame: CGRect(x: 0, y: 0, width: side, height: side))
        let image = try #require(view.texture(from: scene, crop: CGRect(x: 0, y: 0, width: side, height: side))).cgImage()
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try #require(CGContext(data: &pixels, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        // (`out` points right of the middle)
        func color(_ out: Double) -> (red: UInt8, blue: UInt8) {
            let x = Int((side / 2 + out) / side * Double(image.width)), at = (image.height / 2 * image.width + x) * 4
            return (pixels[at], pixels[at + 2])
        }
        #expect(color(0).blue < 20 && color(40).blue < 20)
        #expect(color(60).red > 180)
        #expect(color(90).blue > 200 && color(90).red < 20)
    }

    @Test(arguments: [false, true]) func anOpenedFinishedGameEndsAndANewOneComesByItself(reducesMotion: Bool) async throws {
        let games = games(reducesMotion: reducesMotion), old = games.scene, step = old.game.session.step, system = old.game.system
        var clock = 100.0
        try await play(games, clock: &clock) { games.scene !== old }
        #expect(old.game.session.step == step)
        #expect(games.scene.game.state.finished == nil && games.scene.game.system != system && !games.scene.isEnding)
        #expect(games.scene.curtain.act == .arriving)
        #expect(try saved(files.newest).session.state.finished == nil)
        let last = try saved(files.last)
        #expect(last.session.state.finished != nil && last.session.step == step)
    }

    /// Killed part way: what is on disk is the finished game, to play it again.
    @Test func theFinishedGameIsOnDiskAsSoonAsItBegins() async throws {
        let keeper = CyclerKeeper(files: files), scene = CyclerScene(Self.finished())
        let games = CyclerGames(scene: scene, keeper: keeper, feedback: nil, make: { CyclerStartOverTests.next() })
        games.scene.update(100)
        games.scene.update(100.02)
        keeper.settle()
        #expect(games.scene.isEnding)
        #expect(try saved(files.newest).session.state.finished != nil)
    }

    @Test func touchesDoNothing() async throws {
        let games = games()
        var p = CyclerPlayer(scene: games.scene)
        p.frames(2)
        #expect(p.scene.isEnding)
        let view = SKView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        view.presentScene(p.scene)
        for at in [p.tide, Vec2(100, 200)] {
            p.down(at)
            p.move(at + Vec2(0, -150))
            p.frames(10)
            p.up(at + Vec2(0, -150))
            p.down(at)
            p.up(at)
        }
        p.scene.zoom(by: 3, about: .zero)
        p.scene.act(.startOver)
        p.frames(10)
        #expect(p.game.picked == nil && p.game.aim == nil && p.scene.curtain.act == .playing)
        #expect((p.scene.accessibilityElements ?? []).isEmpty)
        #expect(p.scene.ending != nil)
    }

    /// Finished in play, by ore a probe brings, with a finger in the middle of a pull.
    @Test func finishingInPlayCallsOffThePullInHand() {
        var p = CyclerPlayer.late(rings: [1, 1, 1], speed: 20), asked = 0
        p.scene.onStartOver = { asked += 1 }
        for (degrees, dv) in [(30.0, 6.0), (90, 11)] {
            let a = p.ahead + degrees * .pi / 180
            p.game.commit(.launch(Launch(direction: Vec2(cos(a), sin(a)), dv: dv)))
            p.game.skip(steps: 180)
        }
        p.frames(2)
        p.down(p.tide)
        p.move(p.tide + Vec2(0, -60))
        p.frames(1)
        #expect(!p.scene.isEnding)
        #expect(p.game.aim != nil)
        for _ in 0..<4000 where !p.scene.isEnding { p.frames(1) }
        #expect(p.scene.isEnding && p.game.aim == nil)
        let launched = p.launches.count, step = p.game.session.step
        p.up(p.tide + Vec2(0, -60))
        p.frames(700)
        #expect(p.launches.count == launched && p.game.session.step == step && asked == 1)
    }

    /// The hold on Start Over is complete in the very frame that finishes the game: the ending has it.
    @Test func aStartOverHoldThatCompletesAsTheGameFinishesDoesNotSkipTheEnding() throws {
        func late() -> CyclerPlayer {
            let p = CyclerPlayer.late(rings: [1, 1, 1], speed: 5)
            for (degrees, dv) in [(30.0, 6.0), (90, 11)] {
                let a = p.ahead + degrees * .pi / 180
                p.game.commit(.launch(Launch(direction: Vec2(cos(a), sin(a)), dv: dv)))
                p.game.skip(steps: 180)
            }
            return p
        }
        let reference = late()
        for _ in 0..<200_000 where reference.game.state.finished == nil { reference.game.skip(steps: 1) }
        try #require(reference.game.state.finished != nil)
        let last = reference.game.session.step

        var p = late(), over = 0
        p.scene.onStartOver = { over += 1 }
        // (the frames up to the hold's end play several hundred steps)
        try #require(last - 900 > p.game.session.step, "it finishes too soon to hold a button first: \(last)")
        p.game.skip(steps: last - 900 - p.game.session.step)
        CyclerStartOverTests.onTide(&p)
        p.down(CyclerStartOverTests.button(p))
        p.frames(86)     // (90 would do it)
        try #require(p.game.session.step < last, "it was finished during the hold")
        p.game.skip(steps: last - 1 - p.game.session.step)
        try #require(p.game.state.finished == nil && p.scene.pill.held(.startOver) > 0.9 && over == 0)
        p.frames(1, every: 0.1)
        #expect(p.game.state.finished != nil)
        #expect(p.scene.isEnding && p.scene.curtain.act == .playing && over == 0)
    }

    @Test func aNextGameThatCannotBeSavedWaitsInTheDarkAndIsTriedAgain() async throws {
        let failing = Mutex(true)
        var broken = files
        broken.onStep = { _ in if failing.withLock({ $0 }) { throw CocoaError(.fileWriteOutOfSpace) } }
        let games = CyclerGames(scene: CyclerScene(Self.finished()), keeper: CyclerKeeper(files: broken), feedback: nil,
                                make: { CyclerStartOverTests.next() })
        let old = games.scene
        var clock = 100.0
        try await play(games, clock: &clock) { old.isDark }
        for _ in 0..<120 {
            clock += 1.0 / 60
            old.update(clock)
        }
        #expect(games.scene === old && old.isDark && old.isEnding)
        failing.withLock { $0 = false }
        try await play(games, clock: &clock) { games.scene !== old }
        #expect(games.scene.game.state.finished == nil)
    }

    // MARK: Sound

    @Test func theEndingSoundsItsBeatsAndCutsAtTheWink() async throws {
        var notes = 0, cuts: [Bool] = [], pads: [Double] = []
        let feedback = CyclerFeedback(speaker: CyclerSpeaker(), haptics: CyclerHaptics(),
                                      sound: CyclerSound(note: { _ in notes += 1 }, buzz: { _ in }, pad: { pads.append($0) }, cut: { cuts.append($0) }))
        var cues: [CyclerCue] = []
        feedback.onCue = { cues.append($0) }
        let games = CyclerGames(scene: CyclerScene(Self.finished()), keeper: nil, feedback: feedback, make: { CyclerStartOverTests.next() })
        feedback.touched()
        let old = games.scene
        var clock = 100.0
        try await play(games, clock: &clock) { games.scene !== old }
        #expect(cues == [.endingRise, .endingFall, .wink, .endingGrow, .deploy(gate: false, snapped: true)])
        #expect(cuts == [true, false] && notes > 20)
    }

    /// The first touch comes after the wink, which was not heard: what starts then is still quiet.
    @Test func soundThatStartsAfterTheWinkFindsItCut() async throws {
        var cuts: [Bool] = []
        let feedback = CyclerFeedback(speaker: CyclerSpeaker(), haptics: CyclerHaptics(),
                                      sound: CyclerSound(note: { _ in }, buzz: { _ in }, pad: { _ in }, cut: { cuts.append($0) }))
        let games = CyclerGames(scene: CyclerScene(Self.finished()), keeper: nil, feedback: feedback, make: { CyclerStartOverTests.next() })
        let old = games.scene
        var clock = 100.0
        try await play(games, clock: &clock) { old.ending?.phase == .grow }
        #expect(!feedback.started && cuts == [true] && feedback.sound.isCut)
        feedback.touched()
        try await play(games, clock: &clock) { games.scene !== old }
        #expect(cuts == [true, false])
    }

    /// No wink with Reduce Motion: quiet all the same, also behind a black screen that waits to try again.
    @Test func reduceMotionIsQuietBeforeTheNextGame() async throws {
        var cuts: [Bool] = [], cues: [CyclerCue] = []
        let feedback = CyclerFeedback(speaker: CyclerSpeaker(), haptics: CyclerHaptics(),
                                      sound: CyclerSound(note: { _ in }, buzz: { _ in }, pad: { _ in }, cut: { cuts.append($0) }))
        feedback.onCue = { cues.append($0) }
        let failing = Mutex(true)
        var broken = files
        broken.onStep = { _ in if failing.withLock({ $0 }) { throw CocoaError(.fileWriteOutOfSpace) } }
        let scene = CyclerScene(Self.finished())
        scene.reducesMotion = { true }
        let games = CyclerGames(scene: scene, keeper: CyclerKeeper(files: broken), feedback: feedback, make: { CyclerStartOverTests.next() })
        feedback.touched()
        var clock = 100.0
        try await play(games, clock: &clock) { scene.isDark }
        #expect(cues == [.endingRise, .endingQuiet] && cuts == [true])
        failing.withLock { $0 = false }
        try await play(games, clock: &clock) { games.scene !== scene }
        #expect(cuts == [true, false])
    }

    @Test func manyDeliveriesAtOnceAreOnlySoMany() {
        var chords = 0, notes = 0
        var sound = CyclerSound(note: { _ in notes += 1 }, buzz: { _ in chords += 1 }, pad: { _ in })
        for probe in 0..<60 {
            sound.play(.home(probe: BodyID(probe), step: probe, worth: 1, rich: true, far: true, flow: 1), at: Double(probe) / 60)
        }
        #expect(chords == CyclerSound.homesPerSecond)
    }

    @Test func aCutIsSilentBedAndAll() {
        let synth = CyclerSynth()
        var out = [Float](repeating: 0, count: 48_000)
        func loudest() -> Float {
            out.withUnsafeMutableBufferPointer { synth.render(into: $0) }
            return out.suffix(4800).map(abs).max()!
        }
        synth.post(SynthNote(wave: .sine, hz: 220, length: 5, level: 0.3))
        for _ in 0..<2 { _ = loudest() }
        #expect(loudest() > 0.01)
        synth.cut(true)
        #expect(loudest() < 0.0005)
        synth.cut(false)
        for _ in 0..<2 { _ = loudest() }
        #expect(loudest() > 0.005)

        // Cut before a sample was ever made: the bed never comes in.
        let late = CyclerSynth()
        late.cut(true)
        for _ in 0..<3 { out.withUnsafeMutableBufferPointer { late.render(into: $0) } }
        #expect(out.map(abs).max()! < 0.0005)
    }
}
