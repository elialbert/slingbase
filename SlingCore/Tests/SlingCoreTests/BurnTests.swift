import Testing
@testable import SlingCore

/// Finite constant-acceleration burns (ticket 0013).
struct BurnTests {
    static let dt = 1.0 / 120
    static let accel = 8.0
    static let thrust = Impulse.Thrust.finite(acceleration: accel)

    /// A lone ship at rest with no gravity: velocity only changes by thrust.
    static func emptySpace(dt: Double = dt) throws -> World {
        try World(config: Config(gravitationalConstant: 0, dt: dt), bodies: [.ship(id: Fixture.ship, position: .zero)])
    }

    /// A ship on a circular orbit of radius 10 around a pinned star of mass
    /// 1000 (speed 10, period ≈ 6.3 s, 754 steps at the standard dt).
    static func orbit() throws -> World {
        let star = Fixture.pinnedStar(mass: 1000)
        let o = Scenario.circularOrbit(around: star, radius: 10)
        return try World(bodies: [star, .ship(id: Fixture.ship, position: o.position, velocity: o.velocity, radius: 0.1)])
    }

    // MARK: Delivery

    @Test(arguments: [Vec2(3, 4), Vec2(-0.001, 0.0002), Vec2(17.3, -9.1), Vec2(0, 24), Vec2(1e-9, 0)])
    func deliveredDeltaVEqualsRequested(deltaV: Vec2) throws {
        var world = try Self.emptySpace()
        let burn = Impulse(shipID: Fixture.ship, deltaV: deltaV, atStep: 10, thrust: Self.thrust)
        try world.schedule(burn)
        try world.advance(to: burn.endStep(dt: Self.dt) + 5)
        let got = world.vel(Fixture.ship)
        // Each step adds the same direction · a·dt (halved exactly), so the
        // only error is rounding in ~n additions: ≪ 1e-9 relative.
        #expect((got - deltaV).length <= 1e-9 * deltaV.length)
        #expect(world.activeBurns.isEmpty)
    }

