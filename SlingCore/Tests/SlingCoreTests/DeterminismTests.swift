import Testing
@testable import SlingCore

struct DeterminismTests {
    let impulses = [
        Impulse(shipID: Fixture.ship, deltaV: Vec2(0.3, -0.1), atStep: 50),
        Impulse(shipID: Fixture.ship2, deltaV: Vec2(-0.2, 0.4), atStep: 400),
        Impulse(shipID: Fixture.ship, deltaV: Vec2(0.05, 0.05), atStep: 900),
        Impulse(shipID: Fixture.ship, deltaV: Vec2(-0.1, 0), atStep: 900),  // same step: applies after the previous
        Impulse(shipID: Fixture.ship2, deltaV: Vec2(0.01, -0.3), atStep: 2500),
    ]

    @Test func runTwiceIsBitIdentical() throws {
        func run() throws -> World {
            var w = try Fixture.system()
            for i in impulses { try w.schedule(i) }
            try w.advance(to: 6000)
            return w
        }
        let a = try run(), b = try run()
        #expect(a == b)
        #expect(a.step == 6000)
        // Sanity: the impulses actually changed something.
        let unforced = try { var w = try Fixture.system(); try w.advance(to: 6000); return w }()
        #expect(a.pos(Fixture.ship) != unforced.pos(Fixture.ship))
    }

    @Test func replayFromMidwaySnapshotIsBitIdentical() throws {
        // Full run, inputs scheduled as play goes on; snapshot at step 700.
        var world = try Fixture.system()
        try world.schedule(impulses[0])
        try world.schedule(impulses[1])
        try world.advance(to: 700)
        let snapshot = world  // the snapshot is a copy
        let remaining = Array(impulses[2...])
        for i in remaining { try world.schedule(i) }
        try world.advance(to: 6000)

        let replayed = try World.replay(from: snapshot, inputs: remaining, to: 6000)
        for b in world.bodies {
            #expect(replayed.pos(b.id) == b.position)
            #expect(replayed.vel(b.id) == b.velocity)
        }
        #expect(replayed == world)
    }

    @Test func snapshotCarriesPendingInputs() throws {
        var world = try Fixture.system()
        for i in impulses { try world.schedule(i) }
        try world.advance(to: 700)
        let snapshot = world
        #expect(snapshot.pendingInputs == Array(impulses[2...]))
        try world.advance(to: 3000)
        #expect(try World.replay(from: snapshot, inputs: [], to: 3000) == world)
    }

    @Test func advanceInChunksEqualsAdvanceAtOnce() throws {
        var a = try Fixture.system(), b = try Fixture.system()
        for i in impulses { try a.schedule(i); try b.schedule(i) }
        try a.advance(steps: 3000)
        for chunk in [1, 0, 7, 392, 1000, 1600] { try b.advance(steps: chunk) }
        #expect(a == b)
    }

    @Test func shipsDoNotPerturbMassiveBodies() throws {
        var with = try Fixture.system(withShips: true)
        var without = try Fixture.system(withShips: false)
        // Kick the ships around too; a crash must not matter either.
        try with.schedule(Impulse(shipID: Fixture.ship, deltaV: Vec2(2, -1), atStep: 10))
        try with.advance(to: 8000)
        try without.advance(to: 8000)
        let massive = with.bodies.filter { !$0.isShip }
        #expect(massive == without.bodies)
    }
}
