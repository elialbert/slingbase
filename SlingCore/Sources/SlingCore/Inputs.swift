/// A change of a ship's velocity by `deltaV`, starting at a step boundary:
/// either all at once (`Thrust.instant`, an impulse) or as a finite burn at
/// constant acceleration (`Thrust.finite`).
///
/// An instant impulse with `atStep == n` is applied when the world is at step
/// `n`, i.e. after the closing kick of step `n - 1 → n` and before the
/// opening kick of step `n → n + 1`. Impulses due at the same step apply in
/// the order they were scheduled.
///
/// A finite burn due at step `n` thrusts along `deltaV`'s direction (fixed in
/// inertial space) at its acceleration for `burnSteps(dt:)` steps, starting
/// with step `n → n + 1`; the last step is partial so the total is exactly
/// `deltaV`. See `World` for where the thrust enters the step.
public struct Impulse: Equatable, Sendable {
    /// How the Δv is delivered.
    public enum Thrust: Equatable, Sendable {
        /// All at once, at the step boundary.
        case instant
        /// Over time, at a constant `acceleration` (game units / game s²).
        case finite(acceleration: Double)
    }

    public let shipID: BodyID
    public let deltaV: Vec2
    public let atStep: Int
    public let thrust: Thrust

    public init(shipID: BodyID, deltaV: Vec2, atStep: Int, thrust: Thrust = .instant) {
        self.shipID = shipID
        self.deltaV = deltaV
        self.atStep = atStep
        self.thrust = thrust
    }

    public var isBurn: Bool { if case .finite = thrust { true } else { false } }

    /// Steps a finite burn thrusts for at timestep `dt`: Δv / (a·dt) rounded
    /// up, so every step but the last delivers exactly `a·dt`. Zero for an
    /// instant impulse or a zero Δv.
    public func burnSteps(dt: Double) -> Int {
        guard case let .finite(a) = thrust else { return 0 }
        let dv = deltaV.length
        let perStep = a * dt
        guard dv > 0, perStep > 0, dv.isFinite, perStep.isFinite else { return 0 }
        var n = Int((dv / perStep).rounded(.up))
        // Rounding in the division can add a step that would deliver nothing.
        if n > 1, dv - Double(n - 1) * perStep <= 0 { n -= 1 }
        return max(n, 1)
    }

    /// The step at which a finite burn has delivered all its Δv
    /// (`atStep + burnSteps`); `atStep` for an instant impulse.
    public func endStep(dt: Double) -> Int { atStep + burnSteps(dt: dt) }
}

/// A finite burn in progress (part of `World`'s state, so snapshots and
/// replay carry it).
public struct ActiveBurn: Equatable, Sendable {
    public let shipID: BodyID
    /// The step the burn started at (its impulse's `atStep`).
    public let startStep: Int
    /// The step at which it will have delivered all its Δv.
    public let endStep: Int
    /// Unit thrust direction, fixed in inertial space.
    public let direction: Vec2
    /// The scheduled input, for overlap checks and inspection.
    public let impulse: Impulse
    /// Δv delivered by each full step (`direction · a·dt`).
    let fullStep: Vec2
    /// Δv delivered by the last step: whatever is left, so the total is exact.
    let lastStep: Vec2

    init?(_ impulse: Impulse, dt: Double) {
        guard case let .finite(a) = impulse.thrust else { return nil }
        let n = impulse.burnSteps(dt: dt)
        guard n > 0 else { return nil }
        let dir = impulse.deltaV * (1 / impulse.deltaV.length)
        shipID = impulse.shipID
        startStep = impulse.atStep
        endStep = impulse.atStep + n
        direction = dir
        self.impulse = impulse
        fullStep = dir * (a * dt)
        lastStep = impulse.deltaV - fullStep * Double(n - 1)
    }

    /// Δv for the step that starts at `step`.
    func deltaV(forStepAt step: Int) -> Vec2 { step == endStep - 1 ? lastStep : fullStep }
}

/// Errors the engine reports instead of silently ignoring bad requests.
public enum SimError: Error, Equatable, Sendable {
    case invalidConfig(String)
    case invalidBody(BodyID)
    case duplicateBody(BodyID)
    case unknownBody(BodyID)
    /// Impulses only go to ships.
    case notAShip(BodyID)
    /// The ship has already crashed; it can't take impulses.
    case shipCrashed(BodyID)
    /// The impulse's step (or an advance target) is before the world's current step.
    case stepInPast(requested: Int, current: Int)
    case nonFiniteImpulse(BodyID)
    /// A finite burn's acceleration must be finite and > 0.
    case invalidThrust(BodyID)
    /// The ship already has a finite burn pending or in progress over the
    /// requested burn's start (at most one burn per ship at a time).
    case burnOverlap(BodyID)
    case invalidArgument(String)
}

/// Something that happened during a step, reported as a value.
public struct Event: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// `body` touched massive body `with` (distance ≤ sum of radii). For a
        /// ship this is a crash; massive–massive contact is only reported,
        /// once when it starts.
        case collision(body: BodyID, with: BodyID)
        /// A ship entered `body`'s close-encounter zone.
        case encounterBegan(ship: BodyID, body: BodyID, distance: Double)
        /// The ship's closest sampled approach to `body` inside the zone.
        /// The event's `step` is the step at which that distance was reached.
        case closestApproach(ship: BodyID, body: BodyID, distance: Double)
        /// The ship left `body`'s close-encounter zone.
        case encounterEnded(ship: BodyID, body: BodyID)
        /// A scheduled impulse (or burn) fell due after its ship had crashed; it was dropped.
        case impulseDiscarded(Impulse)
    }

    public let step: Int
    public let kind: Kind
}
