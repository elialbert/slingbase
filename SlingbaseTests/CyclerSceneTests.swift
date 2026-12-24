import CyclerCore
import Foundation
import SlingCore
import SpriteKit
import Testing
@testable import Slingbase

/// Drives a scene as the screen would: frames and fingers.
@MainActor
struct CyclerPlayer {
    let scene: CyclerScene
    private(set) var clock = 100.0
    private let finger = ObjectIdentifier(CyclerPlayer.self), other = ObjectIdentifier(CyclerScene.self)

    init(config: CyclerConfig = CyclerConfig()) {
        self.init(scene: CyclerScene(game: CyclerGame(config: config)))
    }

    init(scene: CyclerScene) {
        self.scene = scene
        scene.update(clock)
    }

    var game: CyclerGame { scene.game }
    var tide: Vec2 { scene.screenPoint(of: Cycler.tide)! }

    mutating func frames(_ n: Int, every seconds: Double = 1.0 / 60) {
        for _ in 0..<n {
            clock += seconds
            scene.update(clock)
        }
    }

    func down(_ p: Vec2) { scene.fingersForTesting.down(finger, at: p, time: clock) }
    func move(_ p: Vec2) { scene.fingersForTesting.move(finger, to: p) }
    func up(_ p: Vec2) { scene.fingersForTesting.up(finger, at: p, time: clock) }
    func secondFinger(_ p: Vec2) { scene.fingersForTesting.down(other, at: p, time: clock) }
    func secondMove(_ p: Vec2) { scene.fingersForTesting.move(other, to: p) }
    func secondUp(_ p: Vec2) { scene.fingersForTesting.up(other, at: p, time: clock) }

    /// Frames until `done`, giving work off the main actor time to come back. (Frozen frames: no game time passes.)
    mutating func wait(_ what: Comment, sourceLocation: SourceLocation = #_sourceLocation, until done: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while !done() {
            guard ContinuousClock.now < deadline else {
                Issue.record(what, sourceLocation: sourceLocation)
                throw CancellationError()
            }
            frames(1, every: 0)
            try await Task.sleep(for: .milliseconds(2))
        }
    }

    /// A pull from Tide by `pull`, held until its road is on screen; still down.
    mutating func aim(_ pull: Vec2) async throws {
        let start = tide
        down(start)
        move(start + pull)
        frames(1)
        let game = game
        try await wait("no road") { game.aim?.shown != nil }
    }

    var launches: [CyclerSession.LogEntry] { game.session.log }
}

@MainActor
struct CyclerSceneTests {
    static let pull = Vec2(70, -20)

    @Test func aLaunchFliesTheRoadThatWasShown() async throws {
        var p = CyclerPlayer()
        p.frames(20)
        try await p.aim(Self.pull)
        let road = try #require(p.game.aim?.shown), planned = try #require(road.planned)
        #expect(road.path.steps.count > 400)
        p.frames(1, every: 0)
        #expect(p.scene.roadPiecesForTesting.ahead > 50)
        p.up(p.tide)     // (a lift at another point is a last move, but what was shown is what flies)
        #expect(p.game.aim == nil)
        // Back over where the pull began, so nothing was thrown. Again, and lift where the finger is.
        #expect(p.launches.isEmpty)

        try await p.aim(Self.pull)
        let shown = try #require(p.game.aim?.shown), plan = try #require(shown.planned), finger = try #require(p.game.aim?.finger)
        #expect(plan.step >= p.game.session.step)
        #expect(plan.launch == planned.launch || plan.step > planned.step)
        p.up(finger)
        #expect(p.launches.map(\.step) == [plan.step] && p.launches.map(\.action) == [.launch(plan.launch)])
        #expect(p.game.look?.road.serial == shown.serial)

        // Step for step through the app's own frames, every sample to the bit.
        var checked = 0, next = 1
        let steps = shown.path.steps
        while next < steps.count, checked < 300 {
            p.frames(1, every: 1.0 / 240)   // at most one step a frame
            while next < steps.count, steps[next] < p.game.session.step { next += 1 }
            guard next < steps.count, steps[next] == p.game.session.step else { continue }
            #expect(p.game.session.world.body(plan.id)?.position == shown.path.positions[next])
            checked += 1
        }
        #expect(checked == 300)
    }

