import CyclerCore
import Foundation
import SlingCore

/// What a finger means, in points: the web's numbers (`TOUCH` in
/// web/src/app/cyclertoy.ts), tuned there in CSS px on a 390-wide phone.
enum CyclerTouch {
    /// A finger this near something is on it.
    static let on = 56.0
    /// A tap with nothing nearer: this far.
    static let far = 84.0
    /// A tap this near Tide's middle is on Tide itself.
    static let home = 30.0
    /// For a double tap on a planet, this near.
    static let planet = 40.0
    /// A finger lands where a probe was this long ago, s.
    static let late = 0.25
    /// Where a pull starts, and where it is all the way.
    static let deadZone = 16.0
    static let fullPull = 130.0
    /// All the way for a nudge.
    static let fullNudge = 160.0
    /// Above 1: fine control at the start of a pull.
    static let power = 1.45
    /// A pull this near dead ahead or dead astern leans onto it.
    static let detentDegrees = 6.0
    /// A pick lasts this long with nothing done with it, and this long after a nudge, real s.
    static let pickSeconds = 12.0
    static let afterNudge = 4.0
    /// The retire and fold-up buttons have to be held this long, s; unfold a
    /// little less (it is what the seed is for).
    static let retireHold = 0.55, unfoldHold = 0.4
    /// Starting over, much longer: a whole game goes.
    static let startOverHold = 1.5
    /// Turning a gate: a pull this long is all the way, and the four ways it
    /// leans to (ahead, out, back, in) are this wide either side.
    static let fullTurn = 44.0, turnDetentDegrees = 9.0
    /// Tide stays in hand this long after something new to fling arrives, so its pill is seen, s.
    static let newSeedSeconds = 7.0
    /// Slipping further than this turns a touch into a drag of the camera.
    static let panSlip = 8.0
    /// A tap: how far it may slip, and how long it may stay, s.
    static let tapSlip = 16.0
    static let tapSeconds = 0.45
    /// A second tap this soon and this near makes a double tap.
    static let doubleTapSeconds = 0.33
    static let doubleTapReach = 36.0
    /// A finger that lands this soon after a pinch does nothing, s.
    static let settleSeconds = 0.25
}

/// Thumb to direction and size (web/src/app/toyaim.ts).
enum Pull {
    /// How hard a pull of `points` is, 0...1: nothing inside the dead zone.
    static func strength(_ points: Double, full: Double = CyclerTouch.fullPull, power: Double = CyclerTouch.power) -> Double {
        guard points > CyclerTouch.deadZone else { return 0 }
        let part = (points - CyclerTouch.deadZone) / (full - CyclerTouch.deadZone)
        return pow(min(1, part), power)
    }

    /// How much of a pull that can push up to `most` (0...1, as `strength`)
    /// leaves an attunement alone. 0: nothing to mark, any of it does.
    static func gentle(_ gentleNudge: Double, most: Double) -> Double {
        most > gentleNudge ? max(0, gentleNudge) / most : 0
    }

    /// Leans `angle` onto `reference` when within `width` radians: no jump at
    /// the edge, dead on in the middle.
    static func lean(_ angle: Double, onto reference: Double, width: Double) -> (angle: Double, locked: Bool) {
        let d = (angle - reference).remainder(dividingBy: 2 * .pi)
        guard width > 0, abs(d) < width else { return (angle, false) }
        let k = abs(d) / width
        return (reference + d * k * k, k < 0.75)
    }

    /// The same, onto the nearest of `ways` evenly spaced from dead ahead: for a push, ahead and astern.
    static func detent(_ angle: Double, ahead: Double, ways: Int = 2, degrees: Double = CyclerTouch.detentDegrees) -> (angle: Double, locked: Bool) {
        for k in 0..<ways {
            let a = lean(angle, onto: ahead + Double(k) * 2 * .pi / Double(ways), width: degrees * .pi / 180)
            if a.locked || a.angle != angle { return a }
        }
        return (angle, false)
    }
}

/// Something a finger can pick, and most of them a pull can act on.
enum CyclerThing: Hashable, Sendable {
    /// Home: a pull launches what it flings next.
    case tide
    /// A probe, or a seed in flight: a pull bends its orbit.
    case probe(BodyID)
    /// A pull turns a gate; a relay is only picked.
    case station(StationID)

    var probe: BodyID? { if case let .probe(id) = self { id } else { nil } }
    var station: StationID? { if case let .station(id) = self { id } else { nil } }
}

/// A launch as planned: it leaves at `step`, as probe `id`.
struct PlannedLaunch: Equatable, Sendable {
    var launch: Launch
    var step: Int
    var id: BodyID
}

/// A finger pulling back from Tide, bending the orbit of a probe or turning a gate. Points are scene points (y up).
struct CyclerAim {
    /// The push as it stands.
    struct Push: Equatable {
        /// Unit vector.
        var direction: Vec2
        var dv: Double
    }

    /// Tells one pull from the next, so a late answer for the last isn't shown on this one.
    let serial: Int
    let target: CyclerThing
    /// The finger came down on what it pulls, and isn't steering it from somewhere else.
    let isOnTarget: Bool
    let start: Vec2
    var finger: Vec2
    /// How hard, 0...1.
    var power = 0.0
    /// Leaning on dead ahead or dead astern.
    var locked = false
    /// How much of the pull (as `power`) leaves the probe's attunement alone; 0: it has none to lose.
    var gentle = 0.0
    /// What letting go now would do; nil in the dead zone.
    var want: Push?
    /// Turning a gate: the way letting go now would have it push, radians round
    /// from the way it is going; nil in the dead zone.
    var turn: Double?
    /// The throw or nudge last asked about,
    var asked: CyclerRoad.Question?
    /// the newest road that has come back, not drawn yet,
    var ready: CyclerRoad?
    /// and the one on screen: what flies. It changes only as a frame is about
    /// to be drawn, never between that and the finger lifting.
    var shown: CyclerRoad?

    var pull: Vec2 { finger - start }
    /// The probe it bends, or the gate it turns.
    var probe: BodyID? { target.probe }
    var station: StationID? { target.station }
}

/// What is in hand: a pull anywhere is for it, for as long as this lasts.
struct CyclerPick: Equatable {
    let thing: CyclerThing
    /// When it was picked and when it lapses, as `CyclerGame.time`.
    let since: Double
    var until: Double

    var probe: BodyID? { thing.probe }
}
