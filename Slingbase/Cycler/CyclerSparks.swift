import CyclerCore
import Foundation
import SlingCore
import SpriteKit

/// What a spark flies to, or a ring rides on.
enum SparkTarget: Equatable {
    case none, rock(Int), mote(Int), body(BodyID), station(StationID)
    /// The panel this planet is the hub of, this far round from it, radians.
    case panel(BodyID, along: Double)
}

/// Sparks and opening rings (web/src/app/particles.ts), in fixed arrays: a new
/// one takes the oldest's place. Places are world units and lives game
/// seconds, so they slow down with the clock. The only random numbers in the
/// game are here, and only the picture sees them.
@MainActor
struct CyclerSparks {
    static let capacity = 512, ringCapacity = 24

    private struct Spark {
        var place = Vec2.zero, velocity = Vec2.zero
        var age = 1.0, life = 0.0
        /// Points.
        var size = 0.0
        var hue = Glow.white
        var target = SparkTarget.none
        /// How far it bows sideways on its way to its target, as a part of the way.
        var bow = 0.0
    }

    private struct Ring {
        var place = Vec2.zero
        var age = 1.0, life = 0.0
        var from = 0.0, to = 0.0
        var hue = Glow.white
        var on = SparkTarget.none
    }

    private var sparks = [Spark](repeating: Spark(), count: capacity)
    private var rings = [Ring](repeating: Ring(), count: ringCapacity)
    private var nextSpark = 0, nextRing = 0
    private static let colors = Glow.allCases.map { $0.color }

    #if DEBUG
    /// Tests: how many have been lit (round and round).
    var countForTesting: Int { nextSpark }
    var ringsLitForTesting: Int { nextRing }
    #endif

    private mutating func add(_ s: Spark) {
        sparks[nextSpark] = s
        nextSpark = (nextSpark + 1) % Self.capacity
    }

    /// One flying free.
    mutating func spark(_ at: Vec2, _ velocity: Vec2, life: Double, size: Double, _ hue: Glow) {
        add(Spark(place: at, velocity: velocity, age: 0, life: life, size: size, hue: hue))
    }

    /// One that drifts off at `velocity` and is drawn into `target`.
    mutating func draw(_ at: Vec2, _ velocity: Vec2, into target: SparkTarget, life: Double, size: Double, _ hue: Glow, bow: Double) {
        add(Spark(place: at, velocity: velocity, age: 0, life: life, size: size, hue: hue, target: target, bow: bow))
    }

    /// `n` thrown along `direction` ± `spread` radians, on top of `velocity`.
    mutating func jet(_ n: Int, _ at: Vec2, _ velocity: Vec2, along direction: Vec2, speed: Double, spread: Double, life: Double, size: Double, _ hue: Glow) {
        let middle = atan2(direction.y, direction.x)
        for _ in 0..<n {
            let a = middle + .random(in: -spread...spread), v = speed * .random(in: 0.35...1)
            spark(at, velocity + Vec2(cos(a) * v, sin(a) * v), life: life * .random(in: 0.5...1), size: size * .random(in: 0.6...1.2), hue)
        }
    }

    /// A ring opening from `from` to `to` world units.
    mutating func ring(_ at: Vec2, from: Double, to: Double, life: Double, _ hue: Glow, on: SparkTarget = .none) {
        rings[nextRing] = Ring(place: at, age: 0, life: life, from: from, to: to, hue: hue, on: on)
        nextRing = (nextRing + 1) % Self.ringCapacity
    }

    /// Moves everything on by `seconds` of game time and draws it.
    mutating func frame(seconds: Double, scale: Double, glows: GlowPool, ringPool: RingPool,
                        screen: (Vec2) -> Vec2, locate: (SparkTarget) -> Vec2?) {
        for i in sparks.indices where sparks[i].age < sparks[i].life {
            sparks[i].age += seconds
            sparks[i].place = sparks[i].place + sparks[i].velocity * seconds
            let s = sparks[i], p = s.age / s.life
            guard p < 1 else { continue }
            var at = s.place, alpha = (1 - p) * (1 - p), size = s.size * (1 - 0.5 * p)
            if s.target != .none {
                guard let to = locate(s.target) else {
                    sparks[i].age = s.life
                    continue
                }
                let q = p * p, side = s.bow * sin(.pi * q), way = to - at
                at = at + Vec2(way.x * q - way.y * side, way.y * q + way.x * side)
                alpha = 0.55 + 0.45 * q
                size = s.size * (p > 0.9 ? 1.7 : 1)
            }
            glows.glow(s.hue, screen(at), size, alpha)
        }
        for i in rings.indices where rings[i].age < rings[i].life {
            rings[i].age += seconds
            if rings[i].on != .none, let at = locate(rings[i].on) { rings[i].place = at }
            let r = rings[i], p = r.age / r.life
            guard p < 1 else { continue }
            let open = 1 - (1 - p) * (1 - p)
            ringPool.ring(screen(r.place), (r.from + (r.to - r.from) * open) * scale, width: 1.5, Self.colors[r.hue.rawValue], 0.8 * (1 - p))
        }
    }

    /// Sparks alive.
    var live: Int { sparks.count { $0.age < $0.life } }
}
