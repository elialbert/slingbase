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
        var isBeyond = false, frames = 0
        while let far = away(), frames < 60 * 120 {
            try await p.fly(1.0 / 60)
            frames += 1
            guard p.game.picked?.probe == id, away() != nil else { break }
            try expectInside(p)
            #expect(p.camera.scale <= home.scale * 1.001, "it closed in: \(p.camera.scale) on \(home.scale)")
            #expect(p.camera.scale >= circleScale(p) - 1e-9)
            isBeyond = isBeyond || far > edge(p)
        }
        #expect(isBeyond, "it never got past the edge")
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
