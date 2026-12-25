#if DEBUG
import CyclerCore
import Foundation
import SlingCore
import UIKit

/// DEBUG launch arguments that set cycler up for a screenshot or a frame-rate check:
///
/// - `-SBSlots 10`: this many probes from the start.
/// - `-SBThrows "0:4,30:6,180:3"`: launches, 1.5 game seconds apart, each an
///   angle from dead ahead in degrees and a speed.
/// - `-SBSkip 40`: game seconds played before the first frame (after the throws are asked for).
/// - `-SBAim "60,-40"`: a finger pulled back from Tide by this much, points, y up, and held.
///   (A value that starts with a minus needs a space before it: `" -60,50"`.)
/// - `-SBFling YES`: that finger lets go once its road is up.
/// - `-SBFlingAt 5`: or once it is up and this many real seconds have been played.
/// - `-SBWiggle YES`: or keeps moving, so roads are worked out all the time.
/// - `-SBPick 2`: a finger taps this probe (1 is the oldest), and again whenever the pick lapses.
/// - `-SBNudge "60,-40"`: then pulls by this much and holds; from the probe, or with
///   `-SBFrom "0,300"` from there. `-SBFling` and `-SBWiggle` work on it too.
/// - `-SBRetiring YES`: or presses the pill's retire button for a good part of what it takes, over and over.
/// - `-SBStageScale 0.01`: stages come at this part of what they take.
/// - `-SBRich 6`: probes skim, hold and hand over this many times as fast.
/// - `-SBBuild "relay:30:6:8,gate:0:9:10"`: once those stages have come, seeds flung
///   (angle, speed) and unfolded this many game seconds later; without the last number, left flying.
/// - `-SBStage 8`: the game begins at this stage (`Cycler.stages`: at 3 with the first gate seed, at 7 with all three, at 8 with the builder).
/// - `-SBRings "1,0.4"`: and with rings of its first planets but home built this far (home's last, once they are all closed).
/// - `-SBArrive Dune`: the builder is flung so that it converts that planet; `-SBArriveIn 4`: played on to this
///   many game seconds before it does.
/// - `-SBAimAt Dune`: or a finger pulls back with the builder so that its road ends there, and holds (`-SBFling` works on it).
/// - `-SBSpeed 8`: the clock runs this many times as fast.
/// - `-SBOpen /path/to/a.sav`: goes on with that save (and keeps nothing).
/// - `-SBUnfolding YES`: with a seed in hand, its unfold button is pressed until it opens.
/// - `-SBPickOther tide` (or `station1`, `seed`, `builder`): a finger taps that, as `-SBPick`
///   does a probe. `-SBNudge` with `-SBFrom` then turns a gate.
/// - `-SBChoose relay` (or `gate`, `builder`): that chip is tapped once Tide is in hand.
/// - `-SBPinch 2`: once its road has been framed, two fingers zoom by this much.
/// - `-SBLandscape YES`: turned on its side.
/// - `-SBFollow Tide`: the camera follows a planet.
/// - `-SBHideStats YES`: no frame-rate line.
/// - `-SBSave YES`: the game is loaded and saved as ever. With any other of these it is neither (`CyclerKeeper`).
/// - `-SBSeed 7`: in the system of this seed, and not the classic one.
/// - `-SBBuilderAt 4`: this many real seconds in, a builder is said to be ready (0035), for a picture of it.
/// - `-SBStartOver 3`: a finger holds the start-over button to the end, this many times, a few seconds apart.
/// - `-SBStartingOver YES`: or for a good part of what it takes, over and over.
/// - `-SBFresh YES`: starts over; the game there was is moved aside.
/// - `-SBEndingAt 5.8`: a finished game's ending (0030) stops this many seconds in, for a picture
///   of it. (`-SBOpen fixtures/cycler/saves/v3-finished.sav` is a finished game.)
/// - `-SBFlareAt 0.6`: the last closed ring of `-SBRings` flares (0034) as if it closed now, and stops this many seconds in; 99: it plays out.
/// - `-SBCalm YES`: as with Reduce Motion, for the rings' light and the ending.
@MainActor
struct CyclerDemo {
    private static let finger = ObjectIdentifier(CyclerDemo.self)
    private let defaults = UserDefaults.standard
    private var pull: Vec2?
    private var start: Vec2?
    /// When the finger last did something for `-SBPick`.
    private var touched = 0.0, isPressing = false, hasChosen = false, hasPinched = false, hasTurned = false, hasCalled = false

