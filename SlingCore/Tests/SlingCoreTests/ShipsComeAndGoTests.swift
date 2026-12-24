import Testing
@testable import SlingCore

/// Adding and removing ships between steps (ticket 0017). Encounter events are
/// on here (unlike in cycler) with wide zones, so the tests cover that state too.
struct ShipsComeAndGoTests {
    typealias Cycler = CyclerFixture

    /// Five ships and a particle among railed planets at step 900, with ship
    /// 101 mid-burn, more inputs pending for 101 and 102, and 104 crashed.
    static func busy() throws -> World {
        var w = try World(config: Config(closeEncounterFactor: 10), bodies: Cycler.load().bodies() + Cycler.ships(4) + [
            .ship(id: BodyID(104), position: Vec2(20, 0), velocity: Vec2(-30, 0), radius: 0.5),
            .particle(id: BodyID(50), position: Vec2(0, 200), velocity: Vec2(-36, 0)),
        ])
        try w.advance(to: 897)
        try w.schedule(Impulse(shipID: BodyID(101), deltaV: Vec2(5, 0), atStep: 897, thrust: .finite(acceleration: 60)))
        try w.schedule(Impulse(shipID: BodyID(102), deltaV: Vec2(0, 3), atStep: 1000))
        try w.schedule(Impulse(shipID: BodyID(101), deltaV: Vec2(1, 3), atStep: 1000))
        try w.schedule(Impulse(shipID: BodyID(102), deltaV: Vec2(2, 0), atStep: 1100, thrust: .finite(acceleration: 8)))
        try w.advance(to: 900)
        #expect(w.activeBurns.map(\.shipID) == [BodyID(101)])
        #expect(w.body(BodyID(104))?.crash != nil)
        return w
    }

    /// The ship an event is about, if any.
    static func ship(_ e: Event) -> BodyID? {
        switch e.kind {
        case let .collision(body, _): body
        case let .encounterBegan(ship, _, _), let .closestApproach(ship, _, _), let .encounterEnded(ship, _): ship
        case let .impulseDiscarded(i): i.shipID
        }
    }

    @Test(arguments: [[100], [101], [102], [104], [103, 100], [100, 101, 102, 103, 104]])
    func takingShipsAwayLeavesTheOthersBitForBit(gone: [Int]) throws {
        let ids = gone.map { BodyID($0) }
        var full = try Self.busy()
        var less = try full.removing(ships: ids)
        #expect(less.step == full.step)
        let events = try full.advance(steps: 2000), fewer = try less.advance(steps: 2000)
        #expect(less.bodies == full.bodies.filter { !ids.contains($0.id) })
        // Not just the bodies: the same as taking them away afterwards, to
        // the last cached acceleration and encounter.
        #expect(less == (try full.removing(ships: ids)))
        #expect(fewer == events.filter { e in !ids.contains { $0 == Self.ship(e) } })
        #expect(!events.isEmpty)
    }

    @Test func removingAShipDropsItsBurnAndInputsAndNoOthers() throws {
        let w = try Self.busy()
        let less = try w.removing(ships: [BodyID(101)])
        #expect(less.activeBurns.isEmpty)
        #expect(less.pendingInputs == w.pendingInputs.filter { $0.shipID == BodyID(102) })
        #expect(less.pendingInputs.count == 2)
        // The id is free again, and a new ship with it isn't pushed by the old one's burn.
        let still = Body.ship(id: BodyID(101), position: Vec2(0, 1e6))
        var again = try less.adding(still)
        try again.advance(steps: 200)
        #expect(again.vel(still.id).length < 1e-4)  // gravity out there: 3e-7 per second²
        // And removing another ship leaves the burn running.
        #expect(try w.removing(ships: [BodyID(100)]).activeBurns == w.activeBurns)
    }