    /// A newer road that comes back after the last frame hasn't been seen: the one on screen flies.
    @Test func aRoadThatComesBackBetweenTheFrameAndTheReleaseIsNotThrown() async throws {
        var p = CyclerPlayer()
        try await p.aim(Self.pull)
        let a = try #require(p.game.aim?.shown), planA = try #require(a.planned)
        let end = p.tide + Vec2(-30, 90)
        p.move(end)
        p.frames(1, every: 0)       // A drawn again, B asked for
        #expect(p.game.aim?.shown?.serial == a.serial)
        let deadline = ContinuousClock.now + .seconds(30)
        while p.game.aim?.ready == nil, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(2)) }
        let b = try #require(p.game.aim?.ready?.planned, "B never came back")
        #expect(b.launch != planA.launch)
        #expect(p.game.aim?.shown?.serial == a.serial)
        p.up(end)
        #expect(p.launches.map(\.action) == [.launch(planA.launch)] && p.launches.map(\.step) == [planA.step])
        #expect(p.game.look?.road.serial == a.serial)
    }

    /// A flick leaves at once, before a launch let go of earlier but planned
    /// for later: each keeps its own name, and the road shown is the flick's.
    @Test func aFlickThatOvertakesAPlannedLaunchShowsItsOwnRoad() async throws {
        var p = CyclerPlayer()
        try await p.aim(Self.pull)
        let planned = try #require(p.game.aim?.shown?.planned)
        p.up(try #require(p.game.aim?.finger))
        let start = p.tide, flick = Vec2(-30, 90)
        p.down(start)
        p.move(start + flick)
        p.up(start + flick)
        #expect(p.launches.count == 2)
        #expect(p.launches[0].step < planned.step && p.launches[1].step == planned.step)
        guard case let .launch(flicked) = p.launches[0].action else { return #expect(Bool(false), "not a launch") }

        p.frames(30)
        #expect(p.game.state.probes.count == 2)
        let game = p.game
        try await p.wait("no road after the flick") { game.look != nil }
        let road = try #require(p.game.look?.road), first = p.game.state.probes[0]
        #expect(first.born == p.launches[0].step)
        #expect(road.probe == first.id)
        // It is the flick's path: where that probe goes.
        var alone = CyclerSession()
        alone.advance(steps: first.born)
        try alone.commit(.launch(flicked))
        let last = try #require(road.path.steps.dropFirst(20).first)
        alone.advance(steps: last - alone.step)
        #expect(alone.world.body(first.id)?.position == road.path.positions[20])
    }

    /// The road of a launch aimed while another waits to leave is named for the probe it will be.
    @Test func aRoadAimedBehindAWaitingLaunchIsNamedForItsOwnProbe() async throws {
        var p = CyclerPlayer()
        try await p.aim(Self.pull)
        p.up(try #require(p.game.aim?.finger))
        try await p.aim(Vec2(-30, 90))
        p.up(try #require(p.game.aim?.finger))
        #expect(p.launches.count == 2)
        let named = try #require(p.game.look?.road.probe), step = p.launches[1].step
        p.frames(60)
        #expect(p.game.state.probes.first { $0.id == named }?.born == step)
    }

    /// Following a planet lays every wake and road afresh each frame, in the same storage.
    @Test func followingAPlanetKeepsTheProjectionsStorage() async throws {
        var p = CyclerPlayer()
        try await p.aim(Self.pull)
        p.up(try #require(p.game.aim?.finger))
        p.frames(60)
        let dune = p.game.system.planets[1].id, at = try #require(p.scene.screenPoint(of: dune))
        for _ in 0..<2 {
            p.down(at)
            p.up(at)
        }
        #expect(p.scene.frameCamera.frame == dune)
        p.frames(90)
        #expect(p.scene.roadPiecesForTesting.look > 0)
        let storage = try #require(p.scene.projectionStorageForTesting)
        for _ in 0..<30 {
            p.frames(1)
            #expect(p.scene.projectionStorageForTesting == storage)
        }
    }

    /// Whatever was thrown before the road could be worked out still flies, and its road follows.
    @Test func aFlickFasterThanItsRoadStillThrows() async throws {
        var p = CyclerPlayer()
        let start = p.tide
        p.down(start)
        p.move(start + Self.pull)
        p.up(start + Self.pull)
        #expect(p.launches.count == 1)
        p.frames(3)
        #expect(p.game.state.probes.count == 1)
        let game = p.game
        try await p.wait("no road after the flick") { game.look != nil }
        #expect(p.game.look?.road.probe == p.game.state.probes[0].id)
    }

    @Test(arguments: [Vec2(0, 0), Vec2(9, 9), Vec2(0, -16)])
    func aPullInsideTheDeadZoneThrowsNothing(pull: Vec2) {
        var p = CyclerPlayer()
        let start = p.tide
        p.down(start)
        p.move(start + pull)
        p.frames(5)
        #expect(p.game.aim != nil && p.game.aim?.want == nil)
        p.up(start + pull)
        p.frames(30)
        #expect(p.launches.isEmpty && p.game.state.probes.isEmpty)
    }

    @Test func goingBackOrASecondFingerCallsItOff() async throws {
        var p = CyclerPlayer()
        try await p.aim(Self.pull)
        let start = try #require(p.game.aim?.start)
        p.move(start + Vec2(3, 3))
        p.frames(1)
        #expect(p.game.aim?.shown == nil)
        #expect(p.scene.roadPiecesForTesting.ahead == 0)
        p.up(start + Vec2(3, 3))
        #expect(p.launches.isEmpty)

        try await p.aim(Self.pull)
        p.secondFinger(Vec2(-100, 200))
        #expect(p.game.aim == nil)
        p.up(p.tide + Self.pull)
        p.secondUp(Vec2(-100, 200))
        p.frames(30)
        #expect(p.launches.isEmpty && p.game.state.probes.isEmpty)
    }

    @Test func withNoSlotReadyNothingIsThrownAndThePipsShake() {
        var config = CyclerConfig()
        config.startProbes = 1
        var p = CyclerPlayer(config: config)
        func fling() {
            let start = p.tide
            p.down(start)
            p.move(start + Self.pull)
            p.up(start + Self.pull)
        }
        fling()
        #expect(p.launches.count == 1)
        // At once, before the first has even left: its slot is spoken for.
        fling()
        #expect(p.launches.count == 1)
        #expect(p.scene.flashes.empty == 1)
        p.frames(120)
        fling()
        #expect(p.launches.count == 1)
        #expect(p.game.state.probes.count == 1)
        #expect(p.game.aim == nil)
        p.frames(60)
        #expect(p.scene.flashes.empty == 0)
    }

    /// The scene hears just what a session given the same actions says, in the same order.
    @Test func everyEventReachesTheSceneOnce() throws {
        var config = CyclerConfig()
        config.slotGoal = 5
        var p = CyclerPlayer(config: config), heard: [CyclerEvent] = []
        p.scene.onEvent = { heard.append($0) }
        for pull in [Vec2(70, -20), Vec2(-60, 30), Vec2(20, 80)] {
            let start = p.tide
            p.down(start)
            p.move(start + pull)
            p.up(start + pull)
            p.frames(40)
        }
        // (frames of every length, a hitch among them)
        for k in 0..<1500 { p.frames(1, every: k % 97 == 0 ? 0.3 : 0.01 + 0.002 * Double(k % 7)) }

        var alone = CyclerSession(config: config)
        for entry in p.launches { try alone.commit(entry.action, atStep: entry.step) }
        alone.advance(steps: p.game.session.step)
        let said = alone.takeEvents()
        #expect(heard == said)
        #expect(said.count > 50)
        #expect(alone.world == p.game.session.world && alone.state == p.game.session.state)
    }

    @Test func tenMinutesAwayIsOneShortFrame() async throws {
        var p = CyclerPlayer()
        try await p.aim(Self.pull)
        p.up(try #require(p.game.aim?.finger))
        p.frames(300)
        // A finger is down as the phone locks: it never lifts.
        p.down(p.tide)
        p.move(p.tide + Self.pull)
        p.frames(2)
        p.scene.interrupt()
        #expect(p.game.aim == nil)
        let before = p.game.session.step, camera = p.scene.frameCamera
        p.frames(1, every: 600)
        #expect(p.game.session.step - before <= 13) // 0.1 s, and a step's rounding
        #expect(p.scene.frameCamera == camera)
        p.frames(60)
        #expect((60...150).contains(p.game.session.step - before))
        #expect(p.launches.count == 1 && p.game.state.probes.count == 1)
        // And a finger works.
        #expect(p.scene.grab(at: p.tide))
    }

    @Test func aHandOnTideSlowsTheClockAndLettingGoRestoresIt() {
        var p = CyclerPlayer()
        p.down(p.tide)
        p.frames(60)
        #expect(abs(p.game.clock.rate - p.game.state.config.aimTimeScale) < 0.01)
        p.up(p.tide)
        p.frames(60)
        #expect(abs(p.game.clock.rate - 1) < 0.01)
    }

    // MARK: Camera

    @Test func theOpeningViewHoldsTheBeltAndDuneAcross() {
        let p = CyclerPlayer(), camera = p.scene.frameCamera.camera
        #expect(camera.center == .zero)
        #expect(abs(camera.scale * p.scene.game.system.across - Double(p.scene.size.width) / 2) < 1e-9)
    }

    @Test func turningThePhoneKeepsTheSystemInViewAndDropsNothing() {
        var p = CyclerPlayer()
        p.frames(10)
        p.scene.size = CGSize(width: 844, height: 390)
        p.frames(10)
        let edge = p.scene.frameCamera.camera.scale * p.scene.game.system.across
        #expect(edge <= 195 && edge > 100)
        #expect(p.scene.grab(at: p.tide))
    }

    /// The screen turns under a pull: where it began means nothing any more, so it throws nothing.
    @Test func turningThePhoneCallsOffAPull() async throws {
        var p = CyclerPlayer()
        p.frames(10)
        try await p.aim(Self.pull)
        p.scene.size = CGSize(width: 844, height: 390)
        p.frames(2)
        #expect(p.game.aim == nil)
        p.move(Vec2(200, 100))
        p.frames(2)
        p.up(Vec2(200, 100))
        p.frames(30)
        #expect(p.launches.isEmpty && p.game.aim == nil)
        // The next one is as good as any.
        try await p.aim(Self.pull)
        p.up(try #require(p.game.aim?.finger))
        #expect(p.launches.count == 1)
    }

    /// Nor does a button held on the pill go on filling once the pill has moved out from under the finger.
    @Test func turningThePhoneCallsOffAHeldButton() {
        var p = CyclerPlayer.flying()
        let id = p.first
        p.pick(id)
        p.down(p.pill(.retire))
        p.frames(15)
        #expect(p.scene.pill.held > 0.3)
        p.scene.size = CGSize(width: 844, height: 390)
        p.frames(60)
        #expect(p.game.state.probe(id) != nil && p.picked == id)
    }

    @Test func emptySpacePansAndTwoFingersZoom() {
        var p = CyclerPlayer()
        let from = Vec2(-120, 250), scale = p.scene.frameCamera.camera.scale
        p.down(from)
        p.move(from + Vec2(40, 0))
        p.up(from + Vec2(40, 0))
        #expect(abs(p.scene.frameCamera.camera.center.x + 40 / scale) < 1e-9)
        p.frames(1)
        p.down(Vec2(-50, 200))
        p.secondFinger(Vec2(50, 200))
        p.move(Vec2(-50, 200))
        p.move(Vec2(-150, 200))
        #expect(abs(p.scene.frameCamera.camera.scale / scale - 2) < 1e-9)
        p.move(Vec2(-5000, 200))
        #expect(p.scene.frameCamera.camera.scale <= CyclerScene.zoom.upperBound + 1e-9)
        #expect(p.launches.isEmpty)
    }

    @Test func aDoubleTapFollowsAProbeUntilItIsLost() throws {
        var p = CyclerPlayer()
        let start = p.tide
        p.down(start)
        p.move(start + Self.pull)
        p.up(start + Self.pull)
        p.frames(40)
        let id = try #require(p.game.state.probes.first?.id), at = try #require(p.scene.screenPoint(of: id))
        for _ in 0..<2 {
            p.down(at)
            p.up(at)
        }
        #expect(p.scene.frameCamera.frame == id)
        p.frames(60)
        #expect(try #require(p.scene.screenPoint(of: id)).length < 1)
        // Gone: nothing jumps, and the view goes home, which is the opening view, in the star's frame.
        let before = try #require(p.scene.screenPoint(of: Cycler.star))
        p.game.commit(.retire(id))
        while !p.game.state.probes.isEmpty { p.frames(1) }
        let after = try #require(p.scene.screenPoint(of: Cycler.star))
        #expect((after - before).length < 5, "the view jumped")
        p.frames(240)
        #expect(p.scene.frameCamera == CyclerPlayer().scene.frameCamera)
    }

    // MARK: VoiceOver

    @Test func theSceneAndTideAreElements() throws {
        var p = CyclerPlayer()
        let view = SKView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        view.presentScene(p.scene)
        // The scene's own list: without one SpriteKit offers every sprite.
        let elements = try #require(p.scene.accessibilityElements as? [LiveElement])
        #expect(!p.scene.isAccessibilityElement)
        #expect(elements.map(\.accessibilityLabel) == ["Tide", "Cycler"])
        #expect(elements.allSatisfy { $0.accessibilityHint?.isEmpty == false })
        #expect(elements[0].accessibilityValue == "3 of 3 probes ready")
        let before = elements[0].frame()
        #expect(before.width >= 44)
        #expect(!elements[0].accessibilityFrame.isNull && elements[0].accessibilityFrame.width >= 44)
        p.frames(120)
        #expect(elements[0].frame() != before)      // it goes with Tide
        #expect(elements[1].frame() == view.bounds)
        view.presentScene(nil)
    }
}

struct CyclerPullTests {
    @Test func strengthRunsFromTheDeadZoneToAFullPull() {
        #expect(Pull.strength(0) == 0 && Pull.strength(16) == 0)
        #expect(Pull.strength(17) > 0 && Pull.strength(17) < 0.01)
        #expect(Pull.strength(130) == 1 && Pull.strength(9999) == 1)
    }

    @Test(arguments: [0.0, Double.pi, 7 * Double.pi, -3.0])
    func aheadAndAsternAreDetents(ahead: Double) {
        for way in [ahead, ahead + .pi] {
            let near = Pull.detent(way + 0.03, ahead: ahead)
            #expect(near.locked && abs((near.angle - way).remainder(dividingBy: 2 * .pi)) < 0.005)
            let edge = Pull.detent(way + 0.1046, ahead: ahead)      // 6° is 0.1047
            #expect(!edge.locked && abs((edge.angle - way).remainder(dividingBy: 2 * .pi) - 0.1046) < 0.001)
        }
        let free = Pull.detent(ahead + 1, ahead: ahead)
        #expect(!free.locked && free.angle == ahead + 1)
    }

    @Test func aRoadsRibbonIsDrawnThroughEveryBend() {
        #expect(CyclerRoad.joints([]) == [])
        #expect(CyclerRoad.joints([.zero]) == [0])
        #expect(CyclerRoad.joints([.zero, Vec2(1, 0)]) == [0, 1])
        let line = (0...12).map { Vec2(Double($0), 0) }
        #expect(CyclerRoad.joints(line) == [0, 4, 8, 12])
        let corner = [Vec2(0, 0), Vec2(1, 0), Vec2(2, 0), Vec2(2, 1), Vec2(2, 2)]
        #expect(CyclerRoad.joints(corner).contains(2))
    }
}
