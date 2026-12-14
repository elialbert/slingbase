import Foundation
import Testing
@testable import SlingCore

struct EventTests {
    /// G = 0 so the ship flies straight; dt = 1/8 so every position is exact.
    let straight = Config(gravitationalConstant: 0, dt: 0.125, closeEncounterFactor: 6)

    @Test func shipAimedAtPlanetCollidesAtTheRightStep() throws {
        let planet = Body.massive(id: Fixture.planet, position: .zero, mass: 1, radius: 1, pinned: true)
        var world = try World(config: straight, bodies: [planet, .ship(id: Fixture.ship, position: Vec2(-10, 0), velocity: Vec2(1, 0))])
        let events = try world.advance(steps: 200)
        // x = −10 + n/8 reaches −1 (distance = radius: contact) at n = 72.
        let collisions = events.filter { if case .collision = $0.kind { true } else { false } }
        #expect(collisions == [Event(step: 72, kind: .collision(body: Fixture.ship, with: Fixture.planet))])
        let ship = world.body(Fixture.ship)!
        #expect(ship.crash == Body.Crash(body: Fixture.planet, step: 72, offset: Vec2(-1, 0)))
        #expect(ship.position == Vec2(-1, 0))
        #expect(ship.velocity == .zero)
    }

    /// Radial free fall from rest under real gravity: the collision step
    /// matches the analytic fall time.
    @Test func freeFallCollisionMatchesAnalyticTime() throws {
        let config = Config.standard
        let m = 1000.0, r0 = 40.0, radius = 2.0
        let star = Body.massive(id: Fixture.star, position: .zero, mass: m, radius: radius, pinned: true)
        var world = try World(config: config, bodies: [star, .ship(id: Fixture.ship, position: Vec2(r0, 0))])
        let events = try world.advance(steps: 10_000)
        let collision = events.first { if case .collision = $0.kind { true } else { false } }
        guard let step = collision?.step else {
            Issue.record("no collision: \(events)")
            return
        }
        // t(r) = sqrt(r0³/2GM)·(sqrt(x(1−x)) + arccos(sqrt(x))), x = r/r0.
        let x = radius / r0
        let t = (r0 * r0 * r0 / (2 * m)).squareRoot() * ((x * (1 - x)).squareRoot() + acos(x.squareRoot()))
        // Within 2 steps: the analytic time to reach the surface and the
        // first step at or inside it differ by < 1 step, plus integration error.
        #expect(abs(Double(step) * config.dt - t) < 2 * config.dt, "step \(step), analytic \(t / config.dt) steps")
    }

