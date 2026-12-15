import Foundation
import SlingCore

/// Tuning for pull zones (0012): faint Hill-radius circles. Every constant
/// for them lives here.
enum PullZoneTuning {
    /// Stroke opacity at full strength, and line width in points.
    static let alpha = 0.22, lineWidth = 1.0
    /// Fade with zoom, by the circle's on-screen radius (points): invisible
    /// below `fadeInStart`, full from `fadeInEnd`, so a whole-system view
    /// isn't cluttered by many tiny rings.
    static let fadeInStart = 8.0, fadeInEnd = 28.0
    /// Circles bigger than this on screen (points) are skipped: the ring is
    /// far off screen and the path would be absurd.
    static let maxScreenRadius = 20_000.0
    /// While aiming a burn, the zone of every body the ship is within this
    /// many Hill radii of is shown.
    static let aimNearFactor = 2.0
    /// Whether the existing show-all toggle (0010) also shows every pull
    /// zone (owner-may-flip: yes, no extra button; false = zones only on
    /// the selected body and while aiming).
    static let showAllFollowsFuturesToggle = true
    /// Pool size: show-all planets and moon, with room to spare.
    static let slots = 10
}

/// Hill radii from live state.
enum PullZone {
    /// r_H ≈ r (m / 3M)^(1/3): `r` the body's current distance to its primary,
    /// `mass` its mass, `primaryMass` the primary's. Same convention as the
    /// 0009 table, but with the instantaneous r, so it breathes slightly on
    /// eccentric orbits (a display aid, not 0009's periapsis-based scale).
    static func hillRadius(distance r: Double, mass: Double, primaryMass: Double) -> Double {
        guard primaryMass > 0, mass > 0, r.isFinite else { return 0 }
        return r * cbrt(mass / (3 * primaryMass))
    }

    /// The instantaneous Hill radius r_H = r·(m / 3M)^(1/3) of massive body
    /// `index`, r its current distance to its primary (it breathes on an
    /// eccentric orbit). The primary is the heavier massive body with the
    /// strongest pull on it (Atlas for the moon, the star for a planet). nil
    /// for a pinned body or one with no heavier body to orbit. The one shared
    /// helper: 0015's zones use it too.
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
        let r = (b.position - primary.position).length
        guard r > 0 else { return nil }
        let hill = hillRadius(distance: r, mass: b.mass, primaryMass: primary.mass)
        return hill.isFinite && hill > 0 ? hill : nil
    }

    static func hillRadius(of id: BodyID, in world: World) -> Double? {
        world.index(of: id).flatMap { hillRadius(ofBodyAt: $0, in: world) }
    }

    /// Zone opacity (0…1) for a circle of `screenRadius` points: the zoom fade.
    static func fade(screenRadius r: Double) -> Double {
        let t = (r - PullZoneTuning.fadeInStart) / (PullZoneTuning.fadeInEnd - PullZoneTuning.fadeInStart)
        return min(max(t, 0), 1)
    }

    /// Fills `out` (cleared first, its storage kept: no per-frame allocation)
    /// with the bodies whose zones are drawn, in world (ascending id) order:
    /// the selected body; while a ship is aimed, every zone it's within
    /// `aimNearFactor` Hill radii of; with show-all, every planet and moon.
    static func shown(selected: BodyID?, aimingShip: BodyID?, showAll: Bool, in world: World,
                      into out: inout [BodyID]) {
        out.removeAll(keepingCapacity: true)
        let ship = aimingShip.flatMap { world.body($0) }
        let all = showAll && PullZoneTuning.showAllFollowsFuturesToggle
        for (i, b) in world.bodies.enumerated() where b.kind == .massive && !b.pinned {
            guard out.count < PullZoneTuning.slots else { break }
            let wanted: Bool
            if b.id == selected { wanted = true }
            else if all { wanted = true }
            else if let ship, let h = hillRadius(ofBodyAt: i, in: world) {
                wanted = (ship.position - b.position).length <= PullZoneTuning.aimNearFactor * h
            } else { wanted = false }
            if wanted, hillRadius(ofBodyAt: i, in: world) != nil { out.append(b.id) }
        }
    }
}