    nonisolated static func config() -> CyclerConfig {
        var c = CyclerConfig()
        let slots = UserDefaults.standard.integer(forKey: "SBSlots")
        if slots > 0 { c.startProbes = min(slots, c.maxProbes) }
        let scale = UserDefaults.standard.double(forKey: "SBStageScale"), rich = UserDefaults.standard.double(forKey: "SBRich")
        if scale > 0 { c.stageScale = scale }
        if rich > 0 {
            c.skimRate *= rich
            c.cargoCap *= rich
            c.beamRate *= rich
        }
        let speed = UserDefaults.standard.double(forKey: "SBSpeed")
        if speed > 0 { c.speed = speed }
        return c
    }

    /// The game a launch begins with: a save that is asked for, or a new one.
    static func scene() -> CyclerScene {
        if let path = UserDefaults.standard.string(forKey: "SBOpen") {
            do { return CyclerScene(try CyclerSave(data: Data(contentsOf: URL(filePath: path)))) } catch { fatalError("-SBOpen \(path): \(error)") }
        }
        let rings = (UserDefaults.standard.string(forKey: "SBRings") ?? "").split(separator: ",").compactMap { Double($0) }
        return CyclerScene(game: CyclerGame(session: CyclerSession(config: config(), system: system(), stage: UserDefaults.standard.integer(forKey: "SBStage"), rings: rings)))
    }

    static func system() -> CyclerSystem {
        UserDefaults.standard.string(forKey: "SBSeed").flatMap { UInt64($0) }.map(CyclerSystem.generated) ?? .classic
    }

    /// How many more times to start over: the one thing a game that comes after another is asked.
    private static var startsOver = UserDefaults.standard.integer(forKey: "SBStartOver")
    private var isNext = false

    private func numbers(_ text: some StringProtocol, _ separator: Character) -> [Double] {
        text.split(separator: separator).compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
    }

    mutating func begin(_ scene: CyclerScene, isNext: Bool) {
        self.isNext = isNext
        guard !isNext else { return }
        scene.endingHeldAt = defaults.object(forKey: "SBEndingAt") == nil ? nil : defaults.double(forKey: "SBEndingAt")
        if defaults.object(forKey: "SBFlareAt") != nil { scene.flareHeldAt = defaults.double(forKey: "SBFlareAt") }
        if defaults.bool(forKey: "SBCalm") { scene.reducesMotion = { true } }
        let game = scene.game, second = Int(1 / game.dt)
        for item in (defaults.string(forKey: "SBThrows") ?? "").split(separator: ",") {
            let n = numbers(item, ":")
            guard n.count == 2, let tide = game.session.world.body(Cycler.tide) else { continue }
            let a = atan2(tide.velocity.y, tide.velocity.x) + n[0] * .pi / 180
            game.commit(.launch(Launch(direction: Vec2(cos(a), sin(a)), dv: n[1])))
            game.skip(steps: second * 3 / 2)
        }
        for item in (defaults.string(forKey: "SBBuild") ?? "").split(separator: ",") {
            let parts = item.split(separator: ":", maxSplits: 1), kind = parts[0] == "gate" ? SeedKind.gate : .relay
            guard parts.count == 2 else { continue }
            let n = numbers(parts[1], ":")
            for _ in 0..<300 where game.state.seedsReady(kind) <= 0 { game.skip(steps: second) }
            guard n.count >= 2, let tide = game.session.world.body(Cycler.tide) else { continue }
            let a = atan2(tide.velocity.y, tide.velocity.x) + n[0] * .pi / 180, id = game.state.nextID
            game.commit(.launch(Launch(direction: Vec2(cos(a), sin(a)), dv: n[1], load: .seed(kind))))
            guard n.count == 3 else { continue }
            game.skip(steps: Int(n[2] * Double(second)))
            game.commit(.deploy(id))
            game.skip(steps: 1)
        }
        if let name = defaults.string(forKey: "SBArrive"), let planet = game.system.planets.first(where: { $0.name == name }),
           let (launch, step) = game.session.arrival(at: planet.id) {
            game.skip(steps: step - game.session.step)
            game.commit(.launch(launch))
            game.skip(steps: 1)
            if let id = game.state.probes.last?.id, var road = game.session.predictor(probe: id), let end = try? road.run().end {
                game.skip(steps: max(0, end.step - game.session.step - Int(defaults.double(forKey: "SBArriveIn") * Double(second))))
            }
        }
        game.skip(steps: max(0, Int(defaults.double(forKey: "SBSkip") * Double(second))))
        if let name = defaults.string(forKey: "SBFollow"), let planet = scene.game.system.planets.first(where: { $0.name == name }) { scene.follow(planet.id) }
        pull = point("SBAim") ?? point("SBNudge")
        if let name = defaults.string(forKey: "SBAimAt"), let planet = game.system.planets.first(where: { $0.name == name }),
           let (launch, step) = game.session.arrival(at: planet.id), game.choose(.builder) {
            // (it comes down half a second from now, and the launch is planned a moment ahead)
            game.skip(steps: step - game.session.step - Cycler.lead - second * 2 / 3)
            pull = launch.direction * -(CyclerTouch.deadZone + (CyclerTouch.fullPull - CyclerTouch.deadZone) * pow(launch.dv / game.state.config.maxLaunchDv, 1 / CyclerTouch.power))
        }
    }

