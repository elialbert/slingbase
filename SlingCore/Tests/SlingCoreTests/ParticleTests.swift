import Foundation
import Testing
@testable import SlingCore

/// `Body.Kind.particle`: massless passive bodies (an asteroid belt). They
/// feel gravity, exert none, take no impulses, never collide and report no
/// events, so dropping them changes nothing else, bit for bit.
struct ParticleTests {
    /// `Fixture.system` plus a ring of particles, some inside the planets' zone.
    static func systemWithParticles(count: Int = 40) throws -> World {
        var bodies = try Fixture.system().bodies
        let star = bodies[0]
        for k in 0..<count {
            let radius = 20 + Double(k) * 3.5          // 20 … 156: crosses both planets' orbits
            let o = Scenario.circularOrbit(around: star, radius: radius, angle: Double(k) * 2.399963)
            bodies.append(.particle(id: BodyID(1000 + k), position: o.position, velocity: o.velocity))
        }
        return try World(bodies: bodies)
    }

    let impulses = [
        Impulse(shipID: Fixture.ship, deltaV: Vec2(0.3, -0.1), atStep: 50),
        Impulse(shipID: Fixture.ship2, deltaV: Vec2(-0.2, 0.4), atStep: 400),
        Impulse(shipID: Fixture.ship, deltaV: Vec2(-1.5, 0.8), atStep: 900),
    ]

