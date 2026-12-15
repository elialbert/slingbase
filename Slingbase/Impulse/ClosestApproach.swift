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

    /// The instantaneous Hill radius r_H = r·(m / 3M)^(1/3) of massive body
    /// `index`, r its current distance to its primary (the 0012 convention:
    /// it breathes on an eccentric orbit). The primary is the heavier massive
    /// body with the strongest pull on it. nil for a pinned body or one with
    /// no heavier body to orbit.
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
        let rLen = (b.position - primary.position).length
        guard rLen > 0 else { return nil }
        let hill = rLen * Foundation.cbrt(b.mass / (3 * primary.mass))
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
    /// closing in, or already receding): no tick, but one inside the first or
    /// last segment is.
    static func find(steps: [Int], ship: [Vec2], subjects: [Subject]) -> [Approach] {
        let n = min(steps.count, ship.count)
        guard n >= 2 else { return [] }
        var found: [Approach] = []
        for s in subjects where s.positions.count >= n && s.zone > 0 {
            // Sampled distances; a local minimum of these brackets the true one.
            // Each segment's relative motion is linear, so its distance is
            // convex: one minimum, interior when its unclamped parameter is
            // in (0, 1). A sample is a minimum when the segment before it
            // still falls to its end (parameter ≥ 1) and the one after
            // rises from its start (≤ 0); that also dedupes a minimum
            // shared by two segments, and a flat stretch counts once.
            var raw = [Double](repeating: 0, count: n - 1)
            for k in 0..<(n - 1) { raw[k] = refine(k, ship: ship, body: s.positions).raw }
            func add(_ i: Int, _ t: Double, _ distance: Double) {
                guard distance < s.zone else { return }
                let step = Double(steps[i]) + Double(steps[i + 1] - steps[i]) * t
                found.append(Approach(body: s.id, index: i, fraction: t, step: step, distance: distance,
                                      position: ship[i] + (ship[i + 1] - ship[i]) * t))
            }
            for k in 0..<(n - 1) {
                if raw[k] > 0, raw[k] < 1 {
                    add(k, raw[k], refine(k, ship: ship, body: s.positions).distance)
                }
                if k >= 1, raw[k - 1] >= 1, raw[k] <= 0 {
                    add(k, 0, (ship[k] - s.positions[k]).length)
                }
            }
        }
        found.sort { ($0.step, $0.body) < ($1.step, $1.body) }
        return found.count > ApproachTuning.maxPerPath ? Array(found.prefix(ApproachTuning.maxPerPath)) : found
    }

    /// Minimum of |ship − body| over sample interval `k`, both interpolated linearly.
    /// `raw` is the unclamped parameter of the line's minimum (0 if the
    /// relative position doesn't change).
    private static func refine(_ k: Int, ship: [Vec2], body: [Vec2]) -> (distance: Double, fraction: Double, raw: Double) {
        let r0 = ship[k] - body[k]
        let dr = (ship[k + 1] - body[k + 1]) - r0
        let len2 = dr.lengthSquared
        let raw = len2 > 0 ? -r0.dot(dr) / len2 : 0
        let t = min(max(raw, 0), 1)
        return ((r0 + dr * t).length, t, raw)
    }

    /// The approach to label: the earliest ahead of `currentStep` at the
    /// targeted body if there is one (0010), else the earliest of all.
    static func labelled(_ approaches: [Approach], after currentStep: Int, target: BodyID?) -> Approach? {
        let ahead = approaches.filter { $0.step > Double(currentStep) }
        if let target, let hit = ahead.first(where: { $0.body == target }) { return hit }
        return ahead.first
    }
}
