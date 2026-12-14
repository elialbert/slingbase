import Foundation
import SlingCore
import Testing
@testable import Slingbase

struct EaseTests {
    @Test func endpointsAreExactAndTheCurveIsMonotone() {
        #expect(Ease.inOut(0) == 0 && Ease.inOut(1) == 1)
        #expect(Ease.inOut(-3) == 0 && Ease.inOut(7) == 1)
        #expect(abs(Ease.inOut(0.5) - 0.5) < 1e-12)
        var last = 0.0
        for k in 1...1000 {
            let v = Ease.inOut(Double(k) / 1000)
            #expect(v >= last)
            last = v
        }
    }

    @Test(arguments: [0.5, 1.0, 4.0, 40.0, 667.0])
    func originWeightRunsFromZeroToOneMonotonically(ratio: Double) {
        #expect(FrameCamera.originWeight(0, zoomRatio: ratio) == 0)
        #expect(FrameCamera.originWeight(1, zoomRatio: ratio) == 1)
        var last = 0.0
        for k in 1...1000 {
            let w = Double(k) / 1000
            let u = FrameCamera.originWeight(w, zoomRatio: ratio)
            #expect(u >= last && u >= w && u <= 1)
            last = u
            // The target's on-screen offset shrinks exactly as 1 − w while
            // zooming in: (1 − u)·r^w = 1 − w.
            if ratio > 1 {
                #expect(abs((1 - u) * Foundation.pow(ratio, w) - (1 - w)) < 1e-9)
            }
        }
    }
}

struct FrameCameraTests {
    let a = BodyID(1), b = BodyID(5), c = BodyID(6)
    let start = Camera(center: Vec2(10, -4), scale: 0.5)
    let target = Camera(center: .zero, scale: 8)

    private func weight(_ mix: [FramePart], _ id: BodyID) -> Double {
        mix.filter { $0.body == id }.reduce(0) { $0 + $1.weight }
    }

    @Test func switchStartsWhereItWasAndEndsOnTheTarget() {
        var f = FrameCamera(frame: a, camera: start)
        #expect(f.mix == [FramePart(body: a, weight: 1)])
        f.switchTo(b, camera: target, duration: 0.7)
        #expect(f.frame == b)
        f.advance(to: 100)                        // first frame of the switch
        #expect(f.camera == start)
        #expect(weight(f.mix, a) == 1 && weight(f.mix, b) == 0)
        for k in 1..<70 {
            f.advance(to: 100 + Double(k) / 100)
            let total = f.mix.reduce(0) { $0 + $1.weight }
            #expect(abs(total - 1) < 1e-12)
            #expect(f.mix.allSatisfy { $0.weight >= 0 && $0.weight <= 1 })
            #expect(f.camera.scale >= start.scale && f.camera.scale <= target.scale)
        }
        f.advance(to: 100.7)
        #expect(!f.isSwitching)
        #expect(f.camera == target)
        #expect(f.mix == [FramePart(body: b, weight: 1)])
    }

    @Test func interruptedSwitchContinuesFromTheMix() {
        var f = FrameCamera(frame: a, camera: start)
        f.switchTo(b, camera: target, duration: 1)
        f.advance(to: 0)
        f.advance(to: 0.4)
        let mixBefore = f.mix, cameraBefore = f.camera
        #expect(mixBefore.count == 2)
        f.switchTo(c, camera: Camera(center: .zero, scale: 20), duration: 1)
        f.advance(to: 0.41)                       // the new switch's first frame
        #expect(f.camera == cameraBefore)
        #expect(weight(f.mix, a) == weight(mixBefore, a) && weight(f.mix, b) == weight(mixBefore, b))
        #expect(weight(f.mix, c) == 0)
        f.advance(to: 1.41)
        #expect(f.mix == [FramePart(body: c, weight: 1)])
    }

