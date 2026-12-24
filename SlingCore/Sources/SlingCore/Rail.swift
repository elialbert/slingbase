import Foundation

/// A circular track that a massive body follows exactly instead of being
/// integrated. At step `n`, with `θ = phase + angularSpeed·(n·dt)`, the body is
/// at `host + r·(cos θ, sin θ)`, moving at the derivative of that.
///
/// The body still attracts everything; nothing attracts it. Where it will be
/// is a closed-form function of the step, so previews and rules can ask
/// without simulating (`state(atStep:dt:)`).
public struct Rail: Equatable, Sendable {
    /// The body at the circle's centre: a pinned massive body, or a railed
    /// one with a lower id than the body on this rail.
    public let host: BodyID
    /// Radius of the circle (game units), > 0.
    public let radius: Double
    /// Radians per game second; positive is counterclockwise. At most half a
    /// turn per step. `Scenario.circularAngularSpeed` gives the Kepler rate.
    public let angularSpeed: Double
    /// Polar angle at step 0 (radians, from +x).
    public let phase: Double

    public init(host: BodyID, radius: Double, angularSpeed: Double, phase: Double = 0) {
        self.host = host
        self.radius = radius
        self.angularSpeed = angularSpeed
        self.phase = phase
    }

    /// Position and velocity on the rail at `step`, for a host at
    /// `hostPosition` moving at `hostVelocity` (a pinned host doesn't move; for
    /// a railed one, pass its own rail's state at the same step).
    ///
    /// `World` places railed bodies with this very function, so the answer is
    /// bit for bit where the body will be. Never inlined: a caller's copy could
    /// be optimised differently (sine and cosine merged into one call, or
    /// folded at compile time) and round differently.
    @inline(never)
    public func state(
        atStep step: Int, dt: Double, hostPosition: Vec2 = .zero, hostVelocity: Vec2 = .zero
    ) -> (position: Vec2, velocity: Vec2) {
        let theta = phase + angularSpeed * (Double(step) * dt)
        let c = cos(theta), s = sin(theta)
        let speed = radius * angularSpeed
        return (Vec2(hostPosition.x + radius * c, hostPosition.y + radius * s),
                Vec2(hostVelocity.x - speed * s, hostVelocity.y + speed * c))
    }

    /// Finite, a real circle, and no more than half a turn per step (faster
    /// is indistinguishable from slower the other way, and an unbounded angle
    /// would end in NaN).
    func isValid(dt: Double) -> Bool {
        radius.isFinite && radius > 0 && phase.isFinite
            && abs(angularSpeed) * dt <= Double.pi && (radius * angularSpeed).isFinite
    }
}
