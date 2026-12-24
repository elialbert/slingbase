import Foundation
import Testing
@testable import SlingCore

/// Massive bodies on closed-form circular rails (ticket 0017).
struct RailTests {
    typealias Cycler = CyclerFixture
    static let dt = Config.standard.dt

    // MARK: Where a railed body is

    @Test func railedPlanetsAreWhereTheClosedFormSays() throws {
        var world = try Cycler.world(ships: 1)
        for step in [0, 1, 7200, 1_000_000] {
            // Stepping all the way to 1e6 takes long in a debug build: the
            // last leg starts from a world created shortly before it.
            if step == 1_000_000 { world = try World(config: Cycler.config, bodies: world.bodies.filter { !$0.isShip }, step: step - 500) }
            try world.advance(to: step)
            for id in [Cycler.tide, Cycler.dune, Cycler.atlas] {
                let body = try #require(world.body(id)), rail = try #require(body.rail)
                let s = rail.state(atStep: step, dt: Self.dt)
                #expect(body.position == s.position && body.velocity == s.velocity, "\(id) at \(step)")
                // And the function is the ticket's formula. Its libm calls may
                // round differently here (see `Rail.state`), so to 1e-15 of r
                // and r·w, a few units in the last place.
                let th = rail.phase + rail.angularSpeed * (Double(step) * Self.dt), rw = rail.radius * rail.angularSpeed
                let p = Vec2(rail.radius * cos(th), rail.radius * sin(th)), v = Vec2(-rw * sin(th), rw * cos(th))
                #expect((s.position - p).length <= 1e-15 * rail.radius)
                #expect((s.velocity - v).length <= 1e-15 * rw)
            }
        }
    }

    @Test func matchesTheWebsPlanetsAtStepZero() throws {
        let fixture = try Cycler.load()
        let world = try World(config: Cycler.config, bodies: fixture.bodies())
        #expect(fixture.setup.planetsAtStep0.count == 3)
        for want in fixture.setup.planetsAtStep0 {
            let body = try #require(world.body(BodyID(want.id))), rail = try #require(body.rail)
            // Only multiplication, division and square root, which IEEE 754
            // rounds the same everywhere: exact.
            #expect(rail.angularSpeed == want.w)
            // One sine and one cosine, each within an ulp or so of the true
            // value in both libraries (2.2e-16 relative to 1), then one
            // product: 1e-15 of the radius and of the speed covers both.
            #expect((body.position - Vec2(want.x, want.y)).length <= 1e-15 * rail.radius)
            #expect((body.velocity - Vec2(want.vx, want.vy)).length <= 1e-15 * rail.radius * rail.angularSpeed)
        }
    }

    @Test func aBodyMayRideRoundARailedHost() throws {
        let star = Body.massive(id: BodyID(1), position: Vec2(7, -3), mass: 1000, radius: 2, pinned: true)
        let planet = Rail(host: star.id, radius: 60, angularSpeed: 0.07, phase: 1)
        let moon = Rail(host: BodyID(2), radius: 5, angularSpeed: -0.9, phase: 2)
        var world = try World(bodies: [
            .massive(id: BodyID(3), mass: 0.1, radius: 0.3, rail: moon), star,
            .massive(id: BodyID(2), mass: 10, radius: 1.5, rail: planet),
        ])
        for step in [0, 1, 1500] {
            try world.advance(to: step)
            let p = planet.state(atStep: step, dt: Self.dt, hostPosition: star.position)
            let m = moon.state(atStep: step, dt: Self.dt, hostPosition: p.position, hostVelocity: p.velocity)
            #expect(world.pos(BodyID(2)) == p.position && world.vel(BodyID(2)) == p.velocity)
            #expect(world.pos(BodyID(3)) == m.position && world.vel(BodyID(3)) == m.velocity)
        }
    }

    // MARK: What it does to others