    @Test func panDuringASwitchKeepsEasingOffsetByThePan() {
        var f = FrameCamera(frame: a, camera: start)
        f.switchTo(b, camera: target, duration: 1)
        f.advance(to: 0)
        f.advance(to: 0.5)
        let before = f.camera
        f.pan(byScreen: Vec2(40, 0))
        #expect(abs(f.camera.worldToScreen(.zero).x - before.worldToScreen(.zero).x - 40) < 1e-9)
        f.advance(to: 1)
        #expect(f.camera.scale == target.scale)
        // Ends on the target, moved by the pan's world distance.
        #expect(abs(f.camera.center.x - (target.center.x - 40 / before.scale)) < 1e-9)
        #expect(f.frame == b && !f.isSwitching)
    }

    @Test func pinchDuringASwitchTakesTheCameraButTheFrameStillArrives() {
        var f = FrameCamera(frame: a, camera: start)
        f.switchTo(b, camera: target, duration: 1)
        f.advance(to: 0)
        f.advance(to: 0.3)
        f.zoom(by: 1.5, about: .zero)
        let held = f.camera
        f.advance(to: 0.6)
        #expect(f.camera == held)
        #expect(weight(f.mix, b) > 0 && weight(f.mix, b) < 1)
        f.advance(to: 1)
        #expect(f.camera == held)
        #expect(f.mix == [FramePart(body: b, weight: 1)])
    }
}

struct EphemerisTests {
    @Test func matchesTheRealRunExactlyAndSkipsShips() throws {
        var world = DemoSystem.makeWorld()
        _ = try world.advance(steps: 50)
        var e = Ephemeris()
        for _ in 0..<8 { e.sync(to: world) }
        #expect(e.firstStep <= world.step)
        #expect(e.lastStep >= world.step + PreviewTuning.horizonSteps)
        let atlas = try #require(world.index(of: DemoSystem.atlas))
        let moon = try #require(world.index(of: DemoSystem.atlasMoon))
        let ship = try #require(world.index(of: DemoSystem.shipInner))
        #expect(!e.tracks(ship) && e.position(ship, at: world.step) == nil)
        // A ship's impulse doesn't move the planets: the real run, with one,
        // agrees bit for bit.
        var real = world
        try real.schedule(Impulse(shipID: DemoSystem.shipInner, deltaV: Vec2(3, 1), atStep: world.step + 10))
        for k in [1, 7, 500, 3_001, PreviewTuning.horizonSteps] {
            var w = real
            _ = try w.advance(steps: k)
            #expect(e.position(atlas, at: w.step) == w.bodies[atlas].position)
            #expect(e.position(moon, at: w.step) == w.bodies[moon].position)
        }
        #expect(e.position(atlas, at: e.lastStep + 1) == nil)
    }

    @Test func followsTheWorldAndRestartsWhenRewoundOutOfRange() throws {
        let initial = DemoSystem.makeWorld()
        var world = initial
        _ = try world.advance(steps: 2_000)
        var e = Ephemeris()
        e.sync(to: world)
        #expect(e.firstStep == world.step)
        // Rewound far back (before anything kept): starts over from that world.
        e.sync(to: initial)
        #expect(e.firstStep == initial.step)
        let atlas = try #require(initial.index(of: DemoSystem.atlas))
        var w = initial
        _ = try w.advance(steps: 100)
        #expect(e.position(atlas, at: 100) == w.bodies[atlas].position)
        // A different world at a covered step doesn't agree: starts over.
        let other = try World(bodies: [.massive(id: BodyID(1), position: Vec2(1, 2), mass: 1, radius: 1)], step: 100)
        e.sync(to: other)
        #expect(e.position(0, at: 100) == Vec2(1, 2))
    }
}

@MainActor
struct FrameSceneTests {
    /// The star's tide (the moon sits at ~0.3 of Atlas's Hill radius) makes
    /// the pair's separation swing between 8.87 and 9.67 units around the
    /// nominal 9.18 (±5.4 %, measured over 100 game s of the demo system);
    /// 8 % covers that with margin and is still far below the star-frame
    /// spread the trail test contrasts it with (> 5 orbit radii).
    static let moonTolerance = 0.08