    @Test func accelerationNeverExceedsTheCapAndDurationIsDeltaVOverCap() throws {
        for dv in [5.0, 5.01, 0.03, 23.999] {
            var world = try Self.emptySpace()
            let deltaV = Vec2(dv * 0.6, -dv * 0.8)
            let burn = Impulse(shipID: Fixture.ship, deltaV: deltaV, atStep: 3, thrust: Self.thrust)
            try world.schedule(burn)
            try world.advance(to: 3)
            var thrusting: [Int] = []
            var previous = world.vel(Fixture.ship)
            for _ in 0..<2000 {
                let at = world.step
                try world.advance(steps: 1)
                let change = (world.vel(Fixture.ship) - previous).length
                previous = world.vel(Fixture.ship)
                // A step never adds more than a·dt (1e-12 relative: rounding
                // of the subtraction that measures it).
                #expect(change <= Self.accel * Self.dt * (1 + 1e-12))
                if change > 0 { thrusting.append(at) }
            }
            // Duration: Δv / a, rounded up to whole steps, starting at the burn's step.
            let expected = Int((dv / (Self.accel * Self.dt)).rounded(.up))
            #expect(burn.burnSteps(dt: Self.dt) == expected)
            #expect(thrusting == Array(3..<(3 + expected)))
        }
        // 5 / (8/120) = 75 exactly: no extra sliver step.
        #expect(Impulse(shipID: Fixture.ship, deltaV: Vec2(5, 0), atStep: 0, thrust: Self.thrust)
            .burnSteps(dt: Self.dt) == 75)
    }

    @Test func burnIsActiveExactlyOverItsSteps() throws {
        var world = try Self.emptySpace()
        let burn = Impulse(shipID: Fixture.ship, deltaV: Vec2(1, 0), atStep: 4, thrust: Self.thrust)
        try world.schedule(burn)
        let end = burn.endStep(dt: Self.dt)
        try world.advance(to: 4)
        #expect(world.activeBurn(for: Fixture.ship) == nil)  // starts with the next step
        try world.advance(steps: 1)
        #expect(world.activeBurn(for: Fixture.ship)?.endStep == end)
        #expect(world.activeBurn(for: Fixture.ship)?.direction == Vec2(1, 0))
        try world.advance(to: end - 1)
        #expect(world.activeBurn(for: Fixture.ship) != nil)
        try world.advance(steps: 1)
        #expect(world.activeBurn(for: Fixture.ship) == nil)
    }

    @Test func constantThrustFollowsExactKinematicsWithoutGravity() throws {
        // Splitting each step's thrust over the two half kicks is velocity
        // Verlet for a constant force, which is exact: x = ½·a·t² at whole steps.
        let dt = 0.125
        var world = try Self.emptySpace(dt: dt)
        let burn = Impulse(shipID: Fixture.ship, deltaV: Vec2(10, 0), atStep: 0, thrust: .finite(acceleration: 2))
        try world.schedule(burn)
        try world.advance(to: 40)  // full steps only: 10 / (2 · 0.125) = 40
        let t = 40 * dt
        #expect(world.pos(Fixture.ship) == Vec2(0.5 * 2 * t * t, 0))
        #expect(world.vel(Fixture.ship) == Vec2(10, 0))
    }

    // MARK: Replay

    @Test func replayFromASnapshotMidBurnIsBitExact() throws {
        let initial = try Fixture.system()
        let burn = Impulse(shipID: Fixture.ship, deltaV: Vec2(-2, 3), atStep: 100, thrust: .finite(acceleration: 1))
        let end = burn.endStep(dt: initial.config.dt)
        #expect(end - 100 > 400)

        var reference = initial
        try reference.schedule(burn)
        try reference.advance(to: 300)
        let snapshot = reference  // mid-burn
        #expect(snapshot.activeBurn(for: Fixture.ship) != nil)
        try reference.advance(to: end + 500)

        // Rewind: from the mid-burn snapshot, the same future.
        var fromSnapshot = snapshot
        try fromSnapshot.advance(to: end + 500)
        #expect(fromSnapshot == reference)

        // Replay from the start reproduces the mid-burn state and the end.
        #expect(try World.replay(from: initial, inputs: [burn], to: 300) == snapshot)
        #expect(try World.replay(from: initial, inputs: [burn], to: end + 500) == reference)

        // Undo mid-burn: replaying without it is the run that never burned.
        var never = initial
        try never.advance(to: end + 500)
        #expect(try World.replay(from: initial, inputs: [], to: end + 500) == never)
        #expect(never != reference)
    }

    @Test func predictionWithoutParticlesKeepsTheActiveBurn() throws {
        // The orbit plus two particles, one ordered before the ship and one
        // after, so dropping them re-indexes the bodies around the ship.
        let star = Fixture.pinnedStar(mass: 1000)
        let o = Scenario.circularOrbit(around: star, radius: 10)
        let inner = Scenario.circularOrbit(around: star, radius: 6, angle: 1)
        let outer = Scenario.circularOrbit(around: star, radius: 15, angle: 2)
        var world = try World(bodies: [
            star,
            .particle(id: BodyID(5), position: inner.position, velocity: inner.velocity),
            .ship(id: Fixture.ship, position: o.position, velocity: o.velocity, radius: 0.1),
            .particle(id: BodyID(50), position: outer.position, velocity: outer.velocity),
        ])
        try world.schedule(Impulse(shipID: Fixture.ship, deltaV: Vec2(0, 3), atStep: 0, thrust: Self.thrust))
        try world.advance(steps: 10)
        let burn = try #require(world.activeBurn(for: Fixture.ship))   // 45 steps: still running

        let lean = world.withoutParticles()
        #expect(world.bodies.filter(\.isParticle).count == 2)
        #expect(!lean.bodies.contains { $0.isParticle })
        #expect(lean.bodies.map(\.id) == [Fixture.star, Fixture.ship])
        #expect(lean.activeBurns == [burn])
        #expect(lean.activeBurn(for: Fixture.ship) == burn)

        // Long enough to run past the burn's end (step 45).
        let a = try World.predict(from: world, steps: 200, tracking: [Fixture.ship])
        let b = try World.predict(from: lean, steps: 200, tracking: [Fixture.ship])
        #expect(a.tracks == b.tracks)
        #expect(a.events == b.events)
        #expect(a.finalState.body(Fixture.ship) == b.finalState.body(Fixture.ship))
        // And the burn really acted: without it the ship ends elsewhere.
        var coasting = try World(bodies: [star, .ship(id: Fixture.ship, position: o.position, velocity: o.velocity,
                                                      radius: 0.1)])
        try coasting.advance(steps: 210)
        #expect(coasting.pos(Fixture.ship) != b.finalState.pos(Fixture.ship))
    }

    // MARK: Crash, overlap, validation

    @Test func crashMidBurnEndsTheBurn() throws {
        // At rest 20 units from a pinned star, burning straight at it.
        let star = Fixture.pinnedStar(mass: 1000)
        var world = try World(bodies: [star, .ship(id: Fixture.ship, position: Vec2(20, 0), radius: 0.1)])
        let burn = Impulse(shipID: Fixture.ship, deltaV: Vec2(-200, 0), atStep: 0, thrust: Self.thrust)
        try world.schedule(burn)
        let scheduledEnd = burn.endStep(dt: Self.dt)
        // Step until the collision, and stop there.
        var crash: Event?
        while crash == nil, world.step < scheduledEnd {
            #expect(world.activeBurn(for: Fixture.ship) != nil || world.step == 0)
            crash = try world.advance(steps: 1).first { if case .collision = $0.kind { true } else { false } }
        }
        let hit = try #require(crash)
        #expect(hit.step == world.step)
        #expect(hit.step < scheduledEnd)            // well before the burn would have ended
        #expect(world.body(Fixture.ship)?.crash != nil)
        #expect(world.activeBurns.isEmpty)          // ended by the crash, at the crash step
        #expect(world.vel(Fixture.ship) == .zero)  // riding the pinned star
        // A crashed ship takes no new burn.
        #expect(throws: SimError.shipCrashed(Fixture.ship)) {
            try world.schedule(Impulse(shipID: Fixture.ship, deltaV: Vec2(1, 0), atStep: world.step, thrust: Self.thrust))
        }
    }

    @Test func burnDueAfterACrashIsDiscarded() throws {
        let star = Fixture.pinnedStar(mass: 1000)
        var world = try World(bodies: [star, .ship(id: Fixture.ship, position: Vec2(20, 0), velocity: Vec2(-200, 0))])
        let burn = Impulse(shipID: Fixture.ship, deltaV: Vec2(1, 0), atStep: 50, thrust: Self.thrust)
        try world.schedule(burn)
        let events = try world.advance(to: 60)
        #expect(events.contains(Event(step: 50, kind: .impulseDiscarded(burn))))
        #expect(world.activeBurns.isEmpty)
    }

    @Test func overlappingBurnsOnOneShipAreRejected() throws {
        var world = try Fixture.system()
        let a = Impulse(shipID: Fixture.ship, deltaV: Vec2(1, 0), atStep: 10, thrust: Self.thrust)  // 15 steps
        try world.schedule(a)
        // Pending / pending: starts inside a's span, or covers its start.
        #expect(throws: SimError.burnOverlap(Fixture.ship)) {
            try world.schedule(Impulse(shipID: Fixture.ship, deltaV: Vec2(0, 1), atStep: 24, thrust: Self.thrust))
        }
        #expect(throws: SimError.burnOverlap(Fixture.ship)) {
            try world.schedule(Impulse(shipID: Fixture.ship, deltaV: Vec2(0, 1), atStep: 0, thrust: Self.thrust))
        }
        // Another ship, an instant impulse, or a burn starting at a's end are fine.
        try world.schedule(Impulse(shipID: Fixture.ship2, deltaV: Vec2(0, 1), atStep: 12, thrust: Self.thrust))
        try world.schedule(Impulse(shipID: Fixture.ship, deltaV: Vec2(0, 1), atStep: 12))
        try world.schedule(Impulse(shipID: Fixture.ship, deltaV: Vec2(0, 1), atStep: 25, thrust: Self.thrust))

        // Pending / active: once a is running, a new burn inside it is refused.
        var running = try Fixture.system()
        try running.schedule(a)
        try running.advance(to: 15)
        #expect(running.activeBurn(for: Fixture.ship) != nil)
        #expect(throws: SimError.burnOverlap(Fixture.ship)) {
            try running.schedule(Impulse(shipID: Fixture.ship, deltaV: Vec2(0, 1), atStep: 20, thrust: Self.thrust))
        }
        try running.schedule(Impulse(shipID: Fixture.ship, deltaV: Vec2(0, 1), atStep: 25, thrust: Self.thrust))
    }

    @Test func badThrustIsRejected() throws {
        var world = try Fixture.system()
        for a in [0.0, -1, .infinity, .nan] {
            #expect(throws: SimError.invalidThrust(Fixture.ship)) {
                try world.schedule(Impulse(shipID: Fixture.ship, deltaV: Vec2(1, 0), atStep: 0, thrust: .finite(acceleration: a)))
            }
        }
        // A vanishing acceleration: Δv / (a·dt) is ~1e22 steps, more than an
        // Int holds. Refused before any conversion (no trap), and the public
        // accessors saturate instead of overflowing.
        let endless = Impulse(shipID: Fixture.ship, deltaV: Vec2(1, 0), atStep: 0, thrust: .finite(acceleration: 1e-20))
        #expect(throws: SimError.burnTooLong(Fixture.ship)) { try world.schedule(endless) }
        #expect(endless.burnSteps(dt: world.config.dt) == Int.max)
        #expect(endless.endStep(dt: world.config.dt) == Int.max)
        // A representable duration whose end step overflows: refused too.
        let late = Impulse(shipID: Fixture.ship, deltaV: Vec2(1, 0), atStep: Int.max - 5, thrust: Self.thrust)
        #expect(late.burnSteps(dt: world.config.dt) == 15)
        #expect(throws: SimError.burnTooLong(Fixture.ship)) { try world.schedule(late) }
        #expect(late.endStep(dt: world.config.dt) == Int.max)
        // The largest that fits is accepted.
        try world.schedule(Impulse(shipID: Fixture.ship, deltaV: Vec2(1, 0), atStep: Int.max - 15, thrust: Self.thrust))
        #expect(world.pendingInputs.count == 1)

        // A zero-Δv burn is accepted and does nothing.
        let before = world
        try world.schedule(Impulse(shipID: Fixture.ship, deltaV: .zero, atStep: 0, thrust: Self.thrust))
        try world.advance(steps: 50)
        var plain = before
        try plain.advance(steps: 50)
        #expect(world.bodies == plain.bodies)
    }

    // MARK: Physics

    @Test func longBurnNearAMassiveBodyCurvesDifferentlyFromTheImpulse() throws {
        // Δv 6 at a = 2: a 3 s burn, about half the orbit's 6.3 s period. Gravity
        // turns the ship during the burn, so the end state differs from an
        // instant impulse of the same Δv applied at the burn's start.
        let world = try Self.orbit()
        let v0 = world.vel(Fixture.ship)
        let deltaV = v0 * (6 / v0.length)  // prograde
        let finite = Impulse(shipID: Fixture.ship, deltaV: deltaV, atStep: 0, thrust: .finite(acceleration: 2))
        let instant = Impulse(shipID: Fixture.ship, deltaV: deltaV, atStep: 0)
        let horizon = finite.endStep(dt: world.config.dt) + 240
        let a = try World.replay(from: world, inputs: [finite], to: horizon)
        let b = try World.replay(from: world, inputs: [instant], to: horizon)
        // Same Δv in empty space would give the same velocity; here the paths
        // part by many units (the orbit is 20 across).
        #expect((a.pos(Fixture.ship) - b.pos(Fixture.ship)).length > 5)
        // And the burn really bends: its path during thrust isn't a straight line.
        let p = try World.predict(from: world, extraInputs: [finite], steps: 360, tracking: [Fixture.ship])
        let track = try #require(p.track(Fixture.ship)).positions
        let chord = track[360] - track[0]
        let mid = track[180] - track[0]
        let offLine = abs(chord.x * mid.y - chord.y * mid.x) / chord.length
        #expect(offLine > 1)
    }

    @Test func burnIsDeterministic() throws {
        var a = try Fixture.system()
        var b = try Fixture.system()
        for w in [0, 1] {
            var world = w == 0 ? a : b
            try world.schedule(Impulse(shipID: Fixture.ship, deltaV: Vec2(0.3, -0.7), atStep: 7, thrust: Self.thrust))
            try world.schedule(Impulse(shipID: Fixture.ship2, deltaV: Vec2(-4, 1), atStep: 9, thrust: .finite(acceleration: 3)))
            try world.advance(to: 3000)
            if w == 0 { a = world } else { b = world }
        }
        #expect(a == b)
    }
}
