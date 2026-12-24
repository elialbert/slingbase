import CyclerCore
import Foundation
import SlingCore
import SpriteKit
import Testing
@testable import Slingbase

extension CyclerPlayer {
    /// A game with probes already flying: launches 1.5 s apart, each an angle
    /// from dead ahead (degrees) and a speed; then `seconds` more.
    static func flying(_ throwing: [(Double, Double)] = [(30, 6), (180, 3)], then seconds: Double = 8) -> CyclerPlayer {
        var config = CyclerConfig()
        config.startProbes = max(3, throwing.count)
        var p = CyclerPlayer(config: config)
        for (degrees, dv) in throwing {
            let tide = p.game.session.world.body(Cycler.tide)!, a = atan2(tide.velocity.y, tide.velocity.x) + degrees * .pi / 180
            p.game.commit(.launch(Launch(direction: Vec2(cos(a), sin(a)), dv: dv)))
            p.game.skip(steps: 180)
        }
        p.game.skip(steps: Int(seconds * 120))
        p.frames(1)
        return p
    }

    var picked: BodyID? { game.picked?.probe }
    var first: BodyID { game.state.probes[0].id }
    func at(_ id: BodyID) -> Vec2 { scene.screenPoint(of: id)! }

    /// Somewhere nothing is near, above the pill.
    var empty: Vec2 {
        let things = [Cycler.tide] + game.state.probes.map(\.id)
        for y in stride(from: 300.0, to: -250, by: -25) {
            for x in stride(from: -120.0, through: 120, by: 30) where things.allSatisfy({ (at($0) - Vec2(x, y)).length > 100 }) { return Vec2(x, y) }
        }
        Issue.record("nowhere is empty")
        return .zero
    }

    mutating func tap(_ point: Vec2) {
        down(point)
        frames(4)
        up(point)
    }

    /// Picks `id` and waits for the pill.
    mutating func pick(_ id: BodyID) {
        tap(at(id))
        frames(30)
    }

    /// A pull by `pull` from `start`, held until its road is on screen; still down.
    mutating func aim(from start: Vec2, _ pull: Vec2) async throws {
        down(start)
        move(start + pull)
        frames(1)
        let game = game
        try await wait("no road") { game.aim?.shown != nil }
    }

    func pill(_ button: CyclerPill.Button) -> Vec2 { scene.pill.place(of: button) ?? .zero }

    /// The nudges done or asked for so far.
    var nudges: [Nudge] { game.session.log.compactMap { if case let .nudge(n) = $0.action { n } else { nil } } }

    /// Flies on through the app's own frames: every sample of `road` still ahead, up to `most`, is where the probe is, to the bit.
    mutating func expectFlight(along road: CyclerRoad, samples most: Int = 300, sourceLocation: SourceLocation = #_sourceLocation) {
        let steps = road.path.steps
        var checked = 0, next = 1
        while next < steps.count, checked < most {
            frames(1, every: 1.0 / 240)     // at most one step a frame
            while next < steps.count, steps[next] < game.session.step { next += 1 }
            guard next < steps.count, steps[next] == game.session.step else { continue }
            guard game.session.world.body(road.probe)?.position == road.path.positions[next] else {
                Issue.record("off the road at sample \(next)", sourceLocation: sourceLocation)
                return
            }
            checked += 1
        }
        #expect(checked == most, sourceLocation: sourceLocation)
    }
}

/// After the probe half of the web's scripts/toys-check.mjs.
@MainActor
struct CyclerPickingTests {
    @Test func aSlowShakyTapPicksAndNudgesNothing() async throws {
        var p = CyclerPlayer.flying()
        let id = p.first, at = p.at(id), log = p.launches.count
        p.down(at + Vec2(6, 6))
        #expect(p.picked == id, "picked as the finger lands")
        p.frames(9)
        p.move(at + Vec2(15, 9))
        p.frames(12)
        p.up(at + Vec2(15, 9))
        p.frames(1)
        #expect(p.picked == id && p.launches.count == log)
        #expect(p.scene.isReticleShowingForTesting)
        let game = p.game
        try await p.wait("no road for the picked probe") { game.look?.road.probe == id }
    }

