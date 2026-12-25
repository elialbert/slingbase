import CyclerCore
import Foundation
import SlingCore
import SpriteKit
import Testing
@testable import Slingbase

extension CyclerPlayer {
    /// A game where the first ore home brings every stage: Tide has two relay
    /// seeds, three gate seeds and the builder, and has just come to hand.
    static func staged(slots: Int = 3) -> CyclerPlayer {
        var config = CyclerConfig()
        config.stageScale = 0.001
        config.startProbes = slots
        var p = CyclerPlayer(config: config)
        for (degrees, dv) in [(30.0, 6.0), (180, 3)] {
            let a = p.ahead + degrees * .pi / 180
            p.game.commit(.launch(Launch(direction: Vec2(cos(a), sin(a)), dv: dv)))
            p.game.skip(steps: 180)
        }
        for _ in 0..<20_000 where p.game.state.stage == 0 { p.game.skip(steps: 1) }
        for _ in 0..<600 where p.game.state.stage < Cycler.stages.count { p.frames(1) }
        p.frames(30)
        return p
    }

    /// A game that has just come to `stage`, with Tide in hand and nothing flying. (At 3 there is one seed of each kind.)
    static func at(stage: Int) -> CyclerPlayer {
        var p = CyclerPlayer(scene: CyclerScene(game: CyclerGame(session: CyclerSession(stage: stage))))
        p.frames(2)
        p.game.onEvent?(.stage(stage))
        p.frames(40)
        return p
    }

    /// The way Tide is going.
    var ahead: Double {
        let v = game.session.world.body(Cycler.tide)!.velocity
        return atan2(v.y, v.x)
    }

    var thing: CyclerThing? { game.picked?.thing }
    var seeds: [Probe] { game.state.probes.filter { $0.seed != nil } }
    var actions: [CyclerAction] { game.session.log.map(\.action) }

    /// Flings a seed with a finger, and waits until it is in hand with its pill up.
    mutating func flingSeed(_ kind: SeedKind, _ pull: Vec2 = Vec2(30, -60)) async throws {
        if thing != .tide {
            tap(tide)
            frames(30)
        }
        tap(pill(.seed(kind)))
        #expect(game.load == .seed(kind))
        try await aim(pull)
        up(try #require(game.aim?.finger))
        frames(90)
    }

    mutating func hold(_ button: CyclerPill.Button, frames n: Int) {
        let at = pill(button)
        down(at)
        frames(n)
        up(at)
        frames(2)
    }

    /// A station unfolded by hand, in hand.
    mutating func build(_ kind: SeedKind) async throws -> Station {
        try await flingSeed(kind)
        let id = try #require(seeds.first?.id)
        for _ in 0..<2000 where game.track(for: id) == nil { frames(1) }
        hold(.unfold, frames: 30)
        frames(30)
        return try #require(game.state.stations.last)
    }

    /// Somewhere nothing is near, stations included.
    var clear: Vec2 {
        let things = ([Cycler.tide] + game.state.probes.map(\.id)).map(at) + game.state.stations.compactMap { scene.screenPoint(of: $0.id) }
        for y in stride(from: 300.0, to: -250, by: -25) {
            for x in stride(from: -120.0, through: 120, by: 30) where things.allSatisfy({ ($0 - Vec2(x, y)).length > 90 }) { return Vec2(x, y) }
        }
        Issue.record("nowhere is empty")
        return .zero
    }
}

/// After the building section of the web's scripts/toys-check.mjs.
@MainActor
struct CyclerBuildingTests {
    @Test func aNewSeedBringsTideToHandAndChoosesNothing() {
        var p = CyclerPlayer.staged()
        #expect(p.game.state.stage == Cycler.stages.count)
        #expect(p.thing == .tide && p.game.chosen == nil)
        #expect(p.scene.pill.buttons == [.letGo, .dart, .seed(.relay), .seed(.gate), .builder, .startOver])
        #expect(p.scene.pill.shown > 0.9 && p.scene.flashes.chip > 0)
        if case .seed = p.game.load { Issue.record("a seed was chosen") }
        // It stays 7 s from when the last came (half a second of them gone), then lapses.
        p.frames(6 * 60)
        #expect(p.thing == .tide)
        p.frames(60)
        #expect(p.thing == nil && p.game.chosen == nil)
    }

