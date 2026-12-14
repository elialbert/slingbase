/// Simulation configuration. All engine tuning constants live here.
///
/// Units are game units (tuned for play, not astronomy): one game second of
/// simulated time is `stepsPerSecond` fixed steps.
public struct Config: Equatable, Sendable {
    /// Gravitational constant. Scales every attraction; with `G = 1` a body's
    /// mass is directly its gravitational parameter (GM).
    public var gravitationalConstant: Double

    /// Fixed timestep in game seconds. Integration accuracy depends on how many
    /// steps an orbit takes, not on `dt` alone: the drift bounds pinned by the
    /// engine tests assume the tightest orbit in a scenario takes at least
    /// ~1200 steps (10 game seconds at the default `dt`) and that eccentric
    /// orbits (e ≤ 0.6) take at least ~3600.
    public var dt: Double

    /// Plummer softening length. Gravity at distance `r` is computed as if
    /// at `sqrt(r² + ε²)`, which caps the force of a near-miss. Zero (the
    /// default) is exact Newtonian gravity. Changing it changes orbits slightly.
    public var softening: Double

    /// Close-encounter zone, as a multiple of a massive body's radius. A ship
    /// whose distance to a massive body's centre falls below
    /// `radius * closeEncounterFactor` is in a close encounter with it. Zero
    /// turns encounter events off.
    public var closeEncounterFactor: Double

    /// Floor on the distance used in the force law, so a near-zero separation
    /// (a radius-0 body passing through another's centre) can't produce an
    /// infinite or NaN acceleration. Far below any collision radius, so it
    /// never changes normal play.
    public var minimumForceDistance: Double

    public init(
        gravitationalConstant: Double = 1,
        dt: Double = 1.0 / 120.0,
        softening: Double = 0,
        closeEncounterFactor: Double = 4,
        minimumForceDistance: Double = 1e-6
    ) {
        self.gravitationalConstant = gravitationalConstant
        self.dt = dt
        self.softening = softening
        self.closeEncounterFactor = closeEncounterFactor
        self.minimumForceDistance = minimumForceDistance
    }

    /// The configuration the app uses: G = 1, 120 steps per game second,
    /// no softening, encounter zone of 4 radii.
    public static let standard = Config()

    /// Simulated steps per game second at this `dt`.
    public var stepsPerSecond: Double { 1 / dt }

    func validate() throws(SimError) {
        guard dt.isFinite, dt > 0 else { throw .invalidConfig("dt must be finite and > 0") }
        guard gravitationalConstant.isFinite, gravitationalConstant >= 0 else {
            throw .invalidConfig("gravitationalConstant must be finite and ≥ 0")
        }
        guard softening.isFinite, softening >= 0 else { throw .invalidConfig("softening must be finite and ≥ 0") }
        guard closeEncounterFactor.isFinite, closeEncounterFactor >= 0 else {
            throw .invalidConfig("closeEncounterFactor must be finite and ≥ 0")
        }
        guard minimumForceDistance.isFinite, minimumForceDistance > 0 else {
            throw .invalidConfig("minimumForceDistance must be finite and > 0")
        }
    }
}