    @Test func flybyReportsCloseEncounter() throws {
        let planet = Body.massive(id: Fixture.planet, position: .zero, mass: 1, radius: 0.5, pinned: true)
        var world = try World(config: straight, bodies: [planet, .ship(id: Fixture.ship, position: Vec2(-10, 2), velocity: Vec2(1, 0))])
        let events = try world.advance(steps: 200)
        // Zone radius 0.5 × 6 = 3. Distance sqrt(x² + 4) < 3 ⇔ |x| < √5 ≈ 2.236:
        // entered at x = −2.125 (step 63), closest at x = 0 (step 80, d = 2),
        // left at x = 2.25 (step 98).
        #expect(events == [
            Event(step: 63, kind: .encounterBegan(ship: Fixture.ship, body: Fixture.planet, distance: (2.125 * 2.125 + 4).squareRoot())),
            Event(step: 80, kind: .closestApproach(ship: Fixture.ship, body: Fixture.planet, distance: 2)),
            Event(step: 98, kind: .encounterEnded(ship: Fixture.ship, body: Fixture.planet)),
        ])
    }

    @Test func encounterOffWhenFactorIsZero() throws {
        var config = straight
        config.closeEncounterFactor = 0
        let planet = Body.massive(id: Fixture.planet, position: .zero, mass: 1, radius: 0.5, pinned: true)
        var world = try World(config: config, bodies: [planet, .ship(id: Fixture.ship, position: Vec2(-10, 2), velocity: Vec2(1, 0))])
        #expect(try world.advance(steps: 200).isEmpty)
    }

    @Test func crashedShipRidesAlongAndDropsImpulses() throws {
        let config = Config.standard
        let star = Fixture.pinnedStar()
        let p = Scenario.circularOrbit(around: star, radius: 50, config: config)
        let planet = Body.massive(id: Fixture.planet, position: p.position, velocity: p.velocity, mass: 5, radius: 2)
        // Ship starts inside the planet: crashes on the first step.
        let ship = Body.ship(id: Fixture.ship, position: p.position + Vec2(0.5, 0), velocity: p.velocity)
        var world = try World(config: config, bodies: [star, planet, ship])
        try world.schedule(Impulse(shipID: Fixture.ship, deltaV: Vec2(5, 0), atStep: 30))
        let events = try world.advance(steps: 1)
        #expect(events == [Event(step: 1, kind: .collision(body: Fixture.ship, with: Fixture.planet))])
        let crash = try #require(world.body(Fixture.ship)?.crash)
        // On the surface (radius 2), along the line of contact (+x); the ship
        // drifted one step first, so allow rounding in the normalisation.
        #expect(abs(crash.offset.length - 2) < 1e-12)
        #expect(abs(crash.offset.y) < 1e-6 && crash.offset.x > 0)

        #expect(throws: SimError.shipCrashed(Fixture.ship)) {
            try world.schedule(Impulse(shipID: Fixture.ship, deltaV: Vec2(1, 0), atStep: 40))
        }
        let later = try world.advance(to: 2000)
        #expect(later == [Event(step: 30, kind: .impulseDiscarded(Impulse(shipID: Fixture.ship, deltaV: Vec2(5, 0), atStep: 30)))])
        #expect(world.pos(Fixture.ship) == world.pos(Fixture.planet) + crash.offset)
        #expect(world.vel(Fixture.ship) == world.vel(Fixture.planet))
        // The planet really moved (~1/4 orbit), so riding along is not trivial.
        #expect((world.pos(Fixture.planet) - p.position).length > 10)
    }

    @Test func massiveCollisionIsReportedOnceAndBodiesKeepMoving() throws {
        let a = Body.massive(id: BodyID(1), position: Vec2(-5, 0), velocity: Vec2(1, 0), mass: 1, radius: 1)
        let b = Body.massive(id: BodyID(2), position: Vec2(5, 0), velocity: Vec2(-1, 0), mass: 1, radius: 1)
        var world = try World(config: straight, bodies: [a, b])
        let events = try world.advance(steps: 80)
        // Gap closes at 2/step·(1/8): touching (gap 2) at n = 32.
        #expect(events == [Event(step: 32, kind: .collision(body: BodyID(1), with: BodyID(2)))])
        #expect(world.pos(BodyID(1)) == Vec2(5, 0))  // passed through: report only
    }

    @Test func overlappingAtStartIsNotANewMassiveCollision() throws {
        let a = Body.massive(id: BodyID(1), position: .zero, mass: 1, radius: 1, pinned: true)
        let b = Body.massive(id: BodyID(2), position: Vec2(1, 0), mass: 1, radius: 1, pinned: true)
        var world = try World(config: straight, bodies: [a, b])
        #expect(try world.advance(steps: 5).isEmpty)
    }

    @Test func shipAtPlanetCentreStaysFinite() throws {
        // No softening, ship exactly at a massive body's centre: no NaN.
        let star = Fixture.pinnedStar()
        var world = try World(bodies: [star, .ship(id: Fixture.ship, position: .zero)])
        let events = try world.advance(steps: 3)
        #expect(events.first?.kind == .collision(body: Fixture.ship, with: Fixture.star))
        let ship = world.body(Fixture.ship)!
        #expect(ship.position.x.isFinite && ship.position.y.isFinite)
        #expect(ship.crash?.offset == Vec2(2, 0))
    }
}