    @Test func aFingerRestingOnAProbeOnlyPicksIt() {
        var p = CyclerPlayer.flying()
        let id = p.first, at = p.at(id), n = p.game.state.probes.count, log = p.launches.count
        p.down(at)
        p.frames(180)
        #expect(abs(p.game.clock.rate - p.game.state.config.nudgeTimeScale) < 0.01)
        p.up(at)
        p.frames(30)
        #expect(p.picked == id && p.game.state.probes.count == n && p.launches.count == log)
    }

    @Test func aPickLapsesUntouchedAndATapOnEmptySpaceEndsIt() {
        var p = CyclerPlayer.flying()
        p.tap(p.at(p.first))
        #expect(p.picked != nil)
        p.frames(11 * 60)
        #expect(p.picked != nil)
        p.frames(70)
        #expect(p.picked == nil)
        p.frames(60)
        #expect(!p.scene.isReticleShowingForTesting && p.scene.pill.shown == 0)

        p.pick(p.first)
        #expect(p.picked != nil)
        p.tap(p.empty)
        #expect(p.picked == nil)
    }

    @Test func thePickedProbesRoadIsWorkedOutAgain() async throws {
        var p = CyclerPlayer.flying()
        p.pick(p.first)
        let game = p.game
        try await p.wait("no road") { game.look != nil }
        let serial = try #require(game.look?.road.serial)
        p.frames(7 * 60)
        #expect(game.look?.road.serial == serial)
        p.frames(80)
        try await p.wait("no newer road") { game.look.map { $0.road.serial > serial } ?? false }
        #expect(game.look?.road.probe == p.first)
    }

    @Test func withNothingPickedADragOnEmptySpaceOnlyMovesTheCamera() {
        var p = CyclerPlayer.flying()
        let from = p.empty, log = p.launches.count, camera = p.scene.frameCamera.camera
        p.down(from)
        p.move(from + Vec2(40, 30))
        p.up(from + Vec2(40, 30))
        p.frames(2)
        #expect(p.scene.frameCamera.camera.center != camera.center)
        #expect(p.picked == nil && p.launches.count == log)
    }

