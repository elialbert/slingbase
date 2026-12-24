import Foundation
import SlingCore

/// A circular track round the star that something which isn't an engine body
/// (a rock) rides: angle = phase + angularSpeed·t, the arithmetic of a `Rail`.
public struct Track: Equatable, Sendable {
    public let radius: Double
    /// rad/s, counterclockwise.
    public let angularSpeed: Double
    /// Angle at step 0.
    public let phase: Double

    /// Where it is at `step` (fractions allowed, for drawing).
    public func position(atStep step: Double, dt: Double) -> Vec2 {
        let angle = phase + angularSpeed * (step * dt)
        return Vec2(radius * cos(angle), radius * sin(angle))
    }

    /// The velocity of something on the track that is at `position`.
    func velocity(at position: Vec2) -> Vec2 {
        Vec2(-angularSpeed * position.y, angularSpeed * position.x)
    }
}

/// Mulberry32: a seeded generator, for laying out the system and for what a
/// comet is like. Integer arithmetic, so it is the web's to the bit. Never
/// advanced by a step.
struct Mulberry32 {
    private var state: UInt32
    init(seed: Int) { state = UInt32(truncatingIfNeeded: seed) }

    /// The next value in 0..<1.
    mutating func next() -> Double {
        state &+= 0x6d2b_79f5
        var t = state
        t = (t ^ (t >> 15)) &* (t | 1)
        t ^= t &+ (t ^ (t >> 7)) &* (t | 61)
        return Double(t ^ (t >> 14)) / 4_294_967_296
    }
}

/// Something to skim ore off. Not an engine body: it pulls on nothing, can't
/// be crashed into, and is where its track says at any step.
public struct Rock: Equatable, Sendable {
    public let track: Track
    /// Drawn size.
    public let radius: Double
    /// Worth of each unit of its ore.
    public let grade: Double
    /// Most ore it holds.
    public let cap: Double
    public internal(set) var ore: Double
    /// Step it was last skimmed at.
    public internal(set) var touched = -1_000_000_000
}
