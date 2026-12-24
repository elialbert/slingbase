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
    /// The retire button has to be held this long, s.
    static let retireHold = 0.55
    /// Slipping further than this turns a touch into a drag of the camera.
    static let panSlip = 8.0
    /// A tap: how far it may slip, and how long it may stay, s.
    static let tapSlip = 16.0
    static let tapSeconds = 0.45
    /// A second tap this soon and this near makes a double tap.
    static let doubleTapSeconds = 0.33
    static let doubleTapReach = 36.0
}

/// Thumb to direction and size (web/src/app/toyaim.ts).
enum Pull {
    /// How hard a pull of `points` is, 0...1: nothing inside the dead zone.
    static func strength(_ points: Double, full: Double = CyclerTouch.fullPull) -> Double {
        guard points > CyclerTouch.deadZone else { return 0 }
        let part = (points - CyclerTouch.deadZone) / (full - CyclerTouch.deadZone)
        return pow(min(1, part), CyclerTouch.power)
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

    /// The same, onto the nearer of dead ahead and dead astern.
    static func detent(_ angle: Double, ahead: Double) -> (angle: Double, locked: Bool) {
        let width = CyclerTouch.detentDegrees * .pi / 180
        let a = lean(angle, onto: ahead, width: width)
        return a.locked || a.angle != angle ? a : lean(angle, onto: ahead + .pi, width: width)
    }
}

/// A launch as planned: it leaves at `step`, as probe `id`.
struct PlannedLaunch: Equatable, Sendable {
    var launch: Launch
    var step: Int
    var id: BodyID
}

/// A finger pulling back from Tide, or bending the orbit of a probe. Points are scene points (y up).
struct CyclerAim {
    enum Target: Equatable {
        case tide, probe(BodyID)
    }
    /// The push as it stands.
    struct Push: Equatable {
        /// Unit vector.
        var direction: Vec2
        var dv: Double
    }

    /// Tells one pull from the next, so a late answer for the last isn't shown on this one.
    let serial: Int
    let target: Target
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
    /// The throw or nudge last asked about,
    var asked: CyclerRoad.Question?
    /// the newest road that has come back, not drawn yet,
    var ready: CyclerRoad?
    /// and the one on screen: what flies. It changes only as a frame is about
    /// to be drawn, never between that and the finger lifting.
    var shown: CyclerRoad?

    var pull: Vec2 { finger - start }
    /// The probe it bends; nil for a launch.
    var probe: BodyID? { if case let .probe(id) = target { id } else { nil } }
}

/// The probe in hand: a pull anywhere is for it, for as long as this lasts.
struct CyclerPick: Equatable {
    let id: BodyID
    /// When it was picked and when it lapses, as `CyclerGame.time`.
    let since: Double
    var until: Double
}
