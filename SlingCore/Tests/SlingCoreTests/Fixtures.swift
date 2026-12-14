@testable import SlingCore

/// Shared scenarios for the engine tests. All use `Config.standard` unless noted.
enum Fixture {
    static let star = BodyID(1)
    static let planet = BodyID(2)
    static let moon = BodyID(3)
    static let ship = BodyID(10)
    static let ship2 = BodyID(11)

    /// A small "solar system": free (unpinned) star, two planets, a moon and
    /// two ships, all interacting. Used for determinism tests, where chaos
    /// would amplify any non-determinism.
    static func system(config: Config = .standard, withShips: Bool = true) throws -> World {
        let s = Body.massive(id: star, position: .zero, mass: 1000, radius: 4)
        let p = Scenario.circularOrbit(around: s, radius: 60, satelliteMass: 10, config: config)
        let planetBody = Body.massive(id: planet, position: p.position, velocity: p.velocity, mass: 10, radius: 1.5)
        let m = Scenario.circularOrbit(around: planetBody, radius: 5, angle: 1, satelliteMass: 0.1, config: config)
        let moonBody = Body.massive(id: moon, position: m.position, velocity: m.velocity, mass: 0.1, radius: 0.3)
        let q = Scenario.circularOrbit(around: s, radius: 110, angle: 2.5, direction: .counterclockwise,
                                       satelliteMass: 20, config: config)
        let outer = Body.massive(id: BodyID(4), position: q.position, velocity: q.velocity, mass: 20, radius: 2)
        var bodies = [s, planetBody, moonBody, outer]
        if withShips {
            let a = Scenario.circularOrbit(around: planetBody, radius: 9, angle: 0.3, config: config)
            let b = Scenario.circularOrbit(around: s, radius: 35, angle: -1, config: config)
            bodies.append(.ship(id: ship, position: a.position, velocity: a.velocity, radius: 0.1))
            bodies.append(.ship(id: ship2, position: b.position, velocity: b.velocity, radius: 0.1))
        }
        return try World(config: config, bodies: bodies)
    }

    /// A pinned star of mass `mass` at the origin, radius 2.
    static func pinnedStar(mass: Double = 1000) -> Body {
        .massive(id: star, position: .zero, mass: mass, radius: 2, pinned: true)
    }
}

extension World {
    func pos(_ id: BodyID) -> Vec2 { body(id)!.position }
    func vel(_ id: BodyID) -> Vec2 { body(id)!.velocity }
}
