import CyclerCore
import Foundation
import SlingCore
import SpriteKit
import Testing
@testable import Slingbase

extension CyclerPlayer {
    /// A game at the builder's stage, with rings of its first planets built this far.
    static func late(_ system: CyclerSystem = .classic, rings: [Double] = [], size: CGSize = CGSize(width: 390, height: 844), speed: Double = 1) -> CyclerPlayer {
        var config = CyclerConfig()
        config.speed = speed
        let session = CyclerSession(config: config, system: system, stage: Cycler.builderStage, rings: rings)
        return CyclerPlayer(scene: CyclerScene(game: CyclerGame(session: session), size: size))
    }

    /// The builder on its way to `planet`, this many game seconds from it, and in hand.
    static func sending(to planet: BodyID = CyclerSystem.classic.planets[1].id, short seconds: Double, rings: [Double] = [],
                        size: CGSize = CGSize(width: 390, height: 844)) async throws -> CyclerPlayer {
        var p = late(rings: rings, size: size)
        let (launch, step) = try #require(p.game.session.arrival(at: planet))
        p.game.skip(steps: step - p.game.session.step)
        p.game.commit(.launch(launch))
        p.game.skip(steps: 1)
        let id = try #require(p.game.state.probes.first { $0.isBuilder }?.id)
        var road = try #require(p.game.session.predictor(probe: id))
        let end = try #require(try road.run().end)
        #expect(end.reason == nil && end.body == planet)
        let left = end.step - p.game.session.step - Int(seconds * 120)
        try #require(left >= 0, "the whole flight is shorter")
        p.game.skip(steps: left)
        p.frames(40)
        let game = p.game
        try await p.wait("no road") { game.look != nil }
        #expect(p.thing == .probe(id))
        return p
    }
}

/// The endgame in the scene (0029): the builder's chip, its road and arrival, and the rings.
@MainActor
struct CyclerEndgameTests {
    static let dune = CyclerSystem.classic.planets[1].id, atlas = CyclerSystem.classic.planets[2].id
    nonisolated static let sizes = [CGSize(width: 390, height: 844), CGSize(width: 844, height: 390)]

    // MARK: The chip

    @Test func theLastStageBringsTideToHandWithTheBuilderOnItsPill() {
        var p = CyclerPlayer.late(), cues: [CyclerCue] = []
        let feedback = CyclerFeedback()
        feedback.attach(to: p.scene)
        feedback.touched()
        feedback.onCue = { cues.append($0) }
        p.game.onEvent?(.stage(Cycler.builderStage))
        p.frames(40)
        #expect(p.thing == .tide && p.game.chosen == nil && p.scene.flashes.chip > 0 && cues.contains(.stage(8)))
        #expect(p.scene.pill.buttons == [.letGo, .dart, .seed(.relay), .seed(.gate), .builder, .startOver])
        // It is on a phone 375 points wide.
        #expect(p.scene.pill.halfWidth * 2 < 375 - 20)
        // A stage before it, there is none.
        let q = CyclerPlayer(scene: CyclerScene(game: CyclerGame(session: CyclerSession(stage: Cycler.builderStage - 1))))
        #expect(!CyclerPill.buttons(for: .tide, in: q.game.state).contains(.builder))
    }