    /// The bounds and the orbit of `OrbitTests.circularOrbitConserves…` (1200
    /// steps an orbit), with a planet on a rail that is too light to pull.
    @Test func shipRoundARailedPlanetsStarKeepsTheDriftBounds() throws {
        let star = Fixture.pinnedStar(mass: 1000)
        let radius = cbrt(1000 * pow(10 / (2 * Double.pi), 2))
        let o = Scenario.circularOrbit(around: star, radius: radius)
        let rail = Rail(host: star.id, radius: 60, angularSpeed: Scenario.circularAngularSpeed(around: star, radius: 60))
        var world = try World(bodies: [
            star, .massive(id: Fixture.planet, mass: 0, radius: 1, rail: rail),
            .ship(id: Fixture.ship, position: o.position, velocity: o.velocity),
        ])
        let e0 = world.specificEnergy(of: Fixture.ship, relativeTo: star.id)!
        let l0 = world.specificAngularMomentum(of: Fixture.ship, relativeTo: star.id)!
        var maxDE = 0.0, maxDL = 0.0
        for _ in 0..<720 {  // 60 s
            try world.advance(steps: 10)
            maxDE = max(maxDE, abs((world.specificEnergy(of: Fixture.ship, relativeTo: star.id)! - e0) / e0))
            maxDL = max(maxDL, abs((world.specificAngularMomentum(of: Fixture.ship, relativeTo: star.id)! - l0) / l0))
        }
        #expect(maxDE < 1e-8)
        #expect(maxDL < 1e-10)
    }

    /// With a planet that does pull, energy about the star isn't conserved,
    /// but the Jacobi integral is: seen turning with a planet on a circle, the
    /// pull of star and planet doesn't change with time. It holds only if the
    /// planet attracts, from the right place at the right moment.
    @Test func jacobiIntegralHoldsWithAHeavyRailedPlanet() throws {
        let fixture = try Cycler.load()
        let atlas = try #require(fixture.bodies().first { $0.id == Cycler.atlas })
        let w = try #require(atlas.rail).angularSpeed
        let star = fixture.bodies()[0]
        let o = Scenario.circularOrbit(around: star, radius: 250, angle: 1.9, config: Cycler.config)
        var world = try World(config: Cycler.config, bodies: [star, atlas, .ship(id: Fixture.ship, position: o.position, velocity: o.velocity)])
        func energy(_ x: World) -> Double { x.specificEnergy(of: Fixture.ship, relativeTo: star.id)! }
        func jacobi(_ x: World) -> Double {
            energy(x) - atlas.mass / (x.pos(Fixture.ship) - x.pos(atlas.id)).length
                - w * x.pos(Fixture.ship).cross(x.vel(Fixture.ship))
        }
        let e0 = energy(world), j0 = jacobi(world)
        var maxDE = 0.0, maxDJ = 0.0
        for _ in 0..<720 {  // 60 s
            try world.advance(steps: 10)
            maxDE = max(maxDE, abs((energy(world) - e0) / e0))
            maxDJ = max(maxDJ, abs((jacobi(world) - j0) / j0))
        }
        print("railed Atlas, 60 s: max |ΔJ/J| \(maxDJ), |ΔE/E| about the star \(maxDE)")
        // Atlas soon makes the orbit eccentric, where leapfrog's energy error
        // is O((ω·dt)²), not the O((ω·dt)⁴) of a circular orbit (see
        // `OrbitTests`): (0.131/120)² ≈ 1.2e-6 (measured 3.6e-7).
        let omegaDt = Scenario.circularAngularSpeed(around: star, radius: 250) * Self.dt
        #expect(maxDJ < omegaDt * omegaDt)
        // Sanity: the planet pulls, so the energy about the star does change.
        #expect(maxDE > 1e-3)
    }

    @Test func aShipCrashesIntoAMovingRailedPlanetAndRidesAlong() throws {
        // Fast enough to cross the whole planet within one step.
        let fixture = try Cycler.load()
        let rail = try #require(fixture.bodies().first { $0.id == Cycler.dune }?.rail)
        let next = rail.state(atStep: 1, dt: Self.dt).position
        let world0 = try World(config: Cycler.config, bodies: fixture.bodies() + [
            .ship(id: Fixture.ship, position: next + Vec2(10, 0), velocity: Vec2(-20 / Self.dt, 0), radius: 0.5),
        ])
        var world = world0
        let events = try world.advance(steps: 1)
        #expect(events == [Event(step: 1, kind: .collision(body: Fixture.ship, with: Cycler.dune))])
        try world.advance(steps: 600)
        let ship = try #require(world.body(Fixture.ship)), crash = try #require(ship.crash)
        #expect(ship.position == world.pos(Cycler.dune) + crash.offset)
        #expect(ship.velocity == world.vel(Cycler.dune))
    }

