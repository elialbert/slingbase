import Foundation
import SlingCore

/// A planet the builder has converted, and the panel it is the hub of: an arc of the planet's
/// own track with the planet in the middle, turning with it. Ore grows it, the same both ways,
/// until it is all the way round: then the ring is closed.
///
/// Nothing in the engine knows of it: the planet is there as it was, and pulls as it did.
public struct Ring: Equatable, Sendable {
    public let planet: BodyID
    /// The step it was begun at.
    public let born: Int
    /// The planet's track: where the arc is, and at what angle its middle.
    public let track: Track
    /// How much of the track is panel: `length` when it is closed.
    public internal(set) var built: Double

    init(_ planet: CyclerSystem.Planet, born: Int) {
        self.planet = planet.id
        self.born = born
        track = Track(radius: planet.rail.radius, angularSpeed: planet.rail.angularSpeed, phase: planet.rail.phase)
        // (no ring is closed as it begins, however small a track a save may say there is)
        built = 0
        built = min(Cycler.firstArc, length / 2)
    }

    /// All the way round.
    public var length: Double { 2 * .pi * track.radius }
    public var isClosed: Bool { built >= length }
    /// How far the arc reaches to either side of its hub, as an angle: π when it is closed.
    public var halfAngle: Double { isClosed ? .pi : built / (2 * track.radius) }

    /// The angle of its hub from the star at `step` (fractions allowed, for drawing): the middle of the arc.
    public func hubAngle(atStep step: Double, dt: Double) -> Double { track.phase + track.angularSpeed * (step * dt) }

    /// How far from its track `position` is, if a probe there can hand over to the panel at `step`:
    /// within `Cycler.panelReach`, and beside what is built.
    public func distance(to position: Vec2, atStep step: Double, dt: Double) -> Double? {
        let off = abs(position.length - track.radius)
        guard off < Cycler.panelReach else { return nil }
        if isClosed { return off }
        let along = (atan2(position.y, position.x) - hubAngle(atStep: step, dt: dt)).remainder(dividingBy: 2 * .pi)
        return abs(along) <= halfAngle ? off : nil
    }
}

/// The rings there are, in the order they were begun. (In place, and not in an array: a copy of
/// a game is made for every preview.)
public struct Rings: Equatable, Sendable, RandomAccessCollection {
    private var first, second, third, fourth, fifth: Ring?
    public private(set) var count = 0
    /// One for each planet there can be, home among them.
    static let most = CyclerSystem.mostPlanets

    public var startIndex: Int { 0 }
    public var endIndex: Int { count }

    public internal(set) subscript(k: Int) -> Ring {
        get {
            precondition((0..<count).contains(k), "ring \(k) of \(count)")
            let ring = switch k {
            case 0: first
            case 1: second
            case 2: third
            case 3: fourth
            default: fifth
            }
            guard let ring else { preconditionFailure("ring \(k) of \(count)") }
            return ring
        }
        set {
            precondition((0..<count).contains(k), "ring \(k) of \(count)")
            put(newValue, at: k)
        }
    }

    /// The ring `planet` is the hub of, if it has been converted.
    public subscript(planet: BodyID) -> Ring? { first { $0.planet == planet } }

    mutating func append(_ ring: Ring) {
        precondition(count < Self.most)
        put(ring, at: count)
        count += 1
    }

    private mutating func put(_ ring: Ring, at k: Int) {
        switch k {
        case 0: first = ring
        case 1: second = ring
        case 2: third = ring
        case 3: fourth = ring
        default: fifth = ring
        }
    }
}
