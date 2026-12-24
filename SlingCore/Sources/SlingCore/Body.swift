/// A body's stable identity. Bodies are kept, and accelerations summed, in
/// ascending id order.
public struct BodyID: Hashable, Comparable, Sendable, CustomStringConvertible {
    public let rawValue: Int
    public init(_ rawValue: Int) { self.rawValue = rawValue }
    public static func < (a: BodyID, b: BodyID) -> Bool { a.rawValue < b.rawValue }
    public var description: String { "#\(rawValue)" }
}

/// A star, planet, moon or spacecraft.
public struct Body: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// Attracts every other body and is attracted by the other massive
        /// bodies, unless it is pinned or on a rail.
        case massive
        /// Massless spacecraft: feels gravity, exerts none, can take impulses.
        case ship
        /// Massless passive body (e.g. an asteroid in a belt): feels gravity,
        /// exerts none, takes no impulses, never collides and reports no
        /// events. Nothing else in the world depends on it, so a world
        /// without its particles evolves every other body bit-identically
        /// (`World.withoutParticles()`).
        case particle
    }

    /// Where a crashed ship is stuck: on the surface of `body`, at `offset`
    /// from its centre, since `step`.
    public struct Crash: Equatable, Sendable {
        public let body: BodyID
        public let step: Int
        public let offset: Vec2
    }

    public let id: BodyID
    public let kind: Kind
    public internal(set) var position: Vec2
    public internal(set) var velocity: Vec2
    /// Mass in game units. Always 0 for ships and particles.
    public let mass: Double
    /// Collision radius. A ship may have radius 0 (a point).
    public let radius: Double
    /// A pinned body never moves (e.g. a fixed star). It still attracts.
    public let pinned: Bool
    /// The circular track this massive body follows instead of being
    /// integrated, if any. It still attracts.
    public let rail: Rail?
    /// Set when a ship hits a massive body; it then rides along with it.
    public internal(set) var crash: Crash?

    public var isShip: Bool { kind == .ship }
    public var isParticle: Bool { kind == .particle }
    /// Pinned, railed or crashed bodies are not integrated.
    var isFree: Bool { !pinned && crash == nil && rail == nil }

    public static func massive(
        id: BodyID, position: Vec2, velocity: Vec2 = .zero,
        mass: Double, radius: Double, pinned: Bool = false
    ) -> Body {
        Body(id: id, kind: .massive, position: position, velocity: pinned ? .zero : velocity,
             mass: mass, radius: radius, pinned: pinned, rail: nil, crash: nil)
    }

    /// A massive body on a rail. `World` places it for its step when it is
    /// created; until then its position and velocity are zero.
    public static func massive(id: BodyID, mass: Double, radius: Double, rail: Rail) -> Body {
        Body(id: id, kind: .massive, position: .zero, velocity: .zero,
             mass: mass, radius: radius, pinned: false, rail: rail, crash: nil)
    }

    public static func ship(id: BodyID, position: Vec2, velocity: Vec2 = .zero, radius: Double = 0) -> Body {
        Body(id: id, kind: .ship, position: position, velocity: velocity,
             mass: 0, radius: radius, pinned: false, rail: nil, crash: nil)
    }

    public static func particle(id: BodyID, position: Vec2, velocity: Vec2 = .zero) -> Body {
        Body(id: id, kind: .particle, position: position, velocity: velocity,
             mass: 0, radius: 0, pinned: false, rail: nil, crash: nil)
    }

    func validate() throws(SimError) {
        let finite = position.x.isFinite && position.y.isFinite && velocity.x.isFinite && velocity.y.isFinite
        guard finite, mass.isFinite, mass >= 0, radius.isFinite, radius >= 0 else { throw .invalidBody(id) }
    }
}
