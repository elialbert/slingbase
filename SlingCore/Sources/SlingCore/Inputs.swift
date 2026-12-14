/// A change of a ship's velocity by `deltaV`, applied at a step boundary.
///
/// An impulse with `atStep == n` is applied when the world is at step `n`,
/// i.e. after the closing kick of step `n - 1 → n` and before the opening
/// kick of step `n → n + 1`. Impulses due at the same step apply in the
/// order they were scheduled.
public struct Impulse: Equatable, Sendable {
    public let shipID: BodyID
    public let deltaV: Vec2
    public let atStep: Int

    public init(shipID: BodyID, deltaV: Vec2, atStep: Int) {
        self.shipID = shipID
        self.deltaV = deltaV
        self.atStep = atStep
    }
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
        /// A scheduled impulse fell due after its ship had crashed; it was dropped.
        case impulseDiscarded(Impulse)
    }

    public let step: Int
    public let kind: Kind
}
