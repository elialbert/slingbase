import Foundation
import SlingCore

/// Tuning for the closest-approach readout (0015). Every constant lives here.
enum ApproachTuning {
    /// A body's contact zone, in body radii: a path passing closer than this
    /// is an encounter even where the body's Hill radius is smaller.
    static let contactRadii = 10.0
    /// Most approach ticks kept per path (a ship orbiting a planet passes
    /// periapsis every lap; the earliest are the ones that matter).
    static let maxPerPath = 12
}

/// The closest point of a predicted path to one body, within that body's
/// zone (the larger of its Hill radius and `ApproachTuning.contactRadii`
/// radii). One per encounter (per local minimum of the distance).
struct Approach: Equatable, Sendable {
    let body: BodyID
    /// The path interval it lies in: between samples `index` and `index + 1`,
    /// `fraction` (0…1) of the way along. A renderer places the tick by
    /// projecting both samples (0006 frames subtract the origin at each
    /// sample's own step) and interpolating, so it lands on the drawn path.
    let index: Int
    let fraction: Double
    /// The step of the closest point (fractional: between samples).
    let step: Double
    /// Centre-to-centre distance there, in world units.
    let distance: Double
    /// The ship's position there in the world frame (on the sampled path).
    let position: Vec2
}

/// Closest-approach search over a predicted path. Pure: no world is touched.
enum ClosestApproach {
    /// One massive body's sampled path and zone.
    struct Subject {
        let id: BodyID
        let zone: Double
        /// Position at each of the ship path's samples.
        let positions: [Vec2]
    }

    /// The Hill radius r_H = q·(m / 3M)^(1/3) of massive body `index`, q =
    /// a(1 − e) its periapsis about its primary (the 0012 convention), from
    /// its state in `world`. The primary is the heavier massive body with
    /// the strongest pull on it. nil for a pinned body or one with no
    /// heavier body to orbit.
    static func hillRadius(ofBodyAt index: Int, in world: World) -> Double? {
        let b = world.bodies[index]
        guard b.kind == .massive, !b.pinned else { return nil }
        var primary: Body?
        var strongest = 0.0
        for other in world.bodies where other.kind == .massive && other.mass > b.mass {
            let d2 = (other.position - b.position).lengthSquared
            guard d2 > 0 else { continue }
            let pull = other.mass / d2
            if pull > strongest { strongest = pull; primary = other }
        }
        guard let primary else { return nil }
        let mu = world.config.gravitationalConstant * primary.mass
        let r = b.position - primary.position
        let v = b.velocity - primary.velocity
        let rLen = r.length
        guard mu > 0, rLen > 0 else { return nil }
        let energy = v.lengthSquared / 2 - mu / rLen
        let h = r.cross(v)
        let e = max(0, 1 + 2 * energy * h * h / (mu * mu)).squareRoot()
        let q: Double
        if energy < 0 {
            q = (-mu / (2 * energy)) * (1 - e)   // a(1 − e)
        } else {
            q = h * h / (mu * (1 + e))           // parabolic or hyperbolic periapsis
        }
        let hill = q * Foundation.cbrt(b.mass / (3 * primary.mass))
        return hill.isFinite && hill > 0 ? hill : nil
    }

    /// The zone radius of massive body `index`: its Hill radius or
    /// `ApproachTuning.contactRadii` radii, whichever is larger.
    static func zoneRadius(ofBodyAt index: Int, in world: World) -> Double {
        max(ApproachTuning.contactRadii * world.bodies[index].radius, hillRadius(ofBodyAt: index, in: world) ?? 0)
    }

    /// Every encounter's closest point, ascending by step (ties by body id),
    /// at most `ApproachTuning.maxPerPath`. Distances are refined inside each
    /// sample interval over the straight-line interpolation of both bodies
    /// (the very segments that are drawn), so a fast flyby that falls
    /// between samples is reported at its true minimum, not at a sample.
    /// A minimum on the first or last sample is not one (the path is still
    /// closing in, or already receding): no tick.
    static func find(steps: [Int], ship: [Vec2], subjects: [Subject]) -> [Approach] {
        let n = min(steps.count, ship.count)
        guard n >= 3 else { return [] }
        var found: [Approach] = []
        for s in subjects where s.positions.count >= n && s.zone > 0 {
            // Sampled distances; a local minimum of these brackets the true one.
            var d = [Double](repeating: 0, count: n)
            for k in 0..<n { d[k] = (ship[k] - s.positions[k]).length }
            for k in 1..<(n - 1) where d[k] < d[k - 1] && d[k] <= d[k + 1] {
                // Refine in both neighbouring intervals; keep the closer.
                let before = refine(k - 1, ship: ship, body: s.positions)
                let after = refine(k, ship: ship, body: s.positions)
                let best = before.distance <= after.distance ? (k - 1, before) : (k, after)
                guard best.1.distance < s.zone else { continue }
                let i = best.0
                let t = best.1.fraction
                let step = Double(steps[i]) + Double(steps[i + 1] - steps[i]) * t
                found.append(Approach(body: s.id, index: i, fraction: t, step: step, distance: best.1.distance,
                                      position: ship[i] + (ship[i + 1] - ship[i]) * t))
            }
        }
        found.sort { ($0.step, $0.body) < ($1.step, $1.body) }
        return found.count > ApproachTuning.maxPerPath ? Array(found.prefix(ApproachTuning.maxPerPath)) : found
    }

    /// Minimum of |ship − body| over sample interval `k`, both interpolated linearly.
    private static func refine(_ k: Int, ship: [Vec2], body: [Vec2]) -> (distance: Double, fraction: Double) {
        let r0 = ship[k] - body[k]
        let dr = (ship[k + 1] - body[k + 1]) - r0
        let len2 = dr.lengthSquared
        let t = len2 > 0 ? min(max(-r0.dot(dr) / len2, 0), 1) : 0
        return ((r0 + dr * t).length, t)
    }

    /// The approach to label: the earliest ahead of `currentStep` at the
    /// targeted body if there is one (0010), else the earliest of all.
    static func labelled(_ approaches: [Approach], after currentStep: Int, target: BodyID?) -> Approach? {
        let ahead = approaches.filter { $0.step > Double(currentStep) }
        if let target, let hit = ahead.first(where: { $0.body == target }) { return hit }
        return ahead.first
    }
}
