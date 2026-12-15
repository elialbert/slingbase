import Foundation
import SlingCore

/// How a drag on the selected ship becomes a thrust (vision §4, ticket 0004).
/// Both variants are kept behind a toggle so the owner can compare them.
enum ThrustStyle: String, CaseIterable, Sendable {
    /// Drag in the direction you want to thrust.
    case direct
    /// Pull back like a slingshot: the thrust points away from the finger.
    case slingshot

    /// The variant the app starts with until the owner flips it. Slingshot:
    /// the predicted path then grows away from the finger instead of under it.
    static let defaultStyle = ThrustStyle.slingshot

    var toggled: ThrustStyle { self == .direct ? .slingshot : .direct }

    var label: String { self == .direct ? "Direct" : "Slingshot" }
}

/// Drag length → Δv. Every tuning constant for the curve lives here.
///
/// Drags are measured in screen points, so the same finger movement gives the
/// same Δv at every zoom. The curve:
///
///     length ≤ deadZone                    → 0 (also: drag back onto the ship to cancel)
///     u = (length − deadZone) / fullScale  → clamped to 0…1
///     |Δv| = maxDeltaV · u^exponent
///
/// An exponent above 1 gives fine control for small corrections near the
/// ship and still reaches escape-class burns within a thumb's reach.
enum ThrustMapping {
    /// Points around the start of the drag that map to no thrust at all.
    static let deadZone = 14.0
    /// Points of drag beyond the dead zone that reach `maxDeltaV`.
    static let fullScale = 200.0
    /// Shape of the curve (1 = linear).
    static let exponent = 1.6
    /// Largest Δv one impulse can give, in game units per game second. The
    /// demo ships orbit at ~20–29 u/s; ~12 u/s more escapes the inner orbit,
    /// so the cap allows a hard escape or a full stop and reversal of the
    /// outer ship, not much more.
    static let maxDeltaV = 24.0

    /// Δv for a drag of `drag` screen points (scene coordinates, y up).
    /// Screen and world axes are parallel (the camera doesn't rotate), so
    /// the direction carries over unchanged. Non-finite drags give zero.
    static func deltaV(forDrag drag: Vec2, style: ThrustStyle) -> Vec2 {
        let length = drag.length
        guard length.isFinite, length > deadZone else { return .zero }
        let magnitude = maxDeltaV * curve(length)
        let direction = drag * (1 / length)
        return direction * (style == .direct ? magnitude : -magnitude)
    }

    /// 0…1: fraction of `maxDeltaV` for a drag `length` points long.
    static func curve(_ length: Double) -> Double {
        guard length > deadZone else { return 0 }
        let u = min((length - deadZone) / fullScale, 1)
        return Foundation.pow(u, exponent)
    }
}

/// How a committed Δv is delivered (ticket 0013). Every tuning constant for
/// finite burns lives here.
enum ThrustTuning {
    /// The ship's 20 g: the constant acceleration of a finite burn, in game
    /// units per game second². Set for feel, not physics (at the game's time
    /// compression a true 20 g burn would end within a frame): an
    /// Atlas-transfer burn from the inner orbit (Δv ≈ 6.3) lasts ≈ 0.8 game
    /// s, escaping it (≈ 12) ≈ 1.5 s, and the largest drag (`maxDeltaV`, 24)
    /// 3 s; 1 game s is 1 real s at 1×.
    static let maxAcceleration = 8.0

    /// The thrust the gesture commits: a finite burn at `maxAcceleration`.
    static let burn = Impulse.Thrust.finite(acceleration: maxAcceleration)
}