    static func index(_ scene: SystemScene, _ id: BodyID) throws -> Int {
        try #require(scene.time.clock.world.index(of: id))
    }

    /// A body frame: the body is exactly at the screen centre on every frame,
    /// whatever the step fraction (jitter-free follow).
    @Test func frameBodyStaysExactlyCentred() throws {
        let scene = SystemSceneTests.makeScene()
        scene.update(10)
        scene.switchFrame(to: DemoSystem.atlas, animated: false)
        let atlas = try Self.index(scene, DemoSystem.atlas)
        let moon = try Self.index(scene, DemoSystem.atlasMoon)
        let scale = scene.viewCamera.scale
        var t = 10.0
        for k in 0..<240 {
            // Uneven frames (a 120 Hz display with jitter) and some 4× play.
            t += (k % 3 == 0 ? 1.3 : 0.85) / 120
            if k == 120 { scene.time.faster(); scene.time.faster() }
            scene.update(t)
            #expect(scene.screenPositionsForTesting[atlas] == .zero)
            // The moon circles it: its distance stays near the orbit radius.
            let r = scene.screenPositionsForTesting[moon].length / scale
            #expect(abs(r - DemoSystem.moonOrbitRadius) < Self.moonTolerance * DemoSystem.moonOrbitRadius)
        }
    }

    /// In Atlas's frame the moon's trail is a circle around Atlas; in the
    /// star frame the same samples sprawl along Atlas's orbit.
    @Test func trailsAreReExpressedInTheFrame() throws {
        let scene = SystemSceneTests.makeScene()
        scene.update(10)
        let moon = try Self.index(scene, DemoSystem.atlasMoon)
        let atlas = try Self.index(scene, DemoSystem.atlas)

        scene.renderForTesting()
        let starFrame = scene.trailScreenPointsForTesting[moon]
        let atlasScreen = scene.screenPositionsForTesting[atlas]
        let spread = starFrame.map { ($0 - atlasScreen).length / scene.viewCamera.scale }
        #expect((spread.max() ?? 0) > 5 * DemoSystem.moonOrbitRadius)

        scene.switchFrame(to: DemoSystem.atlas, animated: false)
        scene.renderForTesting()
        let points = scene.trailScreenPointsForTesting[moon]
        #expect(points.count > TrailRecorder.capacity / 2)
        let scale = scene.viewCamera.scale
        for p in points {
            #expect(abs(p.length / scale - DemoSystem.moonOrbitRadius) < Self.moonTolerance * DemoSystem.moonOrbitRadius)
        }
        // Atlas's own trail keeps its star-frame shape, ending at Atlas.
        let own = try #require(scene.trailScreenPointsForTesting[atlas].last)
        let reach = scene.time.clock.world.bodies[atlas].velocity.length / 120
            * Double(scene.trailRecorder.trails[atlas].sampleInterval) * 1.5
        #expect(own.length / scale <= reach)
    }

