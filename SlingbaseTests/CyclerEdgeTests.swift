import CyclerCore
import Foundation
import SlingCore
import Testing
@testable import Slingbase

/// The camera stops at the system's edge (0031): a road that leaves isn't followed out.
@MainActor
struct CyclerEdgeTests {
    /// The classic system, and a generated one with another edge.
    nonisolated static let systems: [CyclerSystem] = [.classic, CyclerStartOverTests.third]

    private func player(_ system: CyclerSystem, _ size: CGSize) -> CyclerPlayer {
        var p = CyclerPlayer(scene: CyclerScene(game: CyclerGame(system: system)))
        p.scene.size = size
        p.frames(2)
        return p
    }

    private func edge(_ p: CyclerPlayer) -> Double { p.game.system.extent * CyclerFraming.Tuning.edge }

    /// The box the camera is asked to hold reaches no further than the circle does.
    private func expectInside(_ p: CyclerPlayer, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let box = try #require(p.scene.subjectForTesting, sourceLocation: sourceLocation), r = edge(p) + 1e-9
        #expect(!box.isEmpty, sourceLocation: sourceLocation)
        #expect(box.low.x >= -r && box.low.y >= -r && box.high.x <= r && box.high.y <= r, "\(box) past \(r)", sourceLocation: sourceLocation)
    }

    /// The scale that fits the whole circle: nothing needs the camera further out.
    private func circleScale(_ p: CyclerPlayer) -> Double {
        var box = CyclerFraming.Box()
        box.add(.zero, radius: edge(p))
        return p.scene.framingForTesting.fit(box, from: p.camera, in: p.scene.roomForTesting).scale
    }

    /// The angle from dead ahead of a full launch that `wanted` is true of.
    private func angle(_ p: CyclerPlayer, dv: Double, where wanted: (PredictedPath) -> Bool) throws -> Double? {
        let tide = try #require(p.game.session.world.body(Cycler.tide))
        let ahead = atan2(tide.velocity.y, tide.velocity.x)
        for degrees in stride(from: 0.0, to: 360, by: 15) {
            let a = ahead + degrees * .pi / 180
            guard var predictor = p.game.session.predictor(launch: Launch(direction: Vec2(cos(a), sin(a)), dv: dv), atStep: p.game.session.step + 1) else { continue }
            if wanted(try predictor.run()) { return a }
        }
        return nil
    }