    /// Pairs that rails keep apart aren't checked for contact; every pair that
    /// can meet still is, and is reported once each time it starts to touch.
    @Test func railedBodiesThatCanMeetStillReportContact() throws {
        let star = Fixture.pinnedStar()
        func planet(_ id: Int, r: Double, w: Double, phase: Double = 0) -> Body {
            .massive(id: BodyID(id), mass: 1, radius: 1, rail: Rail(host: star.id, radius: r, angularSpeed: w, phase: phase))
        }
        // 2 and 3 pass within 1.5 (radii 1 + 1) each time their angles agree:
        // from half a turn apart at a relative 2π/10 per second, at 5 and 15 s.
        // 4 is out of everyone's reach.
        let w = 2 * Double.pi / 10
        var world = try World(bodies: [star, planet(2, r: 50, w: w), planet(3, r: 51.5, w: 0, phase: .pi), planet(4, r: 80, w: -w)])
        #expect(world.contactPairs.count == 1)
        let events = try world.advance(steps: 2400)
        #expect(events.map(\.kind) == Array(repeating: .collision(body: BodyID(2), with: BodyID(3)), count: 2))
        // Touching starts up to acos(…) ≈ 0.026 rad early: 5 steps.
        for (event, meet) in zip(events, [600, 1800]) { #expect(meet - 6...meet ~= event.step) }

        // Without rails, every pair is checked.
        #expect(try Fixture.system().contactPairs.count == 6)
    }

    // MARK: Determinism

    @Test func replayWithRailsIsBitIdentical() throws {
        let inputs = [
            Impulse(shipID: BodyID(100), deltaV: Vec2(4, -1), atStep: 50),
            Impulse(shipID: BodyID(103), deltaV: Vec2(-6, 3), atStep: 690, thrust: .finite(acceleration: 60)),
            Impulse(shipID: BodyID(100), deltaV: Vec2(-2, 5), atStep: 2000, thrust: .finite(acceleration: 8)),
        ]
        func run() throws -> (snapshot: World, end: World) {
            var w = try Cycler.world(ships: 5)
            for i in inputs { try w.schedule(i) }
            try w.advance(to: 700)  // mid-burn
            let snapshot = w
            try w.advance(to: 5000)
            return (snapshot, w)
        }
        let a = try run(), b = try run()
        #expect(a.snapshot.activeBurns.count == 1)
        #expect(a.end == b.end)
        #expect(try World.replay(from: a.snapshot, inputs: [], to: 5000) == a.end)
        #expect(try World.predict(from: a.snapshot, steps: 4300, sampleEvery: 100, tracking: [BodyID(100)]).finalState == a.end)
    }

    @Test func aWorldCreatedAtAStepEqualsOneThatGotThere() throws {
        var world = try Cycler.world()
        try world.advance(to: 900)
        let fresh = try World(config: Cycler.config, bodies: Cycler.load().bodies(), step: 900)
        #expect(fresh.bodies == world.bodies)
    }

    // MARK: Bad rails

    @Test func badRailsAreRefused() throws {
        let star = Fixture.pinnedStar()
        func make(_ rail: Rail, id: Int = 5, others: [Body] = []) throws {
            _ = try World(bodies: [star, .massive(id: BodyID(id), mass: 1, radius: 1, rail: rail)] + others)
        }
        let id = BodyID(5), good = Rail(host: star.id, radius: 50, angularSpeed: 0.1)
        try make(good)
        let bad: [Rail] = [
            Rail(host: star.id, radius: 0, angularSpeed: 0.1),
            Rail(host: star.id, radius: .infinity, angularSpeed: 0.1),
            Rail(host: star.id, radius: 50, angularSpeed: .nan),
            Rail(host: star.id, radius: 50, angularSpeed: 400),  // more than half a turn per step
            Rail(host: star.id, radius: 50, angularSpeed: 0.1, phase: .infinity),
            Rail(host: BodyID(99), radius: 50, angularSpeed: 0.1),  // nobody
            Rail(host: id, radius: 50, angularSpeed: 0.1),  // itself
        ]
        for rail in bad { #expect(throws: SimError.invalidRail(id)) { try make(rail) } }
        let six = Rail(host: BodyID(6), radius: 50, angularSpeed: 0.1)
        let hosts: [Body] = [
            .massive(id: BodyID(6), mass: 1, radius: 1, rail: good),  // railed, but a higher id
            .massive(id: BodyID(6), position: Vec2(200, 0), mass: 1, radius: 1),  // free
            .ship(id: BodyID(6), position: Vec2(200, 0)),
        ]
        for host in hosts { #expect(throws: SimError.invalidRail(id)) { try make(six, others: [host]) } }
        // A pinned host never moves, so its id doesn't matter.
        try make(six, others: [.massive(id: BodyID(6), position: Vec2(200, 0), mass: 1, radius: 1, pinned: true)])
    }
}