    @Test func particleIsMasslessAndPassive() throws {
        let p = Body.particle(id: BodyID(7), position: Vec2(3, 4), velocity: Vec2(1, 0))
        #expect(p.kind == .particle && p.isParticle && !p.isShip)
        #expect(p.mass == 0 && p.radius == 0 && !p.pinned && p.crash == nil)
        var world = try World(bodies: [Fixture.pinnedStar(), p])
        #expect(throws: SimError.notAShip(BodyID(7))) {
            try world.schedule(Impulse(shipID: BodyID(7), deltaV: Vec2(1, 0), atStep: 0))
        }
    }

    /// A circular particle orbit behaves exactly like a ship's: same force
    /// law, same integrator. Bounds as in `OrbitTests` (1200 steps/orbit).
    @Test func particleFollowsItsOrbit() throws {
        let star = Fixture.pinnedStar(mass: 1000)
        let radius = cbrt(1000 * pow(10 / (2 * Double.pi), 2))
        let o = Scenario.circularOrbit(around: star, radius: radius)
        let id = BodyID(50)
        var world = try World(bodies: [star, .particle(id: id, position: o.position, velocity: o.velocity),
                                       .ship(id: Fixture.ship, position: o.position, velocity: o.velocity)])
        let e0 = try #require(world.specificEnergy(of: id, relativeTo: Fixture.star))
        var maxDE = 0.0, maxDR = 0.0, swept = 0.0
        var last = o.position
        for _ in 0..<1200 {
            try world.advance(steps: 10)
            let e = try #require(world.specificEnergy(of: id, relativeTo: Fixture.star))
            maxDE = max(maxDE, abs((e - e0) / e0))
            maxDR = max(maxDR, abs(world.pos(id).length - radius) / radius)
            swept += abs(atan2(last.cross(world.pos(id)), last.dot(world.pos(id))))
            last = world.pos(id)
        }
        // Same bounds and reasons as OrbitTests.circularOrbitConservesEnergyAndAngularMomentum.
        #expect(maxDE < 1e-8)
        #expect(maxDR < pow(2 * Double.pi / 1200, 2))
        // 12 000 steps = 10 orbits: it really goes round.
        #expect(abs(swept - 20 * Double.pi) < 0.01)
        // And it moves exactly like a ship in the same place would.
        #expect(world.pos(id) == world.pos(Fixture.ship))
        #expect(world.vel(id) == world.vel(Fixture.ship))
    }

    /// Particles fly through planets: no crash, no event, no NaN, even
    /// through the centre (the force-distance floor).
    @Test func particlePassesThroughBodies() throws {
        let straight = Config(gravitationalConstant: 0, dt: 0.125, closeEncounterFactor: 6)
        let planet = Body.massive(id: Fixture.planet, position: .zero, mass: 1, radius: 1, pinned: true)
        let id = BodyID(60)
        var world = try World(config: straight, bodies: [
            planet, .particle(id: id, position: Vec2(-10, 0), velocity: Vec2(1, 0)),
            .particle(id: BodyID(61), position: Vec2(0.5, 0)),   // created inside the planet
        ])
        let events = try world.advance(steps: 160)
        #expect(events.isEmpty)
        #expect(world.pos(id) == Vec2(10, 0))
        #expect(world.body(id)?.crash == nil && world.body(BodyID(61))?.crash == nil)

        // Real gravity, aimed through the centre of a pinned star.
        let star = Fixture.pinnedStar(mass: 1000)
        var fall = try World(bodies: [star, .particle(id: id, position: Vec2(40, 0))])
        #expect(try fall.advance(steps: 5000).isEmpty)
        let p = try #require(fall.body(id))
        #expect(p.position.x.isFinite && p.position.y.isFinite && p.crash == nil)
    }

    /// The heart of it: with or without particles, everything else (bodies,
    /// events, inputs) is bit-identical, through impulses, encounters and
    /// a ship crash.
    @Test func particlesChangeNothingElse() throws {
        var with = try Self.systemWithParticles()
        var without = try Fixture.system()
        for i in impulses { try with.schedule(i); try without.schedule(i) }
        let eventsWith = try with.advance(to: 6000)
        let eventsWithout = try without.advance(to: 6000)
        #expect(eventsWith == eventsWithout)
        #expect(!eventsWith.isEmpty)   // the fixture has encounters to compare
        #expect(with.bodies.filter { !$0.isParticle } == without.bodies)
        #expect(with.withoutParticles() == without)
    }

    /// Dropping particles mid-run (mid-encounter, with inputs pending) and
    /// running on gives exactly the full run minus its particles.
    @Test func withoutParticlesMidRunIsExact() throws {
        var full = try Self.systemWithParticles()
        for i in impulses { try full.schedule(i) }
        try full.advance(to: 600)
        var stripped = full.withoutParticles()
        #expect(stripped.pendingInputs == Array(impulses[2...]))   // 50 and 400 applied
        #expect(!stripped.bodies.contains { $0.isParticle })
        let rest = try stripped.advance(to: 6000)
        #expect(rest == (try full.advance(to: 6000)))
        #expect(stripped == full.withoutParticles())
        // No particles: the same value back.
        #expect(stripped.withoutParticles() == stripped)
    }

    /// A preview run on the particle-free copy predicts the ship exactly as
    /// one on the full world does.
    @Test func predictionWithoutParticlesMatches() throws {
        let world = try Self.systemWithParticles()
        let impulse = Impulse(shipID: Fixture.ship, deltaV: Vec2(0.4, 0.2), atStep: 0)
        let a = try World.predict(from: world, extraInputs: [impulse], steps: 4000, sampleEvery: 3,
                                  tracking: [Fixture.ship, Fixture.moon])
        let b = try World.predict(from: world.withoutParticles(), extraInputs: [impulse], steps: 4000,
                                  sampleEvery: 3, tracking: [Fixture.ship, Fixture.moon])
        #expect(a.tracks == b.tracks)
        #expect(a.events == b.events)
        #expect(a.sampleSteps == b.sampleSteps)
    }

    /// Keeping one particle (0010: its own future path): it runs exactly as
    /// in the full world, with the other particles gone.
    @Test func keepingOneParticleIsExact() throws {
        let world = try Self.systemWithParticles()
        let keep = BodyID(1007)
        let one = world.withoutParticles(except: [keep])
        #expect(one.bodies.filter(\.isParticle).map(\.id) == [keep])
        #expect(one.withoutParticles(except: [keep]) == one)
        let a = try World.predict(from: world, steps: 3000, sampleEvery: 5, tracking: [keep])
        let b = try World.predict(from: one, steps: 3000, sampleEvery: 5, tracking: [keep])
        #expect(a.tracks == b.tracks)
    }

    /// Particles survive snapshot + replay exactly (rewind and undo).
    @Test func particlesReplayBitIdentically() throws {
        var world = try Self.systemWithParticles()
        try world.schedule(impulses[0])
        try world.advance(to: 300)
        let snapshot = world
        let rest = Array(impulses[1...])
        for i in rest { try world.schedule(i) }
        try world.advance(to: 5000)
        let replayed = try World.replay(from: snapshot, inputs: rest, to: 5000)
        #expect(replayed == world)
        // The particles really moved.
        #expect(zip(snapshot.bodies, world.bodies).allSatisfy { $0.isParticle ? $0.position != $1.position : true })
    }
}
