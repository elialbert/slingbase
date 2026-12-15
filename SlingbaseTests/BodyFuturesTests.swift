import Foundation
import SlingCore
import Testing
@testable import Slingbase

/// 0010: the coasting future of any body, without planning a burn.
@MainActor
struct BodyFuturesTests {
    /// A paused scene, one frame in, at `t`.
    private static func pausedScene() -> (scene: SystemScene, t: Double) {
        let scene = SystemSceneTests.makeScene()
        scene.update(10)
        scene.time.togglePause()
        return (scene, 10)
    }

    /// Runs frames until the scene has drawn every future path it is computing.
    private static func settle(_ scene: SystemScene, _ t: inout Double) async throws {
        for _ in 0..<4 { t += 1.0 / 120; scene.update(t) }   // fills the ephemeris, submits
        try await PreviewSchedulerTests.waitUntil("futures") { !scene.futuresComputingForTesting }
        for _ in 0..<2 { t += 1.0 / 120; scene.update(t) }   // draws the finished results
    }

    private static func index(_ scene: SystemScene, _ id: BodyID) throws -> Int {
        try #require(scene.time.clock.world.index(of: id))
    }

    /// Distance from `p` to segment `a`–`b`.
    private static func distance(_ p: Vec2, _ a: Vec2, _ b: Vec2) -> Double {
        let d = b - a
        let len2 = d.x * d.x + d.y * d.y
        guard len2 > 0 else { return (p - a).length }
        let t = max(0, min(1, ((p - a).x * d.x + (p - a).y * d.y) / len2))
        return (p - (a + d * t)).length
    }

    /// Every dot lies on the polyline (the dots are a rhythm along it).
    private static func offPath(_ dots: [Vec2], _ line: [Vec2]) -> Int {
        dots.filter { dot in !zip(line, line.dropFirst()).contains { distance(dot, $0, $1) < 1e-6 } }.count
    }

    @Test func selectedPlanetShowsItsTrueFuturePathInAPlanetFrame() async throws {
        let (scene, t0) = Self.pausedScene()
        var t = t0
        scene.switchFrame(to: DemoSystem.atlas, animated: false)
        scene.select(DemoSystem.rime)
        try await Self.settle(scene, &t)
        let e = scene.ephemerisForTesting
        let i = try Self.index(scene, DemoSystem.rime)
        let atlas = try Self.index(scene, DemoSystem.atlas)
        let step = scene.time.clock.world.step
        // Zoom so the whole path (relative to Atlas) fits on screen.
        var reach = 1.0
        var s = step
        while let p = e.position(i, at: s), let o = e.position(atlas, at: s) {
            reach = max(reach, (p - o).length)
            s += FutureTuning.sampleEvery
        }
        scene.setCameraForTesting(Camera(center: .zero, scale: 150 / reach))
        try await Self.settle(scene, &t)

        let cam = scene.viewCamera
        var line = [scene.screenPositionsForTesting[i]]
        s = step + FutureTuning.sampleEvery
        while s <= step + PreviewTuning.horizonSteps, let p = e.position(i, at: s), let o = e.position(atlas, at: s) {
            line.append(cam.worldToScreen(p - o))
            s += FutureTuning.sampleEvery
        }
        let dots = try #require(scene.futureDotsForTesting.first)
        #expect(scene.futureDotsForTesting.count == 1)
        #expect(dots.count > 20)
        #expect(Self.offPath(dots, line) == 0)
        // The burn preview is not involved.
        #expect(scene.predictionDotsForTesting.isEmpty)
    }

    @Test func selectedShipShowsItsNoBurnPath() async throws {
        let (scene, t0) = Self.pausedScene()
        var t = t0
        scene.select(DemoSystem.shipInner)
        scene.setCameraForTesting(Camera(center: .zero, scale: 0.3))
        try await Self.settle(scene, &t)

        let clock = scene.time.clock
        let base = clock.previewBase
        let expected = try PreviewResult.compute(PreviewRequest(
            world: base.world, keptInputs: base.inputs,
            candidate: Impulse(shipID: DemoSystem.shipInner, deltaV: .zero, atStep: base.world.step),
            revision: base.revision, inputVersion: base.inputVersion,
            horizonSteps: PreviewTuning.horizonSteps, sampleEvery: FutureTuning.sampleEvery))
        let cam = scene.viewCamera
        let i = try Self.index(scene, DemoSystem.shipInner)
        // The home frame is the star: it doesn't move.
        var line = [scene.screenPositionsForTesting[i]]
        for (p, s) in zip(expected.positions, expected.steps) where s > clock.world.step {
            line.append(cam.worldToScreen(p - scene.originNow))
        }
        let dots = try #require(scene.futureDotsForTesting.first)
        #expect(dots.count > 20)
        #expect(Self.offPath(dots, line) == 0)
    }

