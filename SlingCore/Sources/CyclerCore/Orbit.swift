import Foundation
import SlingCore

/// An ellipse round the star in closed form: where something on it is at any
/// step. Eccentricity 0 is a circle (a planet's L4 or L5).
public struct Orbit: Equatable, Sendable {
    public let semiMajorAxis: Double
    public let eccentricity: Double
    /// Direction of periapsis from the star, radians.
    public let periapsisAngle: Double
    /// rad/s; negative goes clockwise.
    public let meanMotion: Double
    /// Mean anomaly at step 0.
    public let meanAnomalyAtStart: Double

    /// Where it is at `step` (fractions allowed, for drawing).
    ///
    /// Never inlined, like `Rail.state`: gates push by it, in the game and in
    /// previews, and two copies could be optimised to round differently.
    @inline(never)
    public func position(atStep step: Double, dt: Double) -> Vec2 {
        let a = semiMajorAxis, e = eccentricity
        let mean = meanAnomalyAtStart + meanMotion * (step * dt)
        if e == 0 {
            let angle = periapsisAngle + mean
            return Vec2(a * cos(angle), a * sin(angle))
        }
        // Kepler's equation by Newton, a fixed number of turns so it is the
        // same every time. For e ≤ 0.8 from this start, eight is past the last
        // bit (pinned by a test).
        var anomaly = mean + e * sin(mean)
        for _ in 0..<8 { anomaly -= (anomaly - e * sin(anomaly) - mean) / (1 - e * cos(anomaly)) }
        let x = a * (cos(anomaly) - e), y = a * (1 - e * e).squareRoot() * sin(anomaly)
        let c = cos(periapsisAngle), s = sin(periapsisAngle)
        return Vec2(x * c - y * s, x * s + y * c)
    }

    /// The way something on it is going at `step`, as an angle.
    public func heading(atStep step: Double, dt: Double) -> Double {
        let d = position(atStep: step, dt: dt) - position(atStep: step - 1, dt: dt)
        return atan2(d.y, d.x)
    }
}

/// A planet's L4 (60° ahead of it on its track) or L5 (60° behind).
public struct LagrangePoint: Equatable, Sendable {
    public enum Side: Equatable, Sendable { case ahead, behind }
    public let planet: BodyID
    public let side: Side

    /// Both of every planet, in the planets' order, the one ahead first.
    public static let all: [(point: LagrangePoint, orbit: Orbit)] = Cycler.planets.flatMap { p in
        [(Side.ahead, 1.0), (.behind, -1.0)].map { side, sign in
            (LagrangePoint(planet: p.id, side: side),
             Orbit(semiMajorAxis: p.orbitRadius, eccentricity: 0, periapsisAngle: 0,
                   meanMotion: Cycler.orbitRate(radius: p.orbitRadius),
                   meanAnomalyAtStart: p.phase + (sign * Double.pi) / 3))
        }
    }
}

/// The track a seed at `position` going at `velocity` would be unfolded onto
/// at `step`: a planet's L4 or L5 if it is within reach of one, else the
/// ellipse it is on round the star alone. Nil where that ellipse isn't one to
/// keep: open, too stretched, too near the star, or out past the edge.
public func deployOrbit(
    position p: Vec2, velocity v: Vec2, atStep step: Int, config: CyclerConfig, dt: Double
) -> (orbit: Orbit, snap: LagrangePoint?)? {
    for l in LagrangePoint.all where (p - l.orbit.position(atStep: Double(step), dt: dt)).length < config.snapRadius {
        return (l.orbit, l.point)
    }
    let mu = Cycler.starMass, r = p.length, energy = (v.x * v.x + v.y * v.y) / 2 - mu / r
    guard energy < 0 else { return nil }
    let a = -mu / (2 * energy), h = p.x * v.y - p.y * v.x
    let ex = (v.y * h) / mu - p.x / r, ey = (-v.x * h) / mu - p.y / r
    let e = (ex * ex + ey * ey).squareRoot()
    guard e <= Cycler.orbitMaxEccentricity, a * (1 - e) >= Cycler.orbitNear,
          a * (1 + e) <= Cycler.lost * Cycler.orbitFar, h != 0
    else { return nil }
    let n = (h < 0 ? -1.0 : 1.0) * (mu / (a * a * a)).squareRoot(), time = Double(step) * dt
    if e == 0 {
        return (Orbit(semiMajorAxis: a, eccentricity: 0, periapsisAngle: 0, meanMotion: n,
                      meanAnomalyAtStart: atan2(p.y, p.x) - n * time), nil)
    }
    // A clockwise orbit is a counterclockwise one run backwards (n < 0), so
    // its anomalies are measured counterclockwise too.
    let peri = atan2(ey, ex), c = cos(peri), s = sin(peri)
    let anomaly = atan2((-p.x * s + p.y * c) / (a * (1 - e * e).squareRoot()), (p.x * c + p.y * s) / a + e)
    return (Orbit(semiMajorAxis: a, eccentricity: e, periapsisAngle: peri, meanMotion: n,
                  meanAnomalyAtStart: anomaly - e * sin(anomaly) - n * time), nil)
}
