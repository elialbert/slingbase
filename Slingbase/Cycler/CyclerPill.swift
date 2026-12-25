import CyclerCore
import Foundation
import SlingCore

/// The pill at the bottom of the screen while something is in hand: where it
/// is, its buttons, what a finger on it does, how far a held button has got.
/// Points are scene points (y up). `CyclerPillView` draws it.
struct CyclerPill {
    enum Button: Hashable {
        /// Lets go of what is in hand.
        case letGo
        /// Held, gives a probe up, or calls a seed home.
        case retire
        /// Held, unfolds a seed where it is.
        case unfold
        /// Held, folds a station up.
        case foldUp
        /// What Tide can fling: a probe,
        case dart
        /// a seed,
        case seed(SeedKind)
        /// or the builder.
        case builder
        /// Held, ends this game and begins one in a new system.
        case startOver

        /// It acts only when held this long, s: what can't be taken back.
        var hold: Double? {
            switch self {
            case .retire, .foldUp: CyclerTouch.retireHold
            case .unfold: CyclerTouch.unfoldHold
            case .startOver: CyclerTouch.startOverHold
            case .letGo, .dart, .seed, .builder: nil
            }
        }
    }

    static let width = 292.0, height = 58.0
    /// How far either side of the middle the outer buttons are, and how far
    /// apart the rest: unfold is bigger, so it gets more room.
    static let outer = 116.0, gap = 48.0, wideGap = 72.0
    /// With the builder on it Tide's has six buttons, and is this much wider at each end. (Still inside the narrowest phone.)
    static let stretch = 24.0
    /// A button's disc, and unfold's. A finger this near its middle is on it, and has slid off it this far away.
    static let disc = 20.0, bigDisc = 24.0, reach = 32.0, slideOff = 46.0
    /// Fingers this far outside the pill are still on it.
    static let margin = 12.0

    /// The middle of the pill, all the way in.
    private(set) var middle = Vec2.zero
    /// What it is for (the last thing, as it leaves),
    private(set) var thing: CyclerThing?
    /// and its buttons, left to right.
    private(set) var buttons: [Button] = []
    /// It is the longer one, and how far either side of the middle its ends and its outer buttons are.
    var isLong: Bool { buttons.contains(.builder) }
    var halfWidth: Double { Self.width / 2 + (isLong ? Self.stretch : 0) }
    var outer: Double { Self.outer + (isLong ? Self.stretch : 0) }
    /// How far in it is, 0...1.
    private(set) var shown = 0.0
    /// A finger on it: the button under it, if any, and since when.
    private(set) var press: (button: Button?, since: Double)?
    /// The button drawn as pressed, and how far its hold has got, 0...1.
    private(set) var down: Button?
    private(set) var held = 0.0
    /// A button that wouldn't: it shakes, 1 to 0.
    private(set) var refused: Button?
    private(set) var shake = 0.0

    // (made once: they are asked for every frame)
    private static let probe: [Button] = [.letGo, .retire], seed: [Button] = [.letGo, .unfold, .retire], station: [Button] = [.letGo, .foldUp]
    private static let tide: [[Button]] = [[.letGo, .startOver], [.letGo, .dart, .startOver], [.letGo, .dart, .seed(.relay), .startOver],
                                           [.letGo, .dart, .seed(.relay), .seed(.gate), .startOver],
                                           [.letGo, .dart, .seed(.relay), .seed(.gate), .builder, .startOver]]

    /// The buttons a pill for `thing` has. Tide's has the dart only once there is something to choose between,
    /// and the builder only while there is a planet left for it.
    static func buttons(for thing: CyclerThing, in s: CyclerState) -> [Button] {
        switch thing {
        case let .probe(id): s.probe(id)?.seed == nil ? probe : seed     // (the builder unfolds into nothing: as a probe's)
        case .station: station
        case .tide: tide[s.hasBuilder ? 4 : s.seedsOwned(.gate) > 0 ? 3 : s.seedsOwned(.relay) > 0 ? 2 : s.stage >= Cycler.heavyStage ? 1 : 0]
        }
    }

    /// Above the home indicator.
    mutating func layout(_ size: CGSize, safeBottom: Double) {
        middle = Vec2(0, -size.height / 2 + max(14, safeBottom) + 14 + Self.height / 2)
    }

    /// How far right of the pill's middle a button is: ✕ at the left end, the
    /// rest packed from the right. Nil if it isn't on it.
    func offset(of button: Button) -> Double? {
        guard let k = buttons.firstIndex(of: button) else { return nil }
        if button == .letGo { return -outer }
        return outer - Double(buttons.count - 1 - k) * (buttons.contains(.unfold) ? Self.wideGap : Self.gap)
    }