    @Test func showAllDrawsOnePathPerPlanetAndShip() async throws {
        let (scene, t0) = Self.pausedScene()
        var t = t0
        var flips: [Bool] = []
        scene.onFuturesChange = { flips.append($0) }
        #expect(scene.futureDotsForTesting.isEmpty)
        scene.toggleFutures()
        try await Self.settle(scene, &t)
        let planets = DemoSystem.looks.filter { $0.role == .planet }.count
        let ships = DemoSystem.looks.filter { $0.role == .ship }.count
        #expect(planets >= 7 && ships == 2)
        #expect(scene.futureDotsForTesting.count == planets + ships)
        scene.toggleFutures()
        t += 1.0 / 120; scene.update(t)
        #expect(scene.futureDotsForTesting.isEmpty)
        #expect(flips == [true, false])
    }

    @Test func deselectingHidesThePath() async throws {
        let (scene, t0) = Self.pausedScene()
        var t = t0
        scene.select(DemoSystem.atlas)
        try await Self.settle(scene, &t)
        #expect(scene.futureDotsForTesting.count == 1)
        scene.select(nil)
        t += 1.0 / 120; scene.update(t)
        #expect(scene.futureDotsForTesting.isEmpty)
    }

    @Test func selectedAsteroidShowsItsPath() async throws {
        let (scene, t0) = Self.pausedScene()
        var t = t0
        scene.select(BodyID(DemoSystem.firstAsteroid + 3))
        // The belt is ~1100 units out: this zoom keeps it on screen.
        scene.setCameraForTesting(Camera(center: .zero, scale: 0.15))
        try await Self.settle(scene, &t)
        #expect(scene.futureDotsForTesting.count == 1)
        #expect((scene.futureDotsForTesting.first?.count ?? 0) > 5)
    }

    // MARK: Target

    /// With a ship selected, tapping `id` makes it the target; aiming a burn
    /// then draws both the burn preview and the target's coasting path;
    /// empty space clears both.
    private func targetFlow(_ id: BodyID, zoomOnMoon: Bool) async throws {
        let (scene, t0) = Self.pausedScene()
        var t = t0
        if zoomOnMoon {
            scene.switchFrame(to: DemoSystem.atlas, animated: false)
            scene.setCameraForTesting(Camera(center: .zero, scale: 4))
        }
        scene.select(DemoSystem.shipInner)
        scene.renderForTesting()
        let i = try Self.index(scene, id)
        scene.select(at: scene.screenPositionsForTesting[i])
        #expect(scene.selectedID == DemoSystem.shipInner)
        #expect(scene.targetID == id)

        #expect(scene.impulse.begin(shipID: DemoSystem.shipInner, in: scene.time.clock.world))
        scene.impulse.move(to: Vec2(8, 0))
        scene.setCameraForTesting(Camera(center: .zero, scale: 0.1))
        try await Self.settle(scene, &t)
        try await PreviewSchedulerTests.waitUntil("preview") { scene.impulse.scheduler.latest != nil }
        t += 1.0 / 120; scene.update(t)
        #expect(scene.selectedID == DemoSystem.shipInner)
        #expect(scene.impulse.drag != nil)   // the burn in progress is kept
        #expect(scene.predictionDotsForTesting.count > 20)
        #expect(scene.futureDotsForTesting.count == 1)   // the target; the aimed ship's coast is hidden
        #expect(scene.targetMarkPositionForTesting != nil)

        scene.select(at: Vec2(1e5, 1e5))
        #expect(scene.selectedID == nil)
        #expect(scene.targetID == nil)
        t += 1.0 / 120; scene.update(t)
        #expect(scene.futureDotsForTesting.isEmpty)
        #expect(scene.predictionDotsForTesting.isEmpty)
        #expect(scene.targetMarkPositionForTesting == nil)
    }