    @Test(arguments: systems, CyclerCameraTests.sizes)
    func anEscapingLaunchRunsOffTheEdge(system: CyclerSystem, size: CGSize) async throws {
        var p = player(system, size)
        #expect(system == .classic || system.extent != CyclerSystem.classic.extent)
        let home = p.camera
        // A full pull, against the way a full launch leaves by.
        let out = try #require(try angle(p, dv: p.game.state.config.maxLaunchDv) { $0.end?.reason == .escape }, "no full launch leaves")
        try await p.aim(Vec2(cos(out), sin(out)) * -140)
        let road = try #require(p.game.aim?.shown)
        #expect(road.path.end?.reason == .escape)
        #expect(road.path.positions.contains { $0.length > edge(p) })
        try await p.fly(1.3)
        try expectInside(p)
        // (with a finger pulling it may be a little wider than the fit: Tide stays under the finger)
        #expect(p.camera.scale >= circleScale(p) * CyclerFraming.Tuning.extraWide - 1e-9)
        p.up(try #require(p.game.aim?.finger))
        let circle = circleScale(p)
        try await p.fly(1.5) { p in
            if p.scene.framingForTesting.isLastLook { try? expectInside(p) }
            #expect(p.camera.scale >= circle * CyclerFraming.Tuning.extraWide - 1e-9)
        }
        try await p.fly(5)
        #expect(CyclerFramingTests.isClose(p.camera, home), "\(p.camera), not \(home)")
    }

    /// Picked while it is on its way out, and on past the edge: the view stays on the system,
    /// never closing in on the place where it is leaving.
    @Test(arguments: systems, CyclerCameraTests.sizes)
    func aPickedProbeBeyondTheEdgeIsHeldThere(system: CyclerSystem, size: CGSize) async throws {
        var p = player(system, size)
        let home = p.camera, dv = p.game.state.config.maxLaunchDv
        let a = try #require(try angle(p, dv: dv) { $0.end?.reason == .escape }, "nothing leaves")
        p.game.commit(.launch(Launch(direction: Vec2(cos(a), sin(a)), dv: dv)))
        p.game.skip(steps: 2)
        let id = try #require(p.game.state.probes.first?.id)
        func away() -> Double? { p.game.session.world.body(id)?.position.length }
        for _ in 0..<20_000 where (away() ?? .infinity) < system.extent * 0.6 { p.game.skip(steps: 1) }
        p.frames(1)
        p.game.pick(.probe(id), for: 600)
        var isBeyond = false, frames = 0, heldAtTheEdge = 0
        while let far = away(), frames < 60 * 120 {
            try await p.fly(1.0 / 60)
            frames += 1
            guard p.game.picked?.probe == id, away() != nil else { break }
            try expectInside(p)
            #expect(p.camera.scale <= home.scale * 1.001, "it closed in: \(p.camera.scale) on \(home.scale)")
            #expect(p.camera.scale >= circleScale(p) - 1e-9)
            guard let at = away(), at > edge(p), let road = p.game.look?.road else { continue }
            isBeyond = true
            // With none of its road left inside, the box is the one point on the circle nearest it.
            let isRoadInside = road.joints.contains { Double(road.path.steps[$0]) >= p.game.now && road.path.positions[$0].length <= edge(p) }
            guard !isRoadInside else { continue }
            let box = try #require(p.scene.subjectForTesting)
            #expect((box.high - box.low).length < 1e-9 && abs(box.low.length - edge(p)) < 1e-6, "\(box), not at \(edge(p))")
            heldAtTheEdge += 1
        }
        #expect(isBeyond, "it never got past the edge")
        #expect(heldAtTheEdge > 0, "its road never ran out inside")
    }

    /// A relay out past the edge, on a road that goes by it: the road is drawn there, the camera isn't taken there.
    @Test func aRelayPastTheEdgeIsLeftOut() async throws {
        var p = CyclerPlayer.staged()
        let r = edge(p), config = p.game.state.config, dt = p.game.dt
        // A seed flung out, and unfolded out there.
        func flight(dv: Double, where wanted: (PredictedPath) -> Bool) throws -> (Double, PredictedPath)? {
            for degrees in stride(from: 0.0, to: 360, by: 5) {
                let a = p.ahead + degrees * .pi / 180
                guard var predictor = p.game.session.predictor(launch: Launch(direction: Vec2(cos(a), sin(a)), dv: dv), atStep: p.game.session.step + 1) else { continue }
                let path = try predictor.run()
                if wanted(path) { return (a, path) }
            }
            return nil
        }
        /// The first sample of `path` where a seed could be unfolded onto an orbit that is out past the edge there.
        func unfolding(_ path: PredictedPath) -> Int? {
            path.positions.indices.dropLast().first { i in
                let at = path.positions[i], next = path.positions[i + 1]
                guard max(abs(at.x), abs(at.y)) > r + 20 else { return false }
                let velocity = (next - at) * (1 / (Double(path.steps[i + 1] - path.steps[i]) * dt))
                return deployOrbit(position: at, velocity: velocity, atStep: path.steps[i], config: config, system: p.game.system, dt: dt) != nil
            }
        }
        var seed: (Double, Double, Int)?
        for dv in stride(from: 7.0, through: config.maxLaunchDv, by: 0.25) where seed == nil {
            if let (a, path) = try flight(dv: dv, where: { unfolding($0) != nil }), let i = unfolding(path) { seed = (a, dv, path.steps[i]) }
        }
        let (a, dv, step) = try #require(seed, "nowhere out there to unfold")
        let id = p.game.state.nextID
        p.game.commit(.launch(Launch(direction: Vec2(cos(a), sin(a)), dv: dv, load: .seed(.relay))))
        p.game.skip(steps: step - p.game.session.step)
        p.game.commit(.deploy(id))
        p.game.skip(steps: 1)
        let relay = try #require(p.game.state.stations.last, "it did not unfold")

        /// Whether `road` goes by the relay while that is out past the edge.
        func passes(_ path: PredictedPath) -> Bool {
            p.game.state.readPath(path).returns.contains { pass in
                guard pass.place == .relay(relay.id) else { return false }
                let at = relay.orbit.position(atStep: Double(path.steps[pass.sample]), dt: dt)
                return max(abs(at.x), abs(at.y)) > r + 1
            }
        }
        var by: (Double, Double)?
        for wait in 0..<40 where by == nil {
            if wait > 0 { p.game.skip(steps: Int(5 / dt)) }
            for dv in stride(from: config.maxLaunchDv, through: 8, by: -0.5) where by == nil {
                by = try flight(dv: dv, where: passes).map { ($0.0, dv) }
            }
        }
        let (b, speed) = try #require(by, "no road goes by it out there")
        let probe = p.game.state.nextID
        p.game.commit(.launch(Launch(direction: Vec2(cos(b), sin(b)), dv: speed)))
        p.game.skip(steps: 2)
        p.game.pick(.probe(probe), for: 600)
        p.frames(1)
        try await wait(&p)
        let road = try #require(p.game.look?.road)
        #expect(road.reading.returns.contains { pass in
            let at = relay.orbit.position(atStep: Double(road.path.steps[pass.sample]), dt: dt)
            return pass.place == .relay(relay.id) && Double(road.path.steps[pass.sample]) >= p.game.now && max(abs(at.x), abs(at.y)) > r
        }, "its road does not go by the relay out there")
        try expectInside(p)
    }

    private func wait(_ p: inout CyclerPlayer) async throws {
        let game = p.game
        try await p.wait("no road") { game.look?.road != nil && !game.isLookingAhead }
    }

    /// Out past the edge and back: held by the parts inside.
    @Test func aRoadThatLeavesAndReturnsIsHeldByWhatIsInside() async throws {
        var p = player(.classic, CyclerCameraTests.sizes[0])
        let r = edge(p)
        var found: (Double, Double)?
        for dv in stride(from: 13.0, through: 7, by: -0.25) where found == nil {
            let a = try angle(p, dv: dv) { path in
                path.end == nil && path.positions.contains { $0.length > r } && (path.positions.last?.length ?? .infinity) < r
            }
            found = a.map { ($0, dv) }
        }
        let (a, dv) = try #require(found, "no road goes out and comes back")
        p.game.commit(.launch(Launch(direction: Vec2(cos(a), sin(a)), dv: dv)))
        p.game.skip(steps: 2)
        let id = try #require(p.game.state.probes.first?.id)
        p.game.pick(.probe(id), for: 600)
        try await p.fly(1.5)
        let road = try #require(p.game.look?.road), box = try #require(p.scene.subjectForTesting)
        #expect(road.path.positions.contains { $0.length > r })
        try expectInside(p)
        for j in road.joints where Double(road.path.steps[j]) >= p.game.now && road.path.positions[j].length <= r {
            var grown = box
            grown.add(road.path.positions[j])
            #expect(grown == box, "a part inside is left out")
        }
        #expect(p.isFramed(slack: 1))
    }
}