    /// How far a hold on `button` has got, 0...1.
    func held(_ button: Button) -> Double { down == button ? held : 0 }

    func place(of button: Button) -> Vec2? { offset(of: button).map { middle + Vec2($0, 0) } }

    private func away(_ button: Button, _ point: Vec2) -> Double { place(of: button).map { (point - $0).length } ?? .infinity }

    /// Can be touched: there, and for `picked`.
    func isUp(for picked: CyclerThing?) -> Bool { shown >= 0.5 && picked != nil && thing == picked }

    /// A finger down at `point`. False if that isn't on the pill.
    mutating func touch(_ point: Vec2, picked: CyclerThing?, time: Double) -> Bool {
        let d = point - middle
        guard isUp(for: picked), abs(d.y) <= Self.height / 2 + Self.margin, abs(d.x) <= halfWidth + Self.margin else { return false }
        var best: Button?, near = Self.reach
        for button in buttons where away(button, point) < near { (best, near) = (button, away(button, point)) }
        press = (best, time)
        return true
    }

    /// Slid off its button, a finger presses nothing any more.
    mutating func slide(to point: Vec2) {
        if let button = press?.button, away(button, point) > Self.slideOff { press?.button = nil }
    }

    /// The finger has lifted. Gives the button that was tapped, if it is one that a tap works.
    mutating func lift() -> Button? {
        defer { press = nil }
        return press?.button.flatMap { $0.hold == nil ? $0 : nil }
    }

    mutating func cancel() { press = nil }

    /// What `button` does can't be done now.
    mutating func refuse(_ button: Button) {
        refused = button
        shake = 1
    }

    /// A frame, `seconds` long, ending at `time`. `picked`: what to show it for, if it should be up, with `buttons`.
    /// Gives a button that has now been held for long enough, once.
    mutating func frame(_ seconds: Double, time: Double, picked: CyclerThing?, buttons: [Button]) -> Button? {
        if let picked {
            // (not a press begun on another's pill)
            if thing != picked { press = nil }
            thing = picked
            self.buttons = buttons
        } else {
            // (what was being held went away under the finger)
            press = nil
        }
        shown = CyclerEase.toward(picked == nil ? 0 : 1, from: shown, seconds)
        shake = max(0, shake - seconds * 2.5)
        if let press, let button = press.button, let hold = button.hold {
            down = button
            held = min(1, (time - press.since) / hold)
            if held >= 1 {
                self.press = nil
                return button
            }
        } else {
            if press != nil || held <= 0 { down = press?.button }
            held = max(0, held - seconds * 4)
        }
        return nil
    }
}

extension CyclerState {
    /// Tide has a builder, at home or not: from its stage on, while there is a planet left for it.
    var hasBuilder: Bool { stage >= Cycler.builderStage && hasPlanetToConvert }
}

/// Settling to a new value in about an eighth of a second, all the way.
enum CyclerEase {
    static func toward(_ want: Double, from now: Double, _ seconds: Double) -> Double {
        let next = now + (want - now) * (1 - exp(-seconds / 0.12))
        return abs(next - want) < 0.004 ? want : next
    }
}

/// How far one of Tide's chips has come up, 0...1: none while there is nothing
/// to fling, then up over a short ease when there is. One first seen with
/// something there is up already.
struct CyclerChipLight {
    /// How long the ease takes, s.
    static let rise = 0.2
    private var wasEmpty = false
    /// When the last ease began.
    private var since: Double?

    mutating func frame(home: Bool, time: Double, reducesMotion: Bool) -> Double {
        guard home else {
            wasEmpty = true
            return 0
        }
        if wasEmpty { (wasEmpty, since) = (false, time) }
        guard !reducesMotion, let since else { return 1 }
        return min(1, max(0, (time - since) / Self.rise))
    }
}

/// The probe that stands in the light while the others are dimmed.
struct CyclerSpot {
    private(set) var probe: BodyID?
    private(set) var strength = 0.0

    mutating func frame(_ seconds: Double, on lit: BodyID?) {
        if let lit { probe = lit }
        strength = CyclerEase.toward(lit == nil ? 0 : 1, from: strength, seconds)
    }

    /// How bright to draw `id`, 0...1.
    func light(on id: BodyID) -> Double { id == probe ? 1 : 1 - 0.62 * strength }
}
