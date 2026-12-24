import Foundation
@testable import SlingCore

/// The star and railed planets of cycler, from the numbers the web wrote
/// (`fixtures/cycler/golden.json`, shared by both sides).
struct CyclerFixture: Decodable {
    struct Constants: Decodable {
        struct Star: Decodable { let mass, radius: Double }
        struct Planet: Decodable { let id: Int; let r, mass, radius, phase: Double }
        let star: Star
        let planets: [Planet]
    }
    struct Setup: Decodable {
        struct Placed: Decodable { let id: Int; let x, y, vx, vy, w: Double }
        let planetsAtStep0: [Placed]
    }
    let constants: Constants
    let setup: Setup

    static func load() throws -> CyclerFixture {
        // <repo>/SlingCore/Tests/SlingCoreTests/<this file>
        var root = URL(filePath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: root.appending(path: "fixtures/cycler/golden.json")))
    }

    static let star = BodyID(1), tide = BodyID(2), dune = BodyID(3), atlas = BodyID(4)
    /// As the web's `toyConfig()`: no encounter events.
    static let config = Config(closeEncounterFactor: 0)

    /// The pinned star, then the planets: on rails, or (for comparison)
    /// integrated from the same place at the same velocity.
    func bodies(onRails: Bool = true) -> [Body] {
        let star = Body.massive(id: Self.star, position: .zero, mass: constants.star.mass, radius: constants.star.radius, pinned: true)
        return [star] + constants.planets.map { p in
            let rail = Rail(host: star.id, radius: p.r,
                            angularSpeed: Scenario.circularAngularSpeed(around: star, radius: p.r), phase: p.phase)
            if onRails { return .massive(id: BodyID(p.id), mass: p.mass, radius: p.radius, rail: rail) }
            let s = rail.state(atStep: 0, dt: Self.config.dt)
            return .massive(id: BodyID(p.id), position: s.position, velocity: s.velocity, mass: p.mass, radius: p.radius)
        }
    }

    /// `count` ships (ids from 100) on circular orbits spread between the planets.
    static func ships(_ count: Int) -> [Body] {
        let star = Body.massive(id: star, position: .zero, mass: 270_000, radius: 16, pinned: true)
        return (0..<count).map { k in
            let o = Scenario.circularOrbit(around: star, radius: 90 + 22 * Double(k), angle: 1.7 * Double(k), config: config)
            return .ship(id: BodyID(100 + k), position: o.position, velocity: o.velocity, radius: 0.5)
        }
    }

    static func world(ships n: Int = 0, onRails: Bool = true, config: Config = config) throws -> World {
        try World(config: config, bodies: load().bodies(onRails: onRails) + ships(n))
    }
}