    @Test(arguments: [100, 102, 103])
    func anAddedShipFliesAsIfItHadBeenThere(id: Int) throws {
        // Ship `id` is in `full` all along; `late` gets it at step 900 from a snapshot.
        let id = BodyID(id)
        var full = try World(config: Cycler.config, bodies: Cycler.load().bodies() + Cycler.ships(4))
        var late = try full.removing(ships: [id])
        try full.advance(to: 900)
        try late.advance(to: 900)
        #expect(late.body(id) == nil)
        late = try late.adding(#require(full.body(id)))
        #expect(late.step == 900)
        for _ in 0..<2000 {
            try full.advance(steps: 1)
            try late.advance(steps: 1)
            #expect(late.body(id) == full.body(id))
        }
        #expect(late == full)
    }

    @Test func addingAShipDisturbsNobody() throws {
        var plain = try Self.busy()
        // Between the others' ids, so every row after it shifts; and lower than all of them.
        var more = try plain.adding(.ship(id: BodyID(60), position: Vec2(0, 120), velocity: Vec2(-40, 10), radius: 0.5))
        more = try more.adding(.ship(id: BodyID(200), position: Vec2(-90, 0), velocity: Vec2(0, 50)))
        #expect(more.bodies.map(\.id) == more.bodies.map(\.id).sorted())
        let added = [BodyID(60), BodyID(200)]
        let events = try plain.advance(steps: 2000), all = try more.advance(steps: 2000)
        #expect(try more.removing(ships: added) == plain)
        #expect(events == all.filter { e in !added.contains { $0 == Self.ship(e) } })
    }

    @Test func anAddedShipTakesInputsAtItsFirstStep() throws {
        let ship = Body.ship(id: BodyID(300), position: Vec2(0, 200), velocity: Vec2(-36, 0))
        let kick = Impulse(shipID: ship.id, deltaV: Vec2(3, 4), atStep: 900)
        var a = try Self.busy().adding(ship)
        try a.schedule(kick)
        var b = try Self.busy().adding(.ship(id: ship.id, position: ship.position, velocity: ship.velocity + kick.deltaV))
        try a.advance(steps: 500)
        try b.advance(steps: 500)
        #expect(a == b)
    }

    @Test func aShipAddedInsideAPlanetCrashesAtOnce() throws {
        let w = try Self.busy()
        var in1 = try w.adding(.ship(id: BodyID(300), position: w.pos(Cycler.dune) + Vec2(1, 0)))
        let events = try in1.advance(steps: 1)
        #expect(events.contains(Event(step: 900, kind: .collision(body: BodyID(300), with: Cycler.dune))))
    }

    @Test func badRequestsAreRefused() throws {
        let w = try Self.busy()
        let crashed = try #require(w.body(BodyID(104)))
        #expect(throws: SimError.duplicateBody(BodyID(100))) { try w.adding(.ship(id: BodyID(100), position: .zero)) }
        #expect(throws: SimError.duplicateBody(Cycler.tide)) { try w.adding(.ship(id: Cycler.tide, position: .zero)) }
        #expect(throws: SimError.notAShip(BodyID(9))) { try w.adding(.particle(id: BodyID(9), position: .zero)) }
        #expect(throws: SimError.invalidBody(BodyID(9))) { try w.adding(.ship(id: BodyID(9), position: Vec2(.nan, 0))) }
        #expect(throws: SimError.shipCrashed(crashed.id)) { try w.removing(ships: [crashed.id]).adding(crashed) }
        #expect(throws: SimError.unknownBody(BodyID(9))) { try w.removing(ships: [BodyID(100), BodyID(9)]) }
        #expect(throws: SimError.notAShip(Cycler.tide)) { try w.removing(ships: [Cycler.tide]) }
        #expect(throws: SimError.notAShip(BodyID(50))) { try w.removing(ships: [BodyID(50)]) }
        #expect(try w.removing(ships: []) == w)
        #expect(try w.removing(ships: [BodyID(100), BodyID(100)]) == w.removing(ships: [BodyID(100)]))
    }
}