    @Test func theChipIsATapAndIsRefusedWhileTheBuilderIsAway() async throws {
        var p = CyclerPlayer.late()
        p.tap(p.tide)
        p.frames(30)
        p.tap(p.pill(.builder))
        #expect(p.game.chosen == .builder && p.game.load == .builder && p.game.canLaunch)
        p.tap(p.pill(.builder))
        #expect(p.game.chosen == nil)
        p.tap(p.pill(.seed(.gate)))
        p.tap(p.pill(.builder))
        #expect(p.game.load == .builder)

        // Flung with a finger, it is in hand and stays, and a probe is next.
        let ready = p.game.probesReady
        try await p.aim(Vec2(30, -60))
        p.up(try #require(p.game.aim?.finger))
        #expect(p.game.chosen == nil && !p.game.isBuilderReady && p.game.probesReady == ready)
        p.frames(90)
        let builder = try #require(p.game.state.probes.first)
        #expect(builder.isBuilder && p.thing == .probe(builder.id) && p.scene.pill.buttons == [.letGo, .retire] && p.scene.isBuilderShowingForTesting)
        p.frames(14 * 60)
        #expect(p.thing == .probe(builder.id))
        p.tap(p.pill(.letGo))
        p.frames(30)
        p.tap(p.tide)
        p.frames(30)
        p.tap(p.pill(.builder))
        #expect(p.game.chosen == nil && p.scene.pill.refused == .builder)

        // Called home with a hold, it is on its way back for ten seconds.
        p.game.pick(.probe(builder.id))
        p.frames(40)
        p.hold(.retire, frames: 40)
        p.frames(5)
        #expect(p.game.state.probes.isEmpty && p.game.state.builderBack != nil && !p.scene.isBuilderShowingForTesting)
        p.game.skip(steps: 1201)
        #expect(p.game.choose(.builder))
    }

    // MARK: The road and the arrival

    /// By finger from the pill to the panel: where the road ends is where, and when, it converts.
    @Test(arguments: sizes) func theRoadEndsWhereThePlanetIsConverted(size: CGSize) async throws {
        var p = CyclerPlayer.late(size: size)
        let (launch, step) = try #require(p.game.session.arrival(at: Self.dune))
        #expect(p.game.choose(.builder))
        p.game.skip(steps: step - Cycler.lead - p.game.session.step)
        let pull = CyclerTouch.deadZone + (CyclerTouch.fullPull - CyclerTouch.deadZone) * pow(launch.dv / p.game.state.config.maxLaunchDv, 1 / CyclerTouch.power)
        try await p.aim(launch.direction * -pull)
        let road = try #require(p.game.aim?.shown), plan = try #require(road.planned)
        #expect(road.path.converts == Self.dune && road.reading.converts?.place == Self.dune && !road.crashes && plan.launch.load == .builder)
        try await p.fly(1)
        #expect(p.isFramed(slack: 1), "the road and the planet at its end are in view")
        let shown = try #require(p.game.aim?.shown), last = try #require(shown.path.end)
        #expect(shown.path.converts == Self.dune)
        p.up(try #require(p.game.aim?.finger))
        var converted: (step: Int, position: Vec2)?
        p.scene.onEvent = { [game = p.game] in
            if case let .convert(_, planet, position) = $0, planet == Self.dune { converted = (game.state.rings[planet]!.born, position) }
        }
        for _ in 0..<60 * 90 where converted == nil { p.frames(1) }
        let arrival = try #require(converted)
        #expect(arrival.step == last.step && arrival.position == last.position)
        #expect(p.game.state.rings.map(\.planet) == [Self.dune] && p.thing == nil)
    }

    /// The mark at the road's end has nothing across its rings, which would forbid: the panel is outside them on both sides, at any zoom.
    @Test(arguments: [0.3, 0.7, 1.4, 4]) func theMarkOfAConversionIsClearInside(scale: Double) {
        for planet in CyclerSystem.classic.slingers {
            let r = CyclerSlingers.radius(of: planet, scale: scale), rings = CyclerRoadView.markRings
            let reach = CyclerRoadView.markReach(planetRadius: r, orbitRadius: planet.orbitRadius, scale: scale)
            #expect(2 * planet.orbitRadius * sin(reach.from / 2) * scale > r + rings.outer + rings.pulse)
            #expect((reach.to - reach.from) * planet.orbitRadius * scale >= 40)
        }
    }

    @Test(arguments: sizes) func aPlanetFoldsOpenInViewAndTheCameraGoesHome(size: CGSize) async throws {
        var p = try await CyclerPlayer.sending(short: 6, size: size)
        for _ in 0..<600 where p.game.state.rings.isEmpty { p.frames(1) }
        #expect(p.scene.beheldForTesting == Self.dune)
        let ring = try #require(p.scene.ringLight.rings.first)
        #expect(ring.planet == Self.dune && ring.open < 0.05 && ring.halfAngle < 0.02)
        #expect(ring.touch.length > 5, "it comes from where the builder was")
        p.frames(45)
        #expect((0.4...0.6).contains(p.scene.ringLight.rings[0].open) && p.scene.panelsForTesting.shown == 1)
        p.frames(50)
        let at = p.at(Self.dune)
        #expect(p.scene.ringLight.rings[0].open == 1 && abs(p.scene.ringLight.rings[0].halfAngle - p.game.state.rings[0].halfAngle) < 1e-9)
        #expect(abs(at.x) < size.width / 2 - 20 && abs(at.y) < size.height / 2 - 20)
        p.frames(6 * 60)
        #expect(p.scene.beheldForTesting == nil && p.camera == p.scene.framingForTesting.home.view)
    }

    /// Something else in hand, a finger down or a camera the player has moved: it stays where it is.
    @Test(arguments: ["pick", "finger", "camera"]) func anArrivalDoesNotTakeTheCamera(from: String) async throws {
        var p = try await CyclerPlayer.sending(short: 4)
        switch from {
        case "pick": p.game.pick(.tide, for: 100)
        case "finger": p.down(p.empty)
        default: p.scene.pan(by: Vec2(120, 90))
        }
        p.frames(1)
        for _ in 0..<600 where p.game.state.rings.isEmpty {
            if from == "finger" { p.game.skip(steps: 1) }
            p.frames(1)
        }
        #expect(p.game.state.rings.count == 1 && p.scene.beheldForTesting == nil)
    }

    /// The builder let go of, and then the view moved by hand until the planet is out of it: it is the player's, and stays. Not moved, it looks.
    @Test(arguments: [true, false]) func aViewMovedAfterTheBuilderWasLetGoOfStays(isMoved: Bool) async throws {
        var p = try await CyclerPlayer.sending(short: 6)
        p.tap(p.pill(.letGo))
        p.frames(2)
        #expect(p.thing == nil)
        if isMoved {
            let from = p.empty, by = Vec2(p.at(Self.dune).x > 0 ? 150 : -150, 0)
            for _ in 0..<2 {
                p.down(from)
                for k in 1...6 {
                    p.move(from + by * (Double(k) / 6))
                    p.frames(1)
                }
                p.up(from + by)
                p.frames(2)
            }
        }
        #expect(p.game.state.rings.isEmpty && !p.scene.fingersForTesting.areDown)
        let camera = p.camera
        for _ in 0..<600 where p.game.state.rings.isEmpty { p.frames(1) }
        #expect(p.game.state.rings.count == 1)
        #expect(p.scene.beheldForTesting == (isMoved ? nil : Self.dune))
        guard isMoved else { return }
        #expect(camera == p.scene.framingForTesting.home.view)
        p.frames(180)
        #expect(p.camera == camera)
    }

    // MARK: Rings

    /// Ore comes in bursts; tile is laid all the time, and what is drawn is never more than there is.
    @Test func aRingIsLaidSteadilyAndClosesOnce() {
        var session = CyclerSession(stage: Cycler.builderStage, rings: [0.5]), light = CyclerRingLight(session.state.rings)
        #expect(light.rings[0].laid == session.state.rings[0].built && light.rings[0].open == 1 && light.rings[0].pulse == nil)
        let more = CyclerSession(stage: Cycler.builderStage, rings: [0.52]).state.rings, closed = CyclerSession(stage: Cycler.builderStage, rings: [1]).state.rings
        var last = light.rings[0].laid, still = 0
        for _ in 0..<120 {
            light.frame(1 / 60, more)
            let laid = light.rings[0].laid
            #expect(laid <= more[0].built && laid >= last)
            if laid == last { still += 1 }
            last = laid
        }
        #expect(still == 0 && light.rings[0].glint > 0.5 && !light.rings[0].isWhole)
        for _ in 0..<900 { light.frame(1 / 60, more) }
        #expect(light.rings[0].laid == more[0].built && light.rings[0].glint == 0)

        var begun = 0, seconds = 0.0
        for _ in 0..<600 {
            let was = light.rings[0].pulse
            light.frame(1 / 60, closed)
            if was == nil, light.rings[0].pulse != nil { begun += 1 }
            if light.rings[0].pulse != nil { seconds += 1 / 60 }
        }
        #expect(begun == 1 && abs(seconds - CyclerRingLight.pulseSeconds) < 0.1 && light.rings[0].isWhole && light.rings[0].halfAngle == .pi)
        // One that was closed when the game was opened is only there.
        session = CyclerSession(stage: Cycler.builderStage, rings: [1])
        light = CyclerRingLight(session.state.rings)
        light.frame(1 / 60, session.state.rings)
        #expect(light.rings[0].pulse == nil && light.rings[0].isWhole)
    }

    /// In the scene, by ore a probe brings: the ring closes, the next one is home's, and the last ends the game with nothing left to fling.
    @Test func oreClosesTheRingsOneAfterAnother() {
        // (home's as good as closed: its last thousandth)
        var p = CyclerPlayer.late(rings: [1, 1, 1], speed: 20), events: [CyclerEvent] = []
        p.scene.onEvent = { events.append($0) }
        for (degrees, dv) in [(30.0, 6.0), (90, 11), (-90, 11)] {
            let a = p.ahead + degrees * .pi / 180
            p.game.commit(.launch(Launch(direction: Vec2(cos(a), sin(a)), dv: dv)))
            p.game.skip(steps: 180)
        }
        for _ in 0..<4000 where p.game.state.finished == nil { p.frames(1) }
        #expect(p.game.state.finished != nil && events.contains(.ringClosed(Cycler.tide)) && events.contains(.finished))
        #expect(p.scene.panelsForTesting.shown == 3)
        p.frames(300)
        #expect(p.scene.ringLight.rings.allSatisfy { $0.isWhole && $0.pulse == nil })
        #expect(!p.game.canLaunch && !p.game.has(.light))
        #expect(CyclerPill.buttons(for: .tide, in: p.game.state).contains(.builder) == false)
    }

    /// A probe over a panel hands over what it has to it there, and Tide has nothing to do with it; and the road shown says where.
    @Test func aPanelTakesOreWhereItIsCrossed() async throws {
        var p = CyclerPlayer.late(rings: [1]), handed: Set<BodyID> = [], isTide = false
        for (degrees, dv) in [(0.0, 11.0), (30, 6), (60, 5), (90, 7), (150, 4)] {
            let a = p.ahead + degrees * .pi / 180
            p.game.commit(.launch(Launch(direction: Vec2(cos(a), sin(a)), dv: dv)))
            p.game.skip(steps: 12)
        }
        let game = p.game, first = try #require(game.state.probes.first?.id)
        p.game.pick(.probe(first))
        try await p.wait("no road") { game.look != nil }
        #expect(game.look?.road.reading.returns.contains { $0.place == .panel(Self.dune) } == true)
        p.scene.onEvent = {
            guard case let .deliver(id, _, _, haven) = $0 else { return }
            if haven == .panel(Self.dune) { handed.insert(id) } else { isTide = true }
        }
        var crossings = 0, laden = 0
        for _ in 0..<6000 where crossings < 5 {
            let home = p.scene.flashes.home
            (handed, isTide) = ([], false)
            p.frames(1)
            let ring = game.state.rings[0], step = Double(game.session.step)
            for probe in game.state.probes where probe.cargo > 0 {
                guard let at = game.session.world.body(probe.id)?.position else { continue }
                if ring.distance(to: at, atStep: step, dt: game.dt) != nil { laden += 1 }
            }
            guard !handed.isEmpty, !isTide else { continue }
            crossings += 1
            #expect(p.scene.flashes.home <= home && p.scene.flashes.beam.allSatisfy { $0 == 0 })
        }
        #expect(crossings >= 5, "\(crossings) hand-overs; probes with ore were beside the panel in \(laden) frames")
    }

    /// Whatever there is of them, the same few nodes; one band each, none for one that is out of view.
    @Test func ringsAreAFewNodesMadeOnce() {
        func count(_ node: SKNode) -> Int { node.children.reduce(node.children.count) { $0 + count($1) } }
        var none = CyclerPlayer.late(), all = CyclerPlayer.late(rings: [1, 1, 1])
        none.frames(10)
        all.frames(10)
        #expect(none.scene.panelsForTesting == (0, 10) && all.scene.panelsForTesting == (3, 10))
        #expect(count(none.scene) == count(all.scene))
        let nodes = count(all.scene)
        all.scene.zoom(by: 1.7, about: .zero)
        all.frames(200)
        #expect(count(all.scene) == nodes)
        // Close to the star, the outer tracks are off the screen.
        all.scene.zoom(by: 100, about: .zero)
        all.frames(2)
        #expect(all.scene.panelsForTesting.shown == 0)
    }

    @Test(arguments: sizes) func fourPlanetsAndHomeAllHaveTheirRings(size: CGSize) throws {
        let system = try #require((1...60).lazy.map { CyclerSystem.generated(seed: $0) }.first { $0.planets.count == CyclerSystem.mostPlanets })
        var p = CyclerPlayer.late(system, rings: [1, 1, 1, 1, 0.5], size: size)
        p.frames(30)
        #expect(p.game.state.rings.count == 5 && p.scene.panelsForTesting.shown == 5)
        #expect(system.slingers.allSatisfy { p.scene.ringLight.hub($0.id) == 1 })
    }

    @Test func tideGoesOnBrighteningPastFull() {
        var last = -1.0
        for rate in stride(from: 0.0, to: 20_000, by: 250) {
            let light = CyclerFlowLight(rate: rate)
            #expect(light.beyond >= 0 && light.beyond < 1 && light.part <= 1 && (rate <= Cycler.flowFull ? light.beyond == 0 : light.beyond > last))
            last = light.beyond
        }
    }

    // MARK: Opened again, and VoiceOver

    static func fixture(_ name: String) throws -> CyclerSave {
        try CyclerSave(data: Data(contentsOf: URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../fixtures/cycler/saves/\(name).sav").standardizedFileURL))
    }

    @Test func aGameInTheEndgameComesBackLookingAsItDid() throws {
        let save = try Self.fixture("v3-endgame")
        var p = CyclerPlayer(scene: CyclerScene(save))
        p.frames(1, every: 0)
        let rings = save.session.state.rings
        #expect(rings.count == 2)
        for (ring, drawn) in zip(rings, p.scene.ringLight.rings) {
            #expect(drawn.planet == ring.planet && abs(drawn.halfAngle - ring.halfAngle) < 1e-12 && drawn.open == 1 && drawn.pulse == nil && drawn.glint == 0)
        }
        let builder = try #require(save.session.state.probes.first { $0.isBuilder }), body = try #require(save.session.world.body(builder.id))
        #expect((try #require(p.game.place(builder.id)) - body.position).length < 1 && p.scene.isBuilderShowingForTesting)
        p.frames(30)

        // A chosen builder isn't in the format: a probe is next, and nothing else is lost.
        var q = CyclerPlayer.late()
        #expect(q.game.choose(.builder))
        q.frames(1)
        let again = try CyclerSave(data: q.scene.save.encoded())
        #expect(again.table.chosen == nil && again.session.state == q.game.state)
    }

    @Test func voiceOverFindsTheBuilderAndTheRings() async throws {
        var p = CyclerPlayer.late(rings: [0.4])
        let view = SKView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        view.presentScene(p.scene)
        defer { view.presentScene(nil) }
        p.frames(2)
        func elements() -> [LiveElement] { p.scene.accessibilityElements as? [LiveElement] ?? [] }
        func named(_ label: String) throws -> LiveElement { try #require(elements().first { $0.accessibilityLabel == label }, "no \(label)") }
        let ring = try named("Dune's ring")
        #expect(ring.accessibilityValue == "39 percent" || ring.accessibilityValue == "40 percent")
        #expect(ring.frame().width >= 44 && elements().last?.accessibilityLabel == "Cycler")
        #expect(try named("Tide").accessibilityActivate())
        p.frames(2)
        let chip = try named("Builder")
        #expect(chip.accessibilityValue == "At home" && chip.accessibilityActivate())
        #expect(p.game.chosen == .builder && chip.accessibilityTraits.contains(.selected))
        try await p.aim(Vec2(30, -60))
        p.up(try #require(p.game.aim?.finger))
        p.frames(90)
        #expect(elements().prefix(2).map(\.accessibilityLabel) == ["Let go", "Call home"])
        #expect(try named("Builder in flight").accessibilityValue == "fuel 100 percent")
        #expect(try named("Call home").accessibilityActivate())
        p.frames(3)
        #expect(!elements().contains { $0.accessibilityLabel == "Builder in flight" })
        #expect(try named("Tide").accessibilityActivate())
        p.frames(2)
        #expect(try named("Builder").accessibilityValue == "On its way back")
        #expect(CyclerVoice.describe(CyclerSession(stage: Cycler.builderStage, rings: [1]).state.rings[0]) == "Closed")
    }
}