    /// A switch mid-motion: the first frame is the old view, positions move
    /// continuously, and the target eases monotonically to the centre.
    @Test func switchingFramesNeverJumps() throws {
        let scene = SystemSceneTests.makeScene()
        scene.update(10)
        scene.update(10 + 1.0 / 120)
        let atlas = try Self.index(scene, DemoSystem.atlas)
        let moon = try Self.index(scene, DemoSystem.atlasMoon)
        let before = scene.screenPositionsForTesting
        let trailsBefore = scene.trailScreenPointsForTesting

        scene.time.togglePause()            // freeze the sim: only the switch moves things
        scene.switchFrame(to: DemoSystem.atlas)
        var t = 10 + 2.0 / 120
        scene.update(t)
        for (p, q) in zip(scene.screenPositionsForTesting, before) { #expect((p - q).length < 1e-9) }
        for (p, q) in zip(scene.trailScreenPointsForTesting[moon], trailsBefore[moon]) {
            #expect((p - q).length < 1e-9)
        }

        var distance = scene.screenPositionsForTesting[atlas].length
        var previous = scene.screenPositionsForTesting
        let frames = Int(FrameTuning.switchSeconds * 120) + 2
        for _ in 0..<frames {
            t += 1.0 / 120
            scene.update(t)
            let now = scene.screenPositionsForTesting
            let d = now[atlas].length
            #expect(d <= distance + 1e-9)
            distance = d
            // Atlas and its moon (on screen throughout) never leap.
            for i in [atlas, moon] { #expect((now[i] - previous[i]).length < 40) }
            previous = now
        }
        #expect(!scene.frameCamera.isSwitching)
        #expect(scene.screenPositionsForTesting[atlas] == .zero)
        #expect(scene.frameID == DemoSystem.atlas)
    }

    @Test func doubleTapPicksAFrameAndEmptySpaceReturnsToTheStar() throws {
        let scene = SystemSceneTests.makeScene()
        scene.update(10)
        let atlas = try Self.index(scene, DemoSystem.atlas)
        scene.chooseFrame(at: scene.screenPositionsForTesting[atlas] + Vec2(2, 1))
        #expect(scene.frameID == DemoSystem.atlas)
        #expect(scene.selectedID == DemoSystem.atlas)
        scene.update(11)
        scene.update(11.8)
        #expect(scene.screenPositionsForTesting[atlas] == .zero)
        // A moon frame zooms closer than its planet's.
        let atlasScale = scene.viewCamera.scale
        scene.switchFrame(to: DemoSystem.atlasMoon)
        scene.update(12)
        scene.update(13)
        #expect(scene.viewCamera.scale > atlasScale)
        scene.chooseFrame(at: Vec2(1e5, 1e5))
        #expect(scene.frameID == scene.homeFrame)
        scene.update(14)
        scene.update(15)
        let star = try Self.index(scene, DemoSystem.star)
        #expect(scene.screenPositionsForTesting[star] == .zero)
    }

    /// Free camera: a pan in a body frame moves the view; the body stays
    /// fixed on screen where the pan left it.
    @Test func panInABodyFrameKeepsTheFrame() throws {
        #expect(!FrameTuning.panLeavesBodyFrame)
        let scene = SystemSceneTests.makeScene()
        scene.update(10)
        scene.switchFrame(to: DemoSystem.atlas, animated: false)
        let cam = scene.viewCamera
        var moved = cam
        moved.pan(byScreen: Vec2(60, -25))
        scene.setCameraForTesting(moved)
        let atlas = try Self.index(scene, DemoSystem.atlas)
        var t = 10.0
        for _ in 0..<30 {
            t += 1.0 / 120
            scene.update(t)
            let p = scene.screenPositionsForTesting[atlas]
            #expect(abs(p.x - 60) < 1e-9 && abs(p.y + 25) < 1e-9)
        }
        #expect(scene.frameID == DemoSystem.atlas)
    }

    /// The predicted path is drawn relative to the frame body's position at
    /// each predicted step.
    @Test func predictionIsReExpressedInAPlanetFrame() async throws {
        let scene = SystemSceneTests.makeScene()
        scene.update(10)
        scene.select(DemoSystem.shipInner)
        scene.switchFrame(to: DemoSystem.atlas, animated: false)
        scene.setCameraForTesting(Camera(center: .zero, scale: 0.25))   // Ship 1 is ≤ ~470 units from Atlas: on screen
        scene.time.togglePause()
        #expect(scene.impulse.begin(shipID: DemoSystem.shipInner, in: scene.time.clock.world))
        scene.impulse.move(to: Vec2(8, 0))   // a nudge: stays clear of everything
        var t = 10.0
        for _ in 0..<6 { t += 1.0 / 120; scene.update(t) }   // fills the ephemeris, submits the preview
        try await PreviewSchedulerTests.waitUntil("preview") { scene.impulse.scheduler.latest != nil }
        t += 1.0 / 120
        scene.update(t)

        let result = try #require(scene.impulse.scheduler.latest)
        let atlas = try Self.index(scene, DemoSystem.atlas)
        let e = scene.ephemerisForTesting
        let cam = scene.viewCamera
        let step = scene.time.clock.world.step
        let ship = try Self.index(scene, DemoSystem.shipInner)
        var expected: [Vec2] = [scene.screenPositionsForTesting[ship]]   // the path starts at the ship
        for (p, s) in zip(result.positions, result.steps) where s > step {
            let o = try #require(e.position(atlas, at: s))
            expected.append(cam.worldToScreen(p - o))
        }
        let dots = scene.predictionDotsForTesting
        #expect(dots.count > 20)
        // Every dot lies on the re-expressed polyline (within float noise).
        func distance(_ p: Vec2, _ a: Vec2, _ b: Vec2) -> Double {
            let d = b - a
            let len2 = d.x * d.x + d.y * d.y
            guard len2 > 0 else { return (p - a).length }
            let t = max(0, min(1, ((p - a).x * d.x + (p - a).y * d.y) / len2))
            return (p - (a + d * t)).length
        }
        var bad = 0
        for dot in dots {
            let near = zip(expected, expected.dropFirst()).contains { distance(dot, $0, $1) < 1e-6 }
            if !near { bad += 1 }
        }
        #expect(bad == 0)
    }
}

/// Regression (PR8 review P2): encounter markers sit on a path sample, not at
/// the event's exact step; in a moving frame they must be projected at the
/// sample's step, or the ring drifts off the drawn path.
@MainActor
struct FrameMarkerTests {
    /// A ship flying at a small pinned body; `offset` is its miss distance.
    static func result(offset: Double, sampleEvery: Int = 7) throws -> PreviewResult {
        let world = try World(bodies: [
            .massive(id: BodyID(1), position: .zero, mass: 1, radius: 1, pinned: true),
            .ship(id: BodyID(2), position: Vec2(30, offset), velocity: Vec2(-7.3, 0)),
        ])
        let request = PreviewRequest(world: world, keptInputs: [],
                                     candidate: Impulse(shipID: BodyID(2), deltaV: .zero, atStep: 0),
                                     revision: 0, horizonSteps: 1_200, sampleEvery: sampleEvery)
        return try PreviewResult.compute(request)
    }

    /// A frame whose origin slides along +x as the steps go by.
    static func origin(_ step: Int) -> Vec2 { Vec2(Double(step) * 0.05, 0) }
    static let cam = Camera(center: .zero, scale: 5)
    static func project(_ p: Vec2, _ step: Int) -> Vec2 { cam.worldToScreen(p - origin(step)) }

    static func draw(_ r: PreviewResult) -> PredictionRenderer {
        let renderer = PredictionRenderer()
        let head = project(r.positions[0], r.steps[0])
        renderer.update(path: .init(result: r, currentStep: r.steps[0], head: head), tether: nil,
                        viewSize: CGSize(width: 4000, height: 4000)) { project($0, $1) }
        return renderer
    }

    @Test(arguments: [(0.5, true), (2.5, false)])
    func markerLandsOnItsSampleBetweenSamples(offset: Double, collides: Bool) throws {
        let r = try Self.result(offset: offset)
        let kind: PreviewResult.Marker.Kind = collides ? .collision : .closestApproach
        let m = try #require(r.markers.first { $0.kind == kind })
        // The event falls between samples (else this test pins nothing)...
        #expect(m.step != m.sampleStep)
        // ...and the marker's position is exactly the sample at `sampleStep`.
        let k = try #require(r.steps.firstIndex(of: m.sampleStep))
        #expect(r.positions[k] == m.position)

        let renderer = Self.draw(r)
        let drawn = try #require(collides ? renderer.collisionMarkerPosition : renderer.approachMarkerPositions.first)
        let onPath = Self.project(r.positions[k], r.steps[k])   // a vertex of the drawn path
        #expect((drawn - onPath).length < 1e-9)
        // Projecting at the event step instead would visibly miss.
        #expect((Self.project(m.position, m.step) - onPath).length > 0.5)
    }
}

/// 0008: a frame switch while bodies move, and while rewinding or undoing in
/// the middle of it, never makes anything jump at either end.
@MainActor
struct FrameTransitionPolishTests {
    /// Largest frame-to-frame move of Atlas and its moon on screen while
    /// everything plays at 1× on 120 Hz frames (the existing switch test's
    /// 40 pt bound, in `switchingFramesNeverJumps`).
    static let maxLeap = 40.0

    @Test func switchWhileMovingThenRewindAndUndoMidTransition() throws {
        let scene = SystemSceneTests.makeScene()
        scene.update(10)
        let atlas = try FrameSceneTests.index(scene, DemoSystem.atlas)
        let moon = try FrameSceneTests.index(scene, DemoSystem.atlasMoon)
        let ship = try FrameSceneTests.index(scene, DemoSystem.shipInner)
        var t = 10.0
        func tick() { t += 1.0 / 120; scene.update(t) }
        for _ in 0..<10 { tick() }

        // The impulse goes in first, ~30 steps before the rewind starts:
        // undo must still find it at or behind the rewound step.
        try scene.time.commit(shipID: DemoSystem.shipInner, deltaV: Vec2(0.3, 0))
        let committedAt = scene.time.clock.world.step
        #expect(scene.time.clock.timeline.canUndo)
        for _ in 0..<20 { tick() }
        scene.switchFrame(to: DemoSystem.atlas)
        tick()
        var previous = scene.screenPositionsForTesting
        var leaps: [Double] = []
        var shipLeaps: [Double] = []
        func frame() {
            tick()
            let now = scene.screenPositionsForTesting
            for i in [atlas, moon] { leaps.append((now[i] - previous[i]).length) }
            shipLeaps.append((now[ship] - previous[ship]).length)
            previous = now
        }
        for _ in 0..<10 { frame() }                  // switching, bodies moving
        #expect(scene.frameCamera.isSwitching)

        scene.time.beginRewind()                     // rewind starts mid-transition
        for _ in 0..<5 { frame() }                   // ~20 steps back, still past the commit
        #expect(scene.time.clock.world.step > committedAt)
        let undoCount = scene.time.clock.undoCount
        let shipBefore = scene.screenPositionsForTesting[ship]
        scene.time.undo()                   // undo while the rewind is held
        #expect(scene.time.clock.undoCount == undoCount + 1)
        #expect(!scene.time.clock.timeline.canUndo)    // the impulse is gone
        tick()
        // The undo itself legitimately changes the ship's future; it must not
        // change where it is drawn this frame by more than the rewind moves it.
        #expect((scene.screenPositionsForTesting[ship] - shipBefore).length < Self.maxLeap * SimClock.rewindMultiplier)
        previous = scene.screenPositionsForTesting
        for _ in 0..<10 { frame() }
        scene.time.endRewind()                       // and ends mid-transition
        for _ in 0..<10 { frame() }
        #expect(scene.frameCamera.isSwitching)
        while scene.frameCamera.isSwitching { frame() }
        for _ in 0..<5 { frame() }

        #expect(scene.screenPositionsForTesting[atlas] == .zero)
        // 4× rewind moves bodies 4× further per frame than forward play.
        #expect((leaps.max() ?? 0) < Self.maxLeap * SimClock.rewindMultiplier)
        #expect((shipLeaps.max() ?? 0) < Self.maxLeap * SimClock.rewindMultiplier)
    }
}
