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
    /// Pool size: selected + aimed-near + show-all planets, with room to spare.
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

    /// A planet's or moon's primary: its planet for a moon, else the star.
    static func primary(of id: BodyID) -> BodyID? {
        switch DemoSystem.look(id)?.role {
        case .moon: DemoSystem.atlas
        case .planet: DemoSystem.star
        default: nil
        }
    }

    /// `id`'s current Hill radius in `world`, nil for bodies that have none
    /// (the star, ships, asteroids, missing bodies).
    static func hillRadius(of id: BodyID, in world: World) -> Double? {
        guard let p = primary(of: id), let b = world.body(id), let m = world.body(p), b.kind == .massive
        else { return nil }
        let r = hillRadius(distance: (b.position - m.position).length, mass: b.mass, primaryMass: m.mass)
        return r > 0 ? r : nil
    }

    /// Zone opacity (0…1) for a circle of `screenRadius` points: the zoom fade.
    static func fade(screenRadius r: Double) -> Double {
        let t = (r - PullZoneTuning.fadeInStart) / (PullZoneTuning.fadeInEnd - PullZoneTuning.fadeInStart)
        return min(max(t, 0), 1)
    }

    /// The bodies whose zones are drawn: the selected body; while a ship is
    /// aimed, every zone it's within `aimNearFactor` Hill radii of; with
    /// show-all, every planet. Ascending id order, no repeats.
    static func shown(selected: BodyID?, aimingShip: BodyID?, showAll: Bool, in world: World) -> [BodyID] {
        var ids: [BodyID] = []
        func add(_ id: BodyID) { if !ids.contains(id), hillRadius(of: id, in: world) != nil { ids.append(id) } }
        if let selected { add(selected) }
        if let s = aimingShip.flatMap({ world.body($0) }) {
            for b in world.bodies {
                guard let h = hillRadius(of: b.id, in: world) else { continue }
                if (s.position - b.position).length <= PullZoneTuning.aimNearFactor * h { add(b.id) }
            }
        }
        if showAll && PullZoneTuning.showAllFollowsFuturesToggle {
            for b in world.bodies where DemoSystem.look(b.id)?.role == .planet { add(b.id) }
        }
        return Array(ids.sorted().prefix(PullZoneTuning.slots))
    }
}
