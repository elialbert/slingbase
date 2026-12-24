import Foundation

/// Helpers for building orbits. They run at setup time, outside the step, so
/// they may use libm trigonometry.
public enum Scenario {
    public enum Direction: Sendable {
        case counterclockwise, clockwise
    }

    /// Position and velocity for a body of mass `satelliteMass` (0 for a ship)
    /// in a circular orbit of radius `radius` around `primary`, at polar
    /// angle `angle` (radians, from +x). The speed accounts for softening, so
    /// the orbit is circular in this engine; the primary's velocity is added.
    /// The primary is not given any recoil. For a pinned primary the
    /// satellite's mass is ignored (see `gravitationalParameter`).
    public static func circularOrbit(
        around primary: Body, radius: Double, angle: Double = 0,
        direction: Direction = .counterclockwise, satelliteMass: Double = 0,
        config: Config = .standard
    ) -> (position: Vec2, velocity: Vec2) {
        let mu = gravitationalParameter(primary, satelliteMass, config)
        let eps2 = config.softening * config.softening
        let d2 = radius * radius + eps2
        let speed = (mu * radius * radius / (d2 * d2.squareRoot())).squareRoot()
        let radial = Vec2(cos(angle), sin(angle))
        let tangent = direction == .counterclockwise ? Vec2(-radial.y, radial.x) : Vec2(radial.y, -radial.x)
        return (primary.position + radial * radius, primary.velocity + tangent * speed)
    }

    /// Position and velocity at periapsis of a Kepler ellipse (unsoftened)
    /// with semi-major axis `a` and eccentricity `e` (0 ≤ e < 1) around
    /// `primary`, periapsis at polar angle `angle`.
    public static func ellipticalOrbitAtPeriapsis(
        around primary: Body, semiMajorAxis a: Double, eccentricity e: Double, angle: Double = 0,
        direction: Direction = .counterclockwise, satelliteMass: Double = 0,
        config: Config = .standard
    ) -> (position: Vec2, velocity: Vec2) {
        let mu = gravitationalParameter(primary, satelliteMass, config)
        let rp = a * (1 - e)
        let speed = (mu * (1 + e) / rp).squareRoot()
        let radial = Vec2(cos(angle), sin(angle))
        let tangent = direction == .counterclockwise ? Vec2(-radial.y, radial.x) : Vec2(radial.y, -radial.x)
        return (primary.position + radial * rp, primary.velocity + tangent * speed)
    }

    /// Angular speed (radians per game second, counterclockwise) of a circular
    /// orbit of `radius` around `primary`, `√(GM/r³)`: the `Rail.angularSpeed`
    /// of a body that moves as gravity would move it. Unsoftened, and the
    /// satellite's own mass is ignored.
    public static func circularAngularSpeed(around primary: Body, radius: Double, config: Config = .standard) -> Double {
        ((config.gravitationalConstant * primary.mass) / (radius * radius * radius)).squareRoot()
    }

    /// Escape speed (unsoftened) from `primary` at distance `radius`.
    public static func escapeSpeed(from primary: Body, radius: Double, config: Config = .standard) -> Double {
        (2 * config.gravitationalConstant * primary.mass / radius).squareRoot()
    }

    /// Kepler period of an orbit with semi-major axis `a` around `primary`.
    public static func period(around primary: Body, semiMajorAxis a: Double, satelliteMass: Double = 0,
                              config: Config = .standard) -> Double {
        2 * Double.pi * (a * a * a / gravitationalParameter(primary, satelliteMass, config)).squareRoot()
    }

    /// μ for the relative orbit. A free primary recoils, so the two-body
    /// problem uses G·(M + m). A pinned or railed primary has no recoil, so the
    /// satellite only feels G·M and its own mass doesn't enter.
    static func gravitationalParameter(_ primary: Body, _ satelliteMass: Double, _ config: Config) -> Double {
        config.gravitationalConstant * (primary.pinned || primary.rail != nil ? primary.mass : primary.mass + satelliteMass)
    }
}