    @Test func aHandOnTideLetsGoOfThePickedProbeAndASecondFingerGivesItBack() async throws {
        var p = CyclerPlayer.flying()
        let id = p.first
        p.pick(id)
        p.down(p.tide)
        #expect(p.picked == nil && p.game.aim?.target == .tide)
        p.secondFinger(p.tide + Vec2(80, 80))
        #expect(p.picked == id && p.game.aim == nil)
        p.up(p.tide)
        p.secondUp(p.tide + Vec2(80, 80))
        p.frames(20)        // (the hand settles)

        let log = p.launches.count
        try await p.aim(CyclerSceneTests.pull)
        p.up(try #require(p.game.aim?.finger))
        #expect(p.launches.count == log + 1 && p.picked == nil)
        #expect(p.game.look?.road.planned != nil)
    }

    @Test func aPickIsLetGoOfWhenItsProbeIsLost() async throws {
        var p = CyclerPlayer.flying()
        let id = p.first
        p.pick(id)
        try await p.aim(from: p.empty, Vec2(50, -30))
        p.game.commit(.retire(id))
        p.frames(60)
        #expect(p.game.state.probe(id) == nil)
        #expect(p.game.aim == nil && p.picked == nil && !p.scene.isReticleShowingForTesting)
        let log = p.launches.count
        p.up(.zero)
        p.frames(5)
        #expect(p.launches.count == log)
    }

    /// Taps by a late thumb, each aimed at where a probe was 150 ms before and
    /// up to 30% of the way toward its neighbour, slipping a little, while
    /// another probe is picked.
    @Test func atLeast95PercentOfTapsPickTheProbeMeant() {
        var p = CyclerPlayer.flying((0..<8).map { (57.3 + 40 * Double($0), 4 + Double($0)) }, then: 2)
        let log = p.launches.count
        var taps = 0, hits = 0, i = 0
        while taps < 40, i < 400 {
            defer { i += 1 }
            let there = p.game.state.probes.map { (id: $0.id, at: p.at($0.id)) }.filter { abs($0.at.x) < 175 && $0.at.y > -300 && $0.at.y < 400 }
            guard !there.isEmpty else { p.frames(30); continue }
            let meant = there[i % there.count]
            let gap = (there.filter { $0.id != meant.id }.map(\.at) + [p.tide]).map { ($0 - meant.at).length }.min()!
            guard meant.id != p.picked, gap > 25 else { p.frames(6); continue }
            let off = min(28, 0.3 * gap), a = Double(i) * 2.4, point = meant.at + Vec2(cos(a), sin(a)) * off
            let long = 2 + (i % 5) * 3
            p.frames(9)
            p.down(point)
            p.frames(long)
            p.move(point + Vec2(Double(i % 4) * 4, 3))
            p.frames(long)
            p.up(point + Vec2(Double(i % 4) * 4, 3))
            p.frames(25)
            taps += 1
            if p.picked == meant.id { hits += 1 }
        }
        #expect(taps == 40)
        #expect(hits >= 38, "\(hits) of \(taps)")
        #expect(p.launches.count == log, "a tap did something")
    }
}

@MainActor
struct CyclerNudgingTests {
    @Test(arguments: [true, false])
    func aNudgeFollowsTheRoadThatWasShown(fromEmptySpace: Bool) async throws {
        var p = CyclerPlayer.flying()
        let id = p.first, log = p.launches.count
        p.pick(id)
        let start = fromEmptySpace ? p.empty : p.at(id), camera = p.scene.frameCamera
        try await p.aim(from: start, Vec2(60, -40))
        p.frames(1, every: 0)
        #expect(p.scene.roadPiecesForTesting.ahead > 50)
        #expect(p.scene.roadPiecesForTesting.look == 0, "the road it was on is gone")
        #expect(p.game.aim?.isOnTarget == !fromEmptySpace)
        let shown = try #require(p.game.aim?.shown), nudge = try #require(shown.nudge)
        // Pulled back like a slingshot.
        #expect(nudge.probe == id && nudge.deltaV.x < 0 && nudge.deltaV.y > 0)
        p.up(try #require(p.game.aim?.finger))
        #expect(p.launches.count == log + 1 && p.nudges == [nudge])
        #expect(p.game.look?.road.serial == shown.serial)
        #expect(p.picked == id && p.scene.frameCamera == camera)
        p.expectFlight(along: shown)
    }

    /// Let go of before its road could be worked out, a nudge still counts, and the road that follows has it in it.
    @Test func aRoadAskedForRightAfterANudgeHasTheNudgeInIt() async throws {
        var p = CyclerPlayer.flying()
        let id = p.first
        p.pick(id)
        let game = p.game
        try await p.wait("no road") { game.look != nil && !game.isLookingAhead }
        let old = try #require(game.look?.road)
        let start = p.empty
        p.down(start)
        p.move(start + Vec2(-90, 60))
        p.up(start + Vec2(-90, 60))
        #expect(p.nudges.count == 1)
        try await p.wait("no road after the nudge") { game.look.map { $0.road.serial != old.serial } ?? false }
        let road = try #require(game.look?.road)
        #expect(road.path.positions.last != old.path.positions.last)
        p.expectFlight(along: road)
    }

    @Test func aPickLapsesAFewSecondsAfterANudge() async throws {
        var p = CyclerPlayer.flying()
        p.pick(p.first)
        try await p.aim(from: p.empty, Vec2(50, -30))
        p.frames(600)       // (a hand on it keeps it)
        #expect(p.picked != nil)
        p.up(try #require(p.game.aim?.finger))
        p.frames(230)
        #expect(p.picked != nil)
        p.frames(15)
        #expect(p.picked == nil)
    }

    /// The rules refuse a nudge there isn't the fuel for, whole. So none is asked for, however fast they come.
    @Test func nudgesNeverAskForMoreThanTheProbeHas() throws {
        var p = CyclerPlayer.flying()
        let id = p.first, config = p.game.state.config
        p.pick(id)
        let fuel = try #require(p.game.state.probe(id)?.fuel), start = p.empty
        // All in one step, before any is taken from the tank.
        for _ in 0..<4 {
            p.down(start)
            p.move(start + Vec2(200, 0))
            p.up(start + Vec2(200, 0))
        }
        let sizes = p.nudges.map(\.deltaV.length)
        #expect(abs(sizes.reduce(0, +) - fuel) < 1e-9)
        #expect(sizes.allSatisfy { $0 <= config.maxNudgeDv + 1e-9 } && abs(sizes[0] - config.maxNudgeDv) < 1e-9)
        p.frames(2)
        #expect(try #require(p.game.state.probe(id)).fuel < 1e-6, "one was refused")
    }

    @Test func aPullTakenBackOrInterruptedNudgesNothing() async throws {
        var p = CyclerPlayer.flying()
        p.pick(p.first)
        let start = p.empty
        try await p.aim(from: start, Vec2(50, -30))
        p.move(start + Vec2(4, 2))
        p.frames(1)
        #expect(p.game.aim?.shown == nil)
        p.up(start + Vec2(4, 2))
        #expect(p.nudges.isEmpty)
        p.frames(30)

        // The phone locks with a finger down.
        p.pick(p.first)
        try await p.aim(from: p.empty, Vec2(50, -30))
        p.scene.interrupt()
        p.frames(1, every: 600)
        #expect(p.nudges.isEmpty && p.game.aim == nil && p.picked == p.first)
    }

    /// A light touch leaves an attunement alone, and the arrow's notch is where that ends.
    @Test func gentleNudgesKeepTheStreakAndTheNotchSaysWhich() throws {
        #expect(Pull.gentle(2.5, most: 10) == 0.25)
        #expect(Pull.gentle(2.5, most: 2) == 0)

        var config = CyclerConfig()
        config.startProbes = 10
        var p = CyclerPlayer(config: config)
        for k in 0..<10 {
            let tide = try #require(p.game.session.world.body(Cycler.tide)), a = atan2(tide.velocity.y, tide.velocity.x) + Double(k) * 0.63
            p.game.commit(.launch(Launch(direction: Vec2(cos(a), sin(a)), dv: 3 + Double(k % 3))))
            p.game.skip(steps: 60)
        }
        func carrying() -> Probe? { p.game.state.probes.first { $0.streak > 0 && $0.fuel > 15 } }
        for _ in 0..<60 where carrying() == nil { p.game.skip(steps: 240) }
        let id = try #require(carrying()?.id, "nobody brought anything home")
        p.frames(1)
        p.game.pick(.probe(id))
        func push(_ power: Double) -> Double {
            let long = CyclerTouch.deadZone + (CyclerTouch.fullNudge - CyclerTouch.deadZone) * pow(power, 1 / CyclerTouch.power)
            p.game.beginNudge(of: id, at: .zero, onIt: false)
            p.game.movePull(to: Vec2(long, 0))
            let gentle = p.game.aim?.gentle ?? 0
            p.game.endPull()
            return gentle
        }
        let streak = try #require(p.game.state.probe(id)).streak
        #expect(push(0.249) == 0.25)
        p.game.skip(steps: 1)
        #expect(try #require(p.game.state.probe(id)).streak == streak)
        p.game.skip(steps: 30)
        _ = push(0.251)
        p.game.skip(steps: 1)
        #expect(try #require(p.game.state.probe(id)).streak == 0)
    }

    /// Everything a hand does is in the log: the same log gives the same game.
    @Test func aGameWithNudgesReplays() async throws {
        var p = CyclerPlayer.flying()
        p.pick(p.first)
        try await p.aim(from: p.empty, Vec2(50, -30))
        p.up(try #require(p.game.aim?.finger))
        p.frames(40)
        try await p.aim(from: p.empty, Vec2(-60, 20))
        p.up(try #require(p.game.aim?.finger))
        p.frames(300)
        #expect(p.nudges.count == 2)
        var alone = CyclerSession(config: p.game.state.config)
        for entry in p.launches { try alone.commit(entry.action, atStep: entry.step) }
        alone.advance(steps: p.game.session.step)
        #expect(alone.world == p.game.session.world && alone.state == p.game.session.state)
    }
}

@MainActor
struct CyclerPillTests {
    @Test func theCrossLetsGoAndTheProbeFliesOn() {
        var p = CyclerPlayer.flying()
        let n = p.game.state.probes.count
        p.pick(p.first)
        #expect(p.scene.pill.shown > 0.9)
        p.tap(p.pill(.letGo))
        #expect(p.picked == nil && p.game.state.probes.count == n)
        p.frames(60)
        #expect(p.scene.pill.shown == 0)
        // Down there is empty space again.
        #expect(!p.scene.grab(at: p.pill(.letGo)))
    }

    @Test func aTapOnRetireIsNotEnoughAndAHoldIs() {
        var p = CyclerPlayer.flying()
        let id = p.first, n = p.game.state.probes.count, log = p.launches.count
        p.pick(id)
        p.tap(p.pill(.retire))
        p.frames(30)
        #expect(p.game.state.probes.count == n && p.picked == id && p.scene.pill.held == 0)
        // Slid off it: not pressed any more.
        p.down(p.pill(.retire))
        p.frames(10)
        #expect(p.scene.pill.held > 0)
        p.move(p.pill(.retire) + Vec2(0, 60))
        p.frames(60)
        p.up(p.pill(.retire) + Vec2(0, 60))
        #expect(p.game.state.probes.count == n && p.launches.count == log)

        p.down(p.pill(.retire))
        p.frames(31)
        #expect(p.game.state.probes.count == n)
        p.frames(6)
        #expect(p.game.state.probe(id) == nil && p.picked == nil)
        p.frames(120)       // (still held: nobody else goes)
        p.up(p.pill(.retire))
        #expect(p.game.state.probes.count == n - 1 && p.launches.count == log + 1)
    }

    @Test func aHoldCutShortByTheAppLeavingRetiresNothing() {
        var p = CyclerPlayer.flying()
        let n = p.game.state.probes.count
        p.pick(p.first)
        p.down(p.pill(.retire))
        p.frames(20)
        p.scene.interrupt()
        p.frames(1, every: 600)
        p.frames(60)
        #expect(p.game.state.probes.count == n && p.picked == p.first)
    }

    /// The ring stops filling the moment there is nothing left to retire.
    @Test func aHoldEndsWhenItsProbeIsLost() {
        var p = CyclerPlayer.flying()
        let id = p.first, n = p.game.state.probes.count, log = p.launches.count
        p.pick(id)
        p.down(p.pill(.retire))
        p.frames(15)
        let held = p.scene.pill.held
        #expect(held > 0.3 && held < 1)
        p.game.commit(.retire(id))
        p.frames(2)
        #expect(p.picked == nil && p.scene.pill.press == nil && p.scene.pill.held <= held)
        p.frames(20)
        #expect(p.scene.pill.held == 0)
        p.up(p.pill(.retire))
        #expect(p.game.state.probes.count == n - 1 && p.launches.count == log + 1)
    }

    /// The pill is above everything: a pull that starts on it steers nothing, nor does it move the camera.
    @Test func thePillSwallowsWhatStartsOnIt() {
        var p = CyclerPlayer.flying()
        p.pick(p.first)
        let log = p.launches.count, camera = p.scene.frameCamera, middle = p.scene.pill.middle
        p.down(middle)
        p.move(middle + Vec2(20, 90))
        p.frames(5)
        p.up(middle + Vec2(20, 90))
        p.tap(middle)
        p.tap(middle)
        #expect(p.launches.count == log && p.scene.frameCamera == camera && p.picked == p.first)
    }

    @Test func voiceOverPicksLetsGoAndRetires() throws {
        var p = CyclerPlayer.flying()
        let view = SKView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        view.presentScene(p.scene)
        defer { view.presentScene(nil) }
        func elements() -> [LiveElement] { p.scene.accessibilityElements as? [LiveElement] ?? [] }
        func named(_ label: String) -> LiveElement? { elements().first { $0.accessibilityLabel == label } }
        #expect(elements().map(\.accessibilityLabel) == ["Probe 1", "Probe 2", "Tide", "Cycler"])
        let probe = try #require(named("Probe 1"))
        #expect(probe.accessibilityValue?.contains("fuel 100 percent") == true)
        #expect(!probe.accessibilityTraits.contains(.selected))
        #expect(probe.accessibilityActivate())
        p.frames(30)
        #expect(p.picked == p.first && probe.accessibilityTraits.contains(.selected))
        #expect(elements().map(\.accessibilityLabel) == ["Let go", "Retire", "Probe 1", "Probe 2", "Tide", "Cycler"])
        #expect(named("Probe 1") === probe)
        #expect(elements().allSatisfy { $0.accessibilityHint?.isEmpty == false && $0.frame().width >= 44 && $0.frame().height >= 44 })
        #expect(try #require(named("Let go")).accessibilityActivate())
        p.frames(2)
        #expect(p.picked == nil && named("Retire") == nil)

        #expect(probe.accessibilityActivate())
        p.frames(2)
        #expect(try #require(named("Retire")).accessibilityActivate())
        p.frames(5)
        #expect(p.game.state.probes.count == 1 && p.picked == nil)
        #expect(elements().map(\.accessibilityLabel) == ["Probe 2", "Tide", "Cycler"])
    }
}