    private func point(_ key: String) -> Vec2? {
        let n = numbers(defaults.string(forKey: key) ?? "", ",")
        return n.count == 2 ? Vec2(n[0], n[1]) : nil
    }

    /// What `-SBPick` or `-SBPickOther` asks for.
    private func wanted(_ scene: CyclerScene) -> CyclerThing? {
        let k = defaults.integer(forKey: "SBPick"), state = scene.game.state
        if k > 0, k <= state.probes.count { return .probe(state.probes[k - 1].id) }
        guard let name = defaults.string(forKey: "SBPickOther") else { return nil }
        if name == "tide" { return .tide }
        if name == "seed" { return state.probes.last { $0.seed != nil }.map { .probe($0.id) } }
        if name == "builder" { return state.probes.last { $0.isBuilder }.map { .probe($0.id) } }
        let n = Int(name.drop { !$0.isNumber }) ?? 0
        return n > 0 && n <= state.stations.count ? .station(state.stations[n - 1].id) : nil
    }

    private func place(_ thing: CyclerThing, _ scene: CyclerScene) -> Vec2? {
        switch thing {
        case .tide: scene.screenPoint(of: Cycler.tide)
        case let .probe(id): scene.screenPoint(of: id)
        case let .station(id): scene.screenPoint(of: id)
        }
    }

    private mutating func keepPicked(_ thing: CyclerThing, _ scene: CyclerScene) {
        let fingers = scene.fingersForTesting, time = scene.game.time
        guard time - touched > 0.45 else { return }
        if scene.game.picked?.thing != thing, let at = place(thing, scene) {
            fingers.down(Self.finger, at: at, time: time)
            fingers.up(Self.finger, at: at, time: time)
            touched = time
        } else if defaults.bool(forKey: "SBUnfolding"), !isPressing, scene.pill.shown == 1, let at = scene.pill.place(of: .unfold) {
            fingers.down(Self.finger, at: at, time: time)
            isPressing = true
        } else if defaults.bool(forKey: "SBRetiring"), scene.pill.shown == 1, let at = scene.pill.place(of: .retire) {
            if isPressing { fingers.up(Self.finger, at: at, time: time) } else { fingers.down(Self.finger, at: at, time: time) }
            isPressing.toggle()
            touched = time
        }
    }

