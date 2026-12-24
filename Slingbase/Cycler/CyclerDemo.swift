#if DEBUG
import CyclerCore
import Foundation
import SlingCore

/// DEBUG launch arguments that set cycler up for a screenshot or a frame-rate check:
///
/// - `-SBSlots 10`: this many probes from the start.
/// - `-SBThrows "0:4,30:6,180:3"`: launches, 1.5 game seconds apart, each an
///   angle from dead ahead in degrees and a speed.
/// - `-SBSkip 40`: game seconds played before the first frame (after the throws are asked for).
/// - `-SBAim "60,-40"`: a finger pulled back from Tide by this much, points, y up, and held.
///   (A value that starts with a minus needs a space before it: `" -60,50"`.)
/// - `-SBFling YES`: that finger lets go once its road is up.
/// - `-SBWiggle YES`: or keeps moving, so roads are worked out all the time.
/// - `-SBFollow Tide`: the camera follows a planet.
/// - `-SBHideStats YES`: no frame-rate line.
@MainActor
struct CyclerDemo {
    private static let finger = ObjectIdentifier(CyclerDemo.self)
    private let defaults = UserDefaults.standard
    private var pull: Vec2?
    private var start: Vec2?

    static func config() -> CyclerConfig {
        var c = CyclerConfig()
        let slots = UserDefaults.standard.integer(forKey: "SBSlots")
        if slots > 0 { c.startProbes = min(slots, c.maxProbes) }
        return c
    }

    private func numbers(_ text: some StringProtocol, _ separator: Character) -> [Double] {
        text.split(separator: separator).compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
    }

    mutating func begin(_ scene: CyclerScene) {
        let game = scene.game, second = Int(1 / game.dt)
        for item in (defaults.string(forKey: "SBThrows") ?? "").split(separator: ",") {
            let n = numbers(item, ":")
            guard n.count == 2, let tide = game.session.world.body(Cycler.tide) else { continue }
            let a = atan2(tide.velocity.y, tide.velocity.x) + n[0] * .pi / 180
            game.commit(.launch(Launch(direction: Vec2(cos(a), sin(a)), dv: n[1])))
            game.skip(steps: second * 3 / 2)
        }
        game.skip(steps: max(0, Int(defaults.double(forKey: "SBSkip") * Double(second))))
        if let name = defaults.string(forKey: "SBFollow"), let planet = Cycler.planets.first(where: { $0.name == name }) { scene.follow(planet.id) }
        let n = numbers(defaults.string(forKey: "SBAim") ?? "", ",")
        if n.count == 2 { pull = Vec2(n[0], n[1]) }
    }

    mutating func frame(_ scene: CyclerScene) {
        guard let pull, scene.view != nil, scene.game.time > 0.5 else { return }
        let fingers = scene.fingersForTesting
        guard let start else {
            guard let at = scene.screenPoint(of: Cycler.tide) else { return }
            start = at
            fingers.down(Self.finger, at: at, time: scene.game.time)
            fingers.move(Self.finger, to: at + pull)
            return
        }
        if defaults.bool(forKey: "SBWiggle") {
            fingers.move(Self.finger, to: start + pull + Vec2(12 * sin(scene.game.time * 3), 12 * cos(scene.game.time * 2)))
        } else if defaults.bool(forKey: "SBFling"), scene.game.aim?.shown != nil, scene.game.time > 1.5 {
            fingers.up(Self.finger, at: start + pull, time: scene.game.time)
            self.pull = nil
        }
    }
}
#endif
