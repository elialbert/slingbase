import Foundation
import SlingCore

/// A comet: a pure function of its number and the system it comes by, which say
/// when it comes and on what parabola. Only what has been skimmed off it is state (`CyclerState.comet`).
public struct Comet: Equatable, Sendable {
    public let number: Int
    /// When it is nearest the star, s.
    public let periapsisTime: Double
    /// How near that is.
    public let periapsisDistance: Double
    /// In what direction from the star.
    public let periapsisAngle: Double
    /// 1 with the planets, -1 against.
    public let direction: Double
    /// Worth of each unit of its dust.
    public let grade: Double
    /// It is in the system this many seconds either side of `periapsisTime`.
    public let span: Double
    private let starMass: Double

    public init(number n: Int, config: CyclerConfig, system: CyclerSystem) {
        var random = Mulberry32(seed: system.comets.seed &+ n &* 104_729)
        starMass = system.starMass
        number = n
        periapsisTime = config.cometFirst + Double(n) * config.cometEvery + (random.next() - 0.5) * 0.2 * config.cometEvery
        let q = system.comets.nearest + system.comets.spread * random.next()
        periapsisDistance = q
        periapsisAngle = 2 * Double.pi * random.next()
        direction = random.next() < 0.8 ? 1 : -1
        grade = 6 + (3 * random.next()).rounded(.down)
        // Barker's equation at the distance `lost`.
        let d = (system.lost / q - 1).squareRoot()
        span = (d + (d * d * d) / 3) / (2 * (starMass / (8 * q * q * q)).squareRoot())
    }

    /// The comet in the system at `time` seconds, if any.
    public static func present(at time: Double, config: CyclerConfig, system: CyclerSystem) -> Comet? {
        guard config.comets, config.cometEvery > 0 else { return nil }
        let n = Int(((time - config.cometFirst) / config.cometEvery + 0.5).rounded(.down))
        for k in [n, n - 1, n + 1] where k >= 0 {
            let comet = Comet(number: k, config: config, system: system)
            if comet.isPresent(at: time) { return comet }
        }
        return nil
    }

    public func isPresent(at time: Double) -> Bool { abs(time - periapsisTime) < span }

    /// Where its head is at `time` seconds (Barker's equation, solved in closed form).
    public func position(at time: Double) -> Vec2 {
        let q = periapsisDistance
        let b = 3 * (starMass / (8 * q * q * q)).squareRoot() * (time - periapsisTime)
        let z = cbrt(b + (b * b + 1).squareRoot()), d = z - 1 / z
        let x = q * (1 - d * d), y = 2 * q * d * direction
        let c = cos(periapsisAngle), s = sin(periapsisAngle)
        return Vec2(x * c - y * s, x * s + y * c)
    }

    /// Where mote `j` (0: the head) is and how fast it goes, at `time`.
    func mote(_ j: Int, at time: Double, dt: Double) -> (position: Vec2, velocity: Vec2) {
        let t = time - Double(j) * Cycler.cometLag
        let before = position(at: t - dt), now = position(at: t)
        return (now, Vec2((now.x - before.x) / dt, (now.y - before.y) / dt))
    }

    /// Ore in mote `j` of a comet nobody has touched.
    public static func fullOre(_ j: Int) -> Double { j == 0 ? Cycler.cometHeadOre : Cycler.cometMoteOre }
    static let untouched = (0..<Cycler.cometMotes).map(fullOre)
}