    /// Taps Tide, and holds the button: to the end, or for 1.2 s.
    private mutating func startOver(_ scene: CyclerScene, toTheEnd: Bool) {
        let fingers = scene.fingersForTesting, time = scene.game.time
        guard scene.game.picked?.thing == .tide || isPressing else {
            guard time - touched > 0.45, let at = scene.screenPoint(of: Cycler.tide) else { return }
            fingers.down(Self.finger, at: at, time: time)
            fingers.up(Self.finger, at: at, time: time)
            touched = time
            return
        }
        guard scene.pill.shown == 1, let at = scene.pill.place(of: .startOver) else { return }
        if !isPressing, time - touched > 1 {
            fingers.down(Self.finger, at: at, time: time)
            (isPressing, touched) = (true, time)
        } else if isPressing, !toTheEnd, time - touched > 1.2 {
            fingers.up(Self.finger, at: at, time: time)
            (isPressing, touched) = (false, time)
        }
    }

    mutating func frame(_ scene: CyclerScene) {
        guard scene.view != nil, scene.game.time > 0.5 else { return }
        if Self.startsOver > 0, scene.game.time > 6, scene.curtain.act == .playing {
            startOver(scene, toTheEnd: true)
        } else if scene.curtain.act == .leaving, isPressing {
            (isPressing, Self.startsOver) = (false, Self.startsOver - 1)
        }
        if defaults.bool(forKey: "SBStartingOver") { startOver(scene, toTheEnd: false) }
        guard !isNext else { return }
        let callAt = defaults.double(forKey: "SBBuilderAt")
        if callAt > 0, !hasCalled, scene.game.time > callAt {
            scene.game.onEvent?(.builderReady)
            hasCalled = true
        }
        if defaults.bool(forKey: "SBLandscape"), !hasTurned {
            scene.view?.window?.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight))
            hasTurned = true
        }
        let picking = wanted(scene)
        if let picking, start == nil {
            keepPicked(picking, scene)
            guard scene.game.time > 1.5 else { return }
        }
        if let name = defaults.string(forKey: "SBChoose"), !hasChosen {
            let button = name == "builder" ? CyclerPill.Button.builder : .seed(name == "gate" ? .gate : .relay), fingers = scene.fingersForTesting
            guard scene.pill.thing == .tide, scene.pill.shown == 1, let at = scene.pill.place(of: button) else { return }
            fingers.down(Self.finger, at: at, time: scene.game.time)
            fingers.up(Self.finger, at: at, time: scene.game.time)
            hasChosen = true
        }
        let factor = defaults.double(forKey: "SBPinch")
        if factor > 0, !hasPinched, scene.game.time > 4 {
            let fingers = scene.fingersForTesting, other = ObjectIdentifier(CyclerScene.self), time = scene.game.time, arm = Vec2(60, 0)
            fingers.down(Self.finger, at: arm * -1, time: time)
            fingers.down(other, at: arm, time: time)
            fingers.move(Self.finger, to: arm * -1)
            fingers.move(other, to: arm * (2 * factor - 1))
            fingers.up(Self.finger, at: arm * -1, time: time)
            fingers.up(other, at: arm, time: time)
            hasPinched = true
        }
        guard let pull else { return }
        let fingers = scene.fingersForTesting
        guard let start else {
            guard let at = picking == nil ? scene.screenPoint(of: Cycler.tide) : point("SBFrom") ?? place(picking!, scene) else { return }
            start = at
            fingers.down(Self.finger, at: at, time: scene.game.time)
            fingers.move(Self.finger, to: at + pull)
            return
        }
        if defaults.bool(forKey: "SBWiggle") {
            fingers.move(Self.finger, to: start + pull + Vec2(12 * sin(scene.game.time * 3), 12 * cos(scene.game.time * 2)))
        } else if defaults.bool(forKey: "SBFling") || defaults.double(forKey: "SBFlingAt") > 0, scene.game.aim?.shown != nil,
                  scene.game.time > max(1.5, defaults.double(forKey: "SBFlingAt")) {
            fingers.up(Self.finger, at: start + pull, time: scene.game.time)
            self.pull = nil
        }
    }
}
#endif
