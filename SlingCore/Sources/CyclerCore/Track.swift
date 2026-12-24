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

    /// The 78 rocks every game starts with. Belts go all the way round, in
    /// gentle clumps: any orbit that crosses one meets something. In order: the
    /// inner belt, the belt between Tide and Dune, the rich one between Dune
    /// and Atlas, and Atlas's trojans (L4's six, then L5's).
    static let field: [Rock] = {
        var random = Mulberry32(seed: 20261)
        var rocks: [Rock] = []
        func add(_ r: Double, _ phase: Double, _ radius: Double, grade: Double, ore: Double) {
            rocks.append(Rock(track: Track(radius: r, angularSpeed: Cycler.orbitRate(radius: r), phase: phase),
                              radius: radius, grade: grade, cap: ore, ore: ore))
        }
        /// The angle of rock `k` of `n`: evenly spaced, then clumped and jittered.
        func angle(_ k: Int, of n: Int, clump: Double, wave: Double) -> Double {
            let k = Double(k)
            return ((k + clump * sin(k * wave) + 0.3 * random.next()) / Double(n)) * 2 * Double.pi
        }
        // (the order values are drawn in is part of the layout: distance, angle, size)
        for k in 0..<Cycler.innerRocks {
            let r = 112 + 18 * random.next(), phase = angle(k, of: Cycler.innerRocks, clump: 0.35, wave: 1.8)
            add(r, phase, 1.8 + 0.8 * random.next(), grade: 1, ore: 60)
        }
        for k in 0..<28 {
            let r = Cycler.belt.inner + Cycler.belt.width * random.next(), phase = angle(k, of: 28, clump: 0.35, wave: 1.8)
            add(r, phase, 2 + random.next(), grade: 1, ore: 80)
        }
        for k in 0..<24 {
            let r = 315 + 45 * random.next(), phase = angle(k, of: 24, clump: 0.5, wave: 1.3)
            add(r, phase, 2.5 + 1.5 * random.next(), grade: 3, ore: 140)
        }
        // Trojans keep Atlas's pace whatever their distance, so they stay 60° ahead of it and behind.
        let atlas = Cycler.planets[2]
        for side in [1.0, -1.0] {
            for k in 0..<6 {
                let r = atlas.orbitRadius - 14 + 28 * random.next()
                let phase = atlas.phase + side * (Double.pi / 3) + (Double(k) - 2.5) * 0.055
                let track = Track(radius: r, angularSpeed: Cycler.orbitRate(radius: atlas.orbitRadius), phase: phase)
                rocks.append(Rock(track: track, radius: 3 + random.next(), grade: 5, cap: 200, ore: 200))
            }
        }
        return rocks
    }()
}
