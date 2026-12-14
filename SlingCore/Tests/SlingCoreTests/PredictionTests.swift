import Testing
@testable import SlingCore

struct PredictionTests {
    @Test func committedRunFollowsPredictionExactly() throws {
        var world = try Fixture.system()
        try world.advance(to: 300)
        let impulse = Impulse(shipID: Fixture.ship, deltaV: Vec2(0.4, 0.2), atStep: world.step)
        let later = Impulse(shipID: Fixture.ship2, deltaV: Vec2(0, -0.3), atStep: world.step + 777)
        let prediction = try World.predict(from: world, extraInputs: [impulse, later], steps: 5000, sampleEvery: 10,
                                           tracking: [Fixture.ship, Fixture.ship2, Fixture.moon])
        #expect(prediction.sampleSteps.count == 501)
        #expect(prediction.sampleSteps.first == 300)
        #expect(prediction.sampleSteps.last == 5300)

        // Commit: the same impulses go into the real world, which advances one
        // step at a time (as the app does), and is compared at each sample.
        try world.schedule(impulse)
        try world.schedule(later)
        var events: [Event] = []
        for (k, step) in prediction.sampleSteps.enumerated() {
            events += try world.advance(to: step)
            for track in prediction.tracks {
                #expect(world.pos(track.id) == track.positions[k])
            }
        }
        #expect(events == prediction.events)
        #expect(world == prediction.finalState)
    }

    @Test func predictionDoesNotMutateSource() throws {
        var world = try Fixture.system()
        try world.schedule(Impulse(shipID: Fixture.ship, deltaV: Vec2(0.1, 0), atStep: 20))
        try world.advance(to: 10)
        let before = world
        let prediction = try World.predict(from: world,
                                           extraInputs: [Impulse(shipID: Fixture.ship2, deltaV: Vec2(1, 1), atStep: 10)],
                                           steps: 2000, sampleEvery: 7, tracking: [Fixture.ship])
        #expect(world == before)
        #expect(world.step == 10)
        #expect(world.pendingInputs.count == 1)
        #expect(prediction.finalState.step == 2010)
        // The source still advances exactly as if the prediction never ran.
        var fresh = try Fixture.system()
        try fresh.schedule(Impulse(shipID: Fixture.ship, deltaV: Vec2(0.1, 0), atStep: 20))
        try fresh.advance(to: 500)
        try world.advance(to: 500)
        #expect(world == fresh)
    }

    @Test func predictionRejectsBadArguments() throws {
        let world = try Fixture.system()
        #expect(throws: SimError.unknownBody(BodyID(99))) {
            try World.predict(from: world, steps: 10, tracking: [BodyID(99)])
        }
        #expect(throws: SimError.self) { try World.predict(from: world, steps: -1, tracking: []) }
        #expect(throws: SimError.self) { try World.predict(from: world, steps: 10, sampleEvery: 0, tracking: []) }
        #expect(throws: SimError.notAShip(Fixture.planet)) {
            try World.predict(from: world, extraInputs: [Impulse(shipID: Fixture.planet, deltaV: Vec2(1, 0), atStep: 0)],
                              steps: 10, tracking: [])
        }
        let empty = try World.predict(from: world, steps: 0, sampleEvery: 5, tracking: [Fixture.ship])
        #expect(empty.sampleSteps == [0])
        #expect(empty.track(Fixture.ship)?.positions == [world.pos(Fixture.ship)])
    }

    @Test func cancelledPredictionThrows() async throws {
        let world = try Fixture.system()
        let task = Task { try World.predict(from: world, steps: 1_000_000, tracking: [Fixture.ship]) }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}
