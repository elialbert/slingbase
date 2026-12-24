import CyclerCore
import Foundation
import SlingCore

/// What a finger means, in points: the web's numbers (`TOUCH` in
/// web/src/app/cyclertoy.ts), tuned there in CSS px on a 390-wide phone.
enum CyclerTouch {
    /// A finger this near something is on it.
    static let on = 56.0
    /// For a double tap on a planet, this near.
    static let planet = 40.0
    /// A finger lands where a probe was this long ago, s.
    static let late = 0.25
    /// Where a pull starts, and where it is all the way.
    static let deadZone = 16.0
    static let fullPull = 130.0
    /// Above 1: fine control at the start of a pull.
    static let power = 1.45
    /// A pull this near dead ahead or dead astern leans onto it.
    static let detentDegrees = 6.0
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
    static func strength(_ points: Double) -> Double {
        guard points > CyclerTouch.deadZone else { return 0 }
        let part = (points - CyclerTouch.deadZone) / (CyclerTouch.fullPull - CyclerTouch.deadZone)
        return pow(min(1, part), CyclerTouch.power)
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

/// A finger pulling back from Tide. Points are scene points (y up).
struct LaunchAim {
    /// Tells one pull from the next, so a late answer for the last isn't shown on this one.
    let serial: Int
    let start: Vec2
    var finger: Vec2
    /// How hard, 0...1.
    var power = 0.0
    /// Leaning on dead ahead or dead astern.
    var locked = false
    /// What letting go now would throw; nil in the dead zone.
    var want: Launch?
    /// The throw last asked about,
    var asked: PlannedLaunch?
    /// the newest road that has come back, not drawn yet,
    var ready: CyclerRoad?
    /// and the one on screen: what flies. It changes only as a frame is about
    /// to be drawn, never between that and the finger lifting.
    var shown: CyclerRoad?

    var pull: Vec2 { finger - start }
}
