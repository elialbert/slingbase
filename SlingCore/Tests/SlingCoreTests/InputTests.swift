import Testing
@testable import SlingCore

struct InputTests {
    @Test func badInputsAreRejected() throws {
        var world = try Fixture.system()
        try world.advance(to: 100)
        #expect(throws: SimError.unknownBody(BodyID(42))) {
            try world.schedule(Impulse(shipID: BodyID(42), deltaV: Vec2(1, 0), atStep: 200))
        }
        #expect(throws: SimError.notAShip(Fixture.planet)) {
            try world.schedule(Impulse(shipID: Fixture.planet, deltaV: Vec2(1, 0), atStep: 200))
        }
        #expect(throws: SimError.stepInPast(requested: 99, current: 100)) {
            try world.schedule(Impulse(shipID: Fixture.ship, deltaV: Vec2(1, 0), atStep: 99))
        }
        #expect(throws: SimError.nonFiniteImpulse(Fixture.ship)) {
            try world.schedule(Impulse(shipID: Fixture.ship, deltaV: Vec2(.nan, 0), atStep: 200))
        }
        #expect(throws: SimError.stepInPast(requested: 50, current: 100)) { try world.advance(to: 50) }
        #expect(throws: SimError.self) { try world.advance(steps: -1) }
        #expect(world.pendingInputs.isEmpty)
        #expect(throws: SimError.stepInPast(requested: 99, current: 100)) {
            try World.replay(from: world, inputs: [Impulse(shipID: Fixture.ship, deltaV: Vec2(1, 0), atStep: 99)], to: 200)
        }
    }

    @Test func impulseAppliesAtTheStepBoundary() throws {
        // G = 0: velocity only changes through impulses.
        let config = Config(gravitationalConstant: 0, dt: 0.125)
        var world = try World(config: config, bodies: [.ship(id: Fixture.ship, position: .zero)])
        try world.schedule(Impulse(shipID: Fixture.ship, deltaV: Vec2(1, 0), atStep: 4))
        try world.advance(to: 4)
        // Due at step 4 but not applied until the next step starts.
        #expect(world.vel(Fixture.ship) == .zero)
        #expect(world.pendingInputs.count == 1)
        try world.advance(steps: 1)
        #expect(world.vel(Fixture.ship) == Vec2(1, 0))
        #expect(world.pos(Fixture.ship) == Vec2(0.125, 0))  // drifted the whole step 4 → 5
        #expect(world.pendingInputs.isEmpty)
    }

    @Test func sameStepImpulsesApplyInScheduleOrder() throws {
        let config = Config(gravitationalConstant: 0, dt: 0.125)
        var world = try World(config: config, bodies: [.ship(id: Fixture.ship, position: .zero)])
        let a = Impulse(shipID: Fixture.ship, deltaV: Vec2(1, 0), atStep: 3)
        let b = Impulse(shipID: Fixture.ship, deltaV: Vec2(0, 1), atStep: 2)
        let c = Impulse(shipID: Fixture.ship, deltaV: Vec2(2, 0), atStep: 3)
        for i in [a, b, c] { try world.schedule(i) }
        #expect(world.pendingInputs == [b, a, c])
    }

    @Test func invalidWorldsAreRejected() {
        #expect(throws: SimError.duplicateBody(BodyID(1))) {
            try World(bodies: [.ship(id: BodyID(1), position: .zero), .ship(id: BodyID(1), position: .zero)])
        }
        #expect(throws: SimError.invalidBody(BodyID(1))) {
            try World(bodies: [.massive(id: BodyID(1), position: .zero, mass: -1, radius: 1)])
        }
        #expect(throws: SimError.self) { try World(config: Config(dt: 0), bodies: []) }
        #expect(throws: SimError.self) { try World(config: Config(softening: .infinity), bodies: []) }
    }

    @Test func bodiesAreOrderedByID() throws {
        let world = try World(bodies: [
            .ship(id: BodyID(5), position: .zero), .massive(id: BodyID(2), position: Vec2(1, 0), mass: 1, radius: 0.1),
            .ship(id: BodyID(3), position: Vec2(2, 0)),
        ])
        #expect(world.bodies.map(\.id) == [BodyID(2), BodyID(3), BodyID(5)])
        #expect(world.index(of: BodyID(5)) == 2)
        #expect(world.index(of: BodyID(4)) == nil)
    }
}
