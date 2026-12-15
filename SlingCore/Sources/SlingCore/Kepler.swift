import Foundation

/// Osculating Kepler elements of a counterclockwise orbit in the plane, for
/// setting up eccentric orbits and for measuring them in tests. Setup and
/// diagnostics only: never used by the step (it uses libm trigonometry).
public struct OrbitalElements: Equatable, Sendable {
    /// Semi-major axis `a` (game units).
    public var semiMajorAxis: Double
    /// Eccentricity `e`, 0 ≤ e < 1.
    public var eccentricity: Double
    /// Longitude of periapsis ϖ: polar angle of the periapsis direction (radians).
    public var periapsisLongitude: Double
    /// Mean anomaly `M` (radians): 0 at periapsis, growing uniformly with time.
    public var meanAnomaly: Double

    public init(semiMajorAxis: Double, eccentricity: Double, periapsisLongitude: Double = 0, meanAnomaly: Double = 0) {
        self.semiMajorAxis = semiMajorAxis
        self.eccentricity = eccentricity
        self.periapsisLongitude = periapsisLongitude
        self.meanAnomaly = meanAnomaly
    }

    /// Mean longitude λ = ϖ + M (radians, not wrapped).
    public var meanLongitude: Double { periapsisLongitude + meanAnomaly }
    public var periapsis: Double { semiMajorAxis * (1 - eccentricity) }
    public var apoapsis: Double { semiMajorAxis * (1 + eccentricity) }

    /// Relative position and velocity for gravitational parameter `mu`
    /// (unsoftened two-body motion).
    public func state(mu: Double) -> (position: Vec2, velocity: Vec2) {
        let a = semiMajorAxis, e = eccentricity
        // Kepler's equation E − e·sin E = M by Newton's method; from E = M
        // (or π for high e) it converges in a handful of steps for e < 1.
        let m = remainder(meanAnomaly, 2 * Double.pi)
        var ecc = e < 0.8 ? m : (m < 0 ? -Double.pi : Double.pi)
        for _ in 0..<50 {
            let f = ecc - e * sin(ecc) - m
            let step = f / (1 - e * cos(ecc))
            ecc -= step
            if abs(step) < 1e-15 { break }
        }
        let cosE = cos(ecc), sinE = sin(ecc)
        let b = a * (1 - e * e).squareRoot()
        // Perifocal frame: periapsis along +x.
        let px = a * (cosE - e), py = b * sinE
        let rate = (mu / (a * a * a)).squareRoot() / (1 - e * cosE)   // dE/dt
        let vx = -a * sinE * rate, vy = b * cosE * rate
        let c = cos(periapsisLongitude), s = sin(periapsisLongitude)
        return (Vec2(px * c - py * s, px * s + py * c), Vec2(vx * c - vy * s, vx * s + vy * c))
    }

    /// The elements of relative position `r` and velocity `v` for
    /// gravitational parameter `mu`; nil unless bound and counterclockwise.
    public init?(position r: Vec2, velocity v: Vec2, mu: Double) {
        let rLen = r.length
        let h = r.cross(v)
        let energy = 0.5 * v.lengthSquared - mu / rLen
        guard rLen > 0, mu > 0, h > 0, energy < 0 else { return nil }
        let a = -mu / (2 * energy)
        // Eccentricity vector: (v × h)/μ − r̂, with v × (h ẑ) = (v.y·h, −v.x·h).
        let ev = Vec2(v.y * h / mu - r.x / rLen, -v.x * h / mu - r.y / rLen)
        let e = ev.length
        guard e < 1 else { return nil }
        let varpi = e > 0 ? atan2(ev.y, ev.x) : 0
        let trueAnomaly = atan2(r.y, r.x) - varpi
        // Eccentric anomaly from the true anomaly, then mean anomaly.
        let ecc = 2 * atan2(((1 - e) / (1 + e)).squareRoot() * sin(trueAnomaly / 2), cos(trueAnomaly / 2))
        self.init(semiMajorAxis: a, eccentricity: e, periapsisLongitude: varpi, meanAnomaly: ecc - e * sin(ecc))
    }
}

extension Scenario {
    /// Position and velocity on the Kepler orbit `elements` (counterclockwise,
    /// unsoftened) around `primary`, plus the primary's own position and
    /// velocity. μ as in `circularOrbit` (a pinned primary ignores the
    /// satellite's mass).
    public static func orbit(around primary: Body, _ elements: OrbitalElements, satelliteMass: Double = 0,
                             config: Config = .standard) -> (position: Vec2, velocity: Vec2) {
        let rel = elements.state(mu: gravitationalParameter(primary, satelliteMass, config))
        return (primary.position + rel.position, primary.velocity + rel.velocity)
    }
}

extension World {
    /// Osculating elements of `id`'s orbit around `primary` (two-body,
    /// unsoftened, μ = G·M of the primary, plus the body's own mass unless
    /// the primary is pinned). Nil if either is missing or the relative
    /// orbit isn't bound and counterclockwise.
    public func orbitalElements(of id: BodyID, relativeTo primary: BodyID) -> OrbitalElements? {
        guard let b = body(id), let p = body(primary) else { return nil }
        let mu = Scenario.gravitationalParameter(p, b.mass, config)
        return OrbitalElements(position: b.position - p.position, velocity: b.velocity - p.velocity, mu: mu)
    }
}