    @Test func tappingAMoonTargetsItAndKeepsTheBurn() async throws {
        try await targetFlow(DemoSystem.atlasMoon, zoomOnMoon: true)
    }

    @Test func tappingAnAsteroidTargetsItAndKeepsTheBurn() async throws {
        try await targetFlow(BodyID(DemoSystem.firstAsteroid + 5), zoomOnMoon: false)
    }

    @Test func tappingAnotherShipSelectsItAndClearsTheTarget() throws {
        let (scene, _) = Self.pausedScene()
        scene.select(DemoSystem.shipInner)
        scene.setTargetForTesting(DemoSystem.atlas)
        scene.renderForTesting()
        let j = try Self.index(scene, DemoSystem.shipOuter)
        scene.select(at: scene.screenPositionsForTesting[j])
        #expect(scene.selectedID == DemoSystem.shipOuter)
        #expect(scene.targetID == nil)
    }

    @Test func tappingAPlanetWithNoShipSelectedSelectsIt() throws {
        let (scene, _) = Self.pausedScene()
        scene.renderForTesting()
        // (Not Atlas: its moon sits within its tap radius at this zoom.)
        let i = try Self.index(scene, DemoSystem.rime)
        scene.select(at: scene.screenPositionsForTesting[i])
        #expect(scene.selectedID == DemoSystem.rime)
        #expect(scene.targetID == nil)
    }

    /// After a rewind, a ship's passive future includes the logged burn that
    /// playback will replay: it matches the real run across the burn.
    @Test func shipFutureAfterARewindIncludesTheLoggedBurn() async throws {
        let time = PreviewCommitTests.makeTime(policy: .init(snapshotInterval: 50))
        var t = PreviewCommitTests.play(time, steps: 200)
        time.togglePause()
        let burnStep = time.clock.world.step
        try time.commit(shipID: DemoSystem.shipInner, deltaV: Vec2(3, 2))
        time.beginRewind()
        while time.clock.world.step > burnStep - 60 {
            t += 1.0 / 480
            time.frame(t)
        }
        time.endRewind()
        #expect(!time.clock.isRewinding)
        #expect(time.clock.world.step < burnStep)

        let futures = BodyFutures()
        let ephemeris = Ephemeris()
        _ = futures.paths(for: [DemoSystem.shipInner], clock: time.clock, ephemeris: ephemeris)
        try await PreviewSchedulerTests.waitUntil("future") { !futures.isComputing }
        let drawn = futures.paths(for: [DemoSystem.shipInner], clock: time.clock, ephemeris: ephemeris)
        let result = try #require(drawn.first?.result)
        #expect(result.steps.contains { $0 > burnStep })

        // The real run: play forward over the burn and compare each sample.
        var real = time.clock.timeline
        var checked = 0
        for (step, position) in zip(result.steps, result.positions) where step > real.world.step {
            real.advance(steps: step - real.world.step)
            let ship = try #require(real.world.body(DemoSystem.shipInner))
            #expect(ship.position == position, "step \(step)")   // same engine, same inputs: exact
            checked += 1
            if checked >= 60 { break }
        }
        #expect(real.world.step > burnStep)
    }

    /// A thrusting stretch in a future path keeps the quiet look (0010): the
    /// same size and opacity as the coast, not the burn preview's.
    @Test func burningStretchesOfAFuturePathStayQuiet() {
        var path = PredictionRendererTests.straightPath(count: 200, stepLength: 5)
        path.burns = [20..<120]
        func run(_ appearance: PredictionRenderer.Appearance) -> PredictionRenderer {
            let r = PredictionRenderer(appearance: appearance)
            r.update(path: .init(result: path, currentStep: 0, head: .zero), tether: nil,
                     viewSize: CGSize(width: 2000, height: 400)) { p, _ in p }
            return r
        }
        #expect(run(.preview).burnDotCount > 0)
        let quiet = run(.future)
        #expect(quiet.burnDotCount == 0)
        #expect(quiet.visibleDotCount > 10)
    }
}