    @Test func aStageDoesNotTakeASeedOutOfTheHand() async throws {
        var p = CyclerPlayer.staged()
        try await p.flingSeed(.relay)
        let id = try #require(p.seeds.first?.id)
        p.game.onEvent?(.stage(5))
        p.frames(2)
        #expect(p.thing == .probe(id) && p.scene.flashes.chip > 0)
    }

    @Test func aTapOnAChipChoosesAndAnotherTakesItBack() {
        var p = CyclerPlayer.staged()
        p.tap(p.pill(.seed(.gate)))
        #expect(p.game.load == .seed(.gate))
        p.tap(p.pill(.seed(.relay)))
        #expect(p.game.load == .seed(.relay))
        p.tap(p.pill(.seed(.relay)))
        #expect(p.game.chosen == nil)
        // Chosen, it stays so after the pill has gone.
        p.tap(p.pill(.seed(.gate)))
        p.tap(p.pill(.letGo))
        p.frames(60)
        #expect(p.thing == nil && p.game.load == .seed(.gate))
        #expect(p.game.session.log.count == 2, "choosing isn't an action")
    }

    @Test func theDartTappedAgainIsHeavyOrLightWhenAHeavyOneIsDue() async throws {
        var p = CyclerPlayer.staged(slots: 4)
        #expect(p.game.load == .heavy)
        p.tap(p.pill(.dart))
        #expect(p.game.load == .light)
        p.tap(p.pill(.dart))
        #expect(p.game.load == .heavy)
        p.tap(p.pill(.dart))
        try await p.aim(Vec2(60, 20))
        p.up(try #require(p.game.aim?.finger))
        guard case let .launch(launch) = p.actions.last else { return #expect(Bool(false), "not a launch") }
        #expect(launch.load == .light)

        // None due: the dart is only a dart.
        var q = CyclerPlayer.staged(slots: 3)
        q.tap(q.pill(.dart))
        #expect(q.game.load == .light && !q.game.prefersLight)
    }

    @Test func aSeedFlungIsInHandAndTheNextLaunchIsAProbeAgain() async throws {
        var p = CyclerPlayer.at(stage: 3)
        p.tap(p.pill(.seed(.gate)))
        let start = p.tide
        p.down(start)
        p.move(start + Vec2(30, -60))
        p.frames(1)
        #expect(p.scene.buildForTesting.isShowing, "the L-points show while it is aimed")
        let game = p.game
        try await p.wait("no road") { game.aim?.shown != nil }
        let road = try #require(p.game.aim?.shown)
        p.up(start + Vec2(30, -60))
        #expect(p.game.chosen == nil, "a probe again, at once")
        p.frames(90)
        let seed = try #require(p.seeds.first)
        #expect(p.seeds.count == 1 && seed.seed == .gate && seed.id == road.probe)
        #expect(p.thing == .probe(seed.id) && p.scene.pill.buttons == [.letGo, .unfold, .retire])
        // It stays, untouched, for as long as it flies.
        p.frames(20 * 60)
        #expect(p.thing == .probe(seed.id) || p.game.state.probe(seed.id) == nil)
        // Its chip has nothing left behind it: dim, and a tap is refused with a shake.
        p.tap(p.tide)
        p.frames(30)
        #expect(p.thing == .tide)
        p.tap(p.pill(.seed(.gate)))
        #expect(p.game.chosen == nil && p.scene.pill.refused == .seed(.gate) && p.scene.pill.shake > 0.9)
        p.frames(30)
        #expect(p.scene.pill.shake == 0)
    }

    @Test func aSeedIsSteeredAlongItsRoadAndLetGoOf() async throws {
        var p = CyclerPlayer.staged()
        try await p.flingSeed(.relay)
        let id = try #require(p.seeds.first?.id), from = p.clear
        try await p.aim(from: from, Vec2(60, 30))
        let road = try #require(p.game.aim?.shown)
        #expect(road.probe == id)
        p.up(try #require(p.game.aim?.finger))
        #expect(p.nudges.count == 1)
        p.expectFlight(along: road, samples: 60)
        p.tap(p.pill(.letGo))
        #expect(p.thing == nil && p.game.state.probe(id) != nil)
    }

    @Test func aTapOnUnfoldIsNotEnoughAndAHoldIsAndTheStationIsInHand() async throws {
        var p = CyclerPlayer.staged()
        try await p.flingSeed(.gate)
        let id = try #require(p.seeds.first?.id)
        for _ in 0..<2000 where p.game.track(for: id) == nil { p.frames(1) }
        let track = try #require(p.game.track(for: id))
        #expect(p.scene.buildForTesting.isShowing && (track.snap != nil || p.scene.buildForTesting.dashes > 20))
        p.tap(p.pill(.unfold))
        p.frames(20)
        #expect(p.game.state.stations.isEmpty && p.seeds.count == 1)

        p.down(p.pill(.unfold))
        p.frames(22)
        #expect(p.game.state.stations.isEmpty)
        p.frames(6)
        p.up(p.pill(.unfold))
        let gate = try #require(p.game.state.stations.first)
        #expect(p.game.state.stations.count == 1 && gate.kind == .gate && p.seeds.isEmpty)
        #expect(p.thing == .station(gate.id))
        p.frames(20)
        #expect(p.scene.pill.buttons == [.letGo, .foldUp] && !p.scene.buildForTesting.isShowing)
        #expect(p.actions.filter { $0 == .deploy(id) }.count == 1)
    }

    /// Thrown straight out as hard as it goes, a seed is for a while on no ellipse worth keeping.
    @Test func unfoldIsRefusedWhereThereIsNoTrack() async throws {
        var p = CyclerPlayer.staged()
        try await p.flingSeed(.relay, Vec2(angle: p.ahead + .pi, length: 130))
        let id = try #require(p.seeds.first?.id), start = p.clear
        // On, ahead, until it is too stretched to settle.
        for _ in 0..<6 where p.game.track(for: id) != nil {
            let v = try #require(p.game.session.world.body(id)).velocity
            p.down(start)
            p.move(start + Vec2(angle: atan2(v.y, v.x) + .pi, length: 160))
            p.up(start + Vec2(angle: atan2(v.y, v.x) + .pi, length: 160))
            p.frames(40)
        }
        try #require(p.game.track(for: id) == nil && p.game.state.probe(id) != nil)
        p.frames(20)
        let log = p.launches.count
        p.hold(.unfold, frames: 30)
        #expect(p.launches.count == log && p.game.state.stations.isEmpty && p.thing == .probe(id))
        #expect(p.scene.pill.refused == .unfold && p.scene.pill.shake > 0)
    }

    @Test func holdingRetireCallsASeedHome() async throws {
        var p = CyclerPlayer.staged()
        try await p.flingSeed(.gate)
        #expect(p.game.seedsReady(.gate) == 2)
        p.hold(.retire, frames: 40)
        #expect(p.seeds.isEmpty && p.thing == nil && p.game.state.returningSeeds.count == 1)
        p.frames(4 * 60)
        #expect(p.game.seedsReady(.gate) == 3)
    }

    @Test func aPullAnywhereTurnsThePickedGateAndNothingElse() async throws {
        var p = CyclerPlayer.staged()
        let gate = try await p.build(.gate)
        // (the view comes back from the seed's road)
        p.frames(240)
        let log = p.launches.count, camera = p.scene.frameCamera, from = p.clear
        #expect(p.thing == .station(gate.id) && gate.turn == 0)
        // Pulled out and taken back: nothing.
        p.down(from)
        p.move(from + Vec2(60, 0))
        p.frames(2)
        p.move(from + Vec2(8, 0))
        p.up(from + Vec2(8, 0))
        #expect(p.launches.count == log)
        p.frames(30)

        p.down(from)
        p.move(from + Vec2(0, 80))
        p.frames(5)
        let turn = try #require(p.game.aim?.turn)
        #expect(abs(p.game.clock.rate - 1) > 0.1, "the clock slows")
        p.up(from + Vec2(0, 80))
        #expect(p.launches.count == log + 1)
        guard case let .aimGate(id, asked) = p.actions.last else { return #expect(Bool(false), "not a turn") }
        #expect(id == gate.id && abs(asked - turn) < 0.05)
        p.frames(2)
        let turned = try #require(p.game.state.station(gate.id))
        #expect(turned.turn == asked && p.scene.frameCamera == camera)
        // Pulled up, it pushes down.
        let axis = gateAxis(turned, atStep: p.game.session.step, dt: p.game.dt)
        #expect(sin(axis) < -0.9)
        p.frames(200)
        #expect(p.thing != nil)
        p.frames(60)
        #expect(p.thing == nil, "4 s after a turn it lapses")
    }

    @Test func aGateLeansToItsFourWays() {
        for k in 0..<4 {
            let way = 0.7 + Double(k) * .pi / 2
            let near = Pull.detent(way + 0.05, ahead: 0.7, ways: 4, degrees: CyclerTouch.turnDetentDegrees)
            #expect(near.locked && abs((near.angle - way).remainder(dividingBy: 2 * .pi)) < 0.02)
        }
        let free = Pull.detent(0.7 + 0.5, ahead: 0.7, ways: 4, degrees: CyclerTouch.turnDetentDegrees)
        #expect(!free.locked && free.angle == 1.2)
    }

    @Test func holdingFoldUpTakesTheStationAwayAndItsSeedComesHome() async throws {
        var p = CyclerPlayer.staged()
        _ = try await p.build(.gate)
        p.tap(p.pill(.foldUp))
        p.frames(10)
        #expect(p.game.state.stations.count == 1, "a tap isn't enough")
        p.hold(.foldUp, frames: 40)
        #expect(p.game.state.stations.isEmpty && p.thing == nil)
        #expect(p.game.state.returningSeeds.map(\.kind) == [.gate])
        p.frames(9 * 60)
        #expect(p.game.state.returningSeeds.isEmpty && p.game.seedsReady(.gate) == 3)
    }

    /// A relay is only picked; a pull with it in hand moves the camera.
    @Test func aRelayIsPickedByATapAndHasNothingToPull() async throws {
        var p = CyclerPlayer.staged()
        let relay = try await p.build(.relay)
        p.tap(p.pill(.letGo))
        p.frames(30)
        let at = try #require(p.scene.screenPoint(of: relay.id)), log = p.launches.count
        p.tap(at)
        #expect(p.thing == .station(relay.id))
        let from = p.clear, middle = p.scene.frameCamera.camera.center
        p.down(from)
        p.move(from + Vec2(40, 0))
        p.up(from + Vec2(40, 0))
        #expect(p.game.aim == nil && p.launches.count == log && p.scene.frameCamera.camera.center != middle)
    }

    @Test func theFirstTapOnTidePicksItEvenWithNothingToFling() {
        var config = CyclerConfig()
        config.startProbes = 1
        var p = CyclerPlayer(config: config)
        p.tap(p.tide)
        p.frames(30)
        #expect(p.thing == .tide && p.scene.pill.buttons == [.letGo, .startOver])
        // In hand, a pull from anywhere launches,
        let from = p.empty
        p.down(from)
        p.move(from + CyclerSceneTests.pull)
        p.up(from + CyclerSceneTests.pull)
        #expect(p.launches.count == 1 && p.thing == .tide)
        // and with none left, a tap still picks it.
        p.frames(5 * 60)
        #expect(p.thing == nil)
        p.tap(p.tide)
        #expect(p.thing == .tide && p.launches.count == 1)
    }

    /// The road the app shows bends through a gate exactly as the probe does.
    @Test func aRoadThroughAGateIsTheFlight() async throws {
        var p = CyclerPlayer.staged(slots: 5)
        let gate = try await p.build(.gate)
        // Turned square to its way, so its push shows.
        let from = p.clear, heading = gate.orbit.heading(atStep: Double(p.game.session.step), dt: p.game.dt)
        p.down(from)
        p.move(from + Vec2(angle: heading + .pi / 2, length: 60))
        p.up(from + Vec2(angle: heading + .pi / 2, length: 60))
        p.frames(2)
        p.tap(p.pill(.letGo))
        p.frames(5)
        let turned = try #require(p.game.state.station(gate.id))
        #expect(abs(abs(turned.turn) - .pi / 2) < 0.1)

        // A pull whose road goes well inside the gate, soon.
        let config = p.game.state.config, session = p.game.session, lead = session.step + Cycler.lead + 1
        var best: (pull: Vec2, away: Double)?
        search: for k in 0..<72 {
            for power in [0.4, 0.7, 1.0] {
                let a = Double(k) * .pi / 36 + 0.01
                let launch = Launch(direction: Vec2(angle: a), dv: power * config.maxLaunchDv, load: .light)
                guard var ahead = session.predictor(launch: launch, atStep: lead) else { continue }
                let path = try ahead.run(seconds: 30)
                for (step, place) in zip(path.steps, path.positions) {
                    let away = (place - turned.orbit.position(atStep: Double(step), dt: p.game.dt)).length
                    guard away < best?.away ?? 14 else { continue }
                    let long = CyclerTouch.deadZone + (CyclerTouch.fullPull - CyclerTouch.deadZone) * pow(power, 1 / CyclerTouch.power)
                    best = (Vec2(angle: a + .pi, length: long), away)
                }
                if let best, best.away < 6 { break search }
            }
        }
        let pull = try #require(best?.pull, "no launch goes through the gate")
        var fired: [CyclerEvent] = []
        p.scene.onEvent = { if case .gate = $0 { fired.append($0) } }
        try await p.aim(pull)
        p.frames(1, every: 0)
        let road = try #require(p.game.aim?.shown), pass = try #require(road.reading.gates.first, "the road misses the gate")
        #expect(pass.place == gate.id)
        p.up(try #require(p.game.aim?.finger))
        p.expectFlight(along: road, samples: min(road.path.steps.count - 4, pass.sample + 120))
        #expect(fired.contains(.gate(probe: road.probe, station: gate.id)))
    }

    @Test func aRoadFromBeforeAGateWasTurnedIsNotShown() async throws {
        var p = CyclerPlayer.staged()
        _ = try await p.build(.gate)
        try await p.aim(CyclerSceneTests.pull)
        p.up(try #require(p.game.aim?.finger))
        #expect(p.game.look != nil)
        p.frames(20)
        let id = p.game.state.stations[0].id
        p.game.pick(.station(id))
        let from = p.clear
        p.down(from)
        p.move(from + Vec2(0, 80))
        p.up(from + Vec2(0, 80))
        #expect(p.game.look == nil)
    }

    @Test func aGameWithBuildingReplays() async throws {
        var p = CyclerPlayer.staged()
        let gate = try await p.build(.gate), from = p.clear
        p.down(from)
        p.move(from + Vec2(50, 50))
        p.up(from + Vec2(50, 50))
        p.frames(300)
        p.game.pick(.station(gate.id))
        p.frames(30)
        p.hold(.foldUp, frames: 40)
        p.frames(60)
        #expect(p.game.state.stations.isEmpty)
        var alone = CyclerSession(config: p.game.state.config)
        for entry in p.launches { try alone.commit(entry.action, atStep: entry.step) }
        alone.advance(steps: p.game.session.step)
        #expect(alone.world == p.game.session.world && alone.state == p.game.session.state)
    }

    /// The app leaves with a finger holding unfold: nothing unfolds, and the seed is still in hand.
    @Test func aHoldCutShortUnfoldsNothing() async throws {
        var p = CyclerPlayer.staged()
        try await p.flingSeed(.relay)
        let seed = p.thing
        p.down(p.pill(.unfold))
        p.frames(12)
        p.scene.interrupt()
        p.frames(1, every: 600)
        p.frames(60)
        #expect(p.game.state.stations.isEmpty && p.thing == seed && seed?.probe != nil)
    }

    /// The finger that unfolded a seed is still down when another lands, or the app leaves: the station stays in hand.
    @Test(arguments: [true, false]) func aFingerTooManyAfterUnfoldingKeepsTheStation(isSecondFinger: Bool) async throws {
        var p = CyclerPlayer.staged()
        try await p.flingSeed(.gate)
        let seed = try #require(p.seeds.first?.id)
        for _ in 0..<2000 where p.game.track(for: seed) == nil { p.frames(1) }
        p.down(p.pill(.unfold))
        p.frames(30)
        let gate = try #require(p.game.state.stations.first)
        #expect(p.thing == .station(gate.id))
        if isSecondFinger { p.secondFinger(Vec2(0, 200)) } else { p.scene.interrupt() }
        p.frames(30)
        #expect(p.thing == .station(gate.id) && p.scene.pill.buttons == [.letGo, .foldUp])
    }

    /// Chips, refusals and a turned gate are heard, each once, and only when they happen.
    @Test func choosingRefusingAndTurningAreHeard() async throws {
        var p = CyclerPlayer.at(stage: 3)
        let feedback = CyclerFeedback(speaker: CyclerSpeaker(), haptics: CyclerHaptics(), sound: CyclerSound(note: { _ in }, buzz: { _ in }, pad: { _ in }))
        feedback.attach(to: p.scene)
        var cues: [CyclerCue] = []
        feedback.onCue = {
            switch $0 {
            case .chip, .deny, .turn: cues.append($0)
            default: break
            }
        }
        p.scene.onTouch?()
        p.tap(p.pill(.seed(.gate)))
        p.tap(p.pill(.seed(.gate)))
        #expect(cues == [.chip(on: true), .chip(on: false)])
        cues = []
        _ = try await p.build(.gate)
        #expect(cues == [.chip(on: true)], "unfolding has its own sound")
        cues = []
        let from = p.clear
        p.down(from)
        p.move(from + Vec2(0, 80))
        p.up(from)
        #expect(cues.isEmpty, "taken back")
        p.frames(30)
        p.down(from)
        p.move(from + Vec2(0, 80))
        p.up(from + Vec2(0, 80))
        #expect(cues == [.turn])
        cues = []
        p.game.pick(.tide)
        p.frames(30)
        p.tap(p.pill(.seed(.gate)))
        #expect(cues == [.deny])
    }

    /// A relay unfolded at the L-point, and in the slot, a gate has left takes its own colour.
    @Test func aTrackReusedTakesTheNewColour() {
        let track = OrbitNode(z: 0), orbit = CyclerSystem.classic.lagrangeTracks[0].orbit
        track.show(orbit, star: .zero, scale: 1, .cyan, alpha: 1)
        let path = track.node.path
        track.show(orbit, star: .zero, scale: 1, .orange, alpha: 1)
        #expect(track.node.strokeColor == .orange && track.node.path == path)
    }

    @Test func tidesLightFollowsItsFlow() {
        var light = CyclerFlowLight()
        func run(_ seconds: Double, _ want: Double) { for _ in 0..<Int(seconds * 60) { light.frame(1 / 60, toward: want) } }
        #expect(light.rim == 0 && light.part == 0)
        run(1.5, Cycler.flowFull)
        #expect(abs(light.part - (1 - exp(-1))) < 0.01)
        run(15, Cycler.flowFull)
        #expect(light.rim == 1 && light.aurora == 1 && light.shine > 0.99)
        run(4, 0)
        #expect(abs(light.part - exp(-1)) < 0.01 && light.shine == 0)
        run(60, 0.1 * Cycler.flowFull)
        #expect(light.rim < 0.001)
        run(60, 0.24 * Cycler.flowFull)
        #expect(light.rim > 0.99 && light.aurora < 0.001)
        run(60, 0.55 * Cycler.flowFull)
        #expect(light.aurora > 0.99 && light.shine < 0.001)
    }

    @Test func voiceOverBuilds() async throws {
        var p = CyclerPlayer.staged()
        let view = SKView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        view.presentScene(p.scene)
        defer { view.presentScene(nil) }
        p.frames(2)
        func elements() -> [LiveElement] { p.scene.accessibilityElements as? [LiveElement] ?? [] }
        func named(_ label: String) throws -> LiveElement { try #require(elements().first { $0.accessibilityLabel == label }, "no \(label)") }
        func check() { #expect(elements().allSatisfy { $0.accessibilityHint?.isEmpty == false && $0.frame().width >= 44 && $0.frame().height >= 44 }) }
        #expect(elements().prefix(4).map(\.accessibilityLabel) == ["Let go", "Probe", "Relay seed", "Gate seed"])
        check()
        #expect(try named("Tide").accessibilityValue?.contains("a minute") == true)
        #expect(try named("Gate seed").accessibilityValue == "3 at home")
        #expect(try named("Gate seed").accessibilityActivate())
        #expect(p.game.chosen == .seed(.gate))
        #expect(try named("Gate seed").accessibilityTraits.contains(.selected))

        try await p.aim(Vec2(30, -60))
        p.up(try #require(p.game.aim?.finger))
        p.frames(90)
        #expect(elements().prefix(3).map(\.accessibilityLabel) == ["Let go", "Unfold", "Call home"])
        check()
        _ = try named("Gate seed in flight")
        let id = try #require(p.seeds.first?.id)
        for _ in 0..<2000 where p.game.track(for: id) == nil { p.frames(1) }
        #expect(try named("Unfold").accessibilityHint == "Hold to unfold the seed into a station")
        #expect(try named("Unfold").accessibilityValue?.hasPrefix("Can't") == false)
        #expect(try named("Unfold").accessibilityActivate())
        p.frames(5)
        let gate = try named("Sling gate")
        #expect(gate.accessibilityValue == "Pushes ahead" && gate.accessibilityTraits.contains(.selected))
        #expect(elements().prefix(2).map(\.accessibilityLabel) == ["Let go", "Fold up"])
        check()
        #expect(try named("Tide").accessibilityActivate())
        #expect(p.thing == .tide)
        #expect(gate.accessibilityActivate())
        p.frames(2)
        #expect(try named("Fold up").accessibilityActivate())
        p.frames(5)
        #expect(p.game.state.stations.isEmpty && !elements().contains { $0.accessibilityLabel == "Sling gate" })
    }
}

private extension Vec2 {
    init(angle: Double, length: Double = 1) { self.init(length * cos(angle), length * sin(angle)) }
}
