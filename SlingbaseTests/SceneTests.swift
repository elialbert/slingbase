import SlingCore
import SpriteKit
import Testing
@testable import Slingbase

struct HitTestTests {
    let planet = HitTest.Target(id: BodyID(2), position: Vec2(0, 0), radius: 20)
    let moon = HitTest.Target(id: BodyID(6), position: Vec2(30, 0), radius: 3)
    let ship = HitTest.Target(id: BodyID(10), position: Vec2(-200, 100), radius: 5)

    @Test func tapOnObjectSelectsIt() {
        #expect(HitTest.pick(Vec2(5, 5), among: [planet, moon, ship]) == BodyID(2))
        #expect(HitTest.pick(Vec2(-200, 100), among: [planet, moon, ship]) == BodyID(10))
    }

    @Test func generousRadiusAroundSmallObjects() {
        // 20 pt from a 5 pt marker's edge still counts; 30 pt doesn't.
        #expect(HitTest.pick(Vec2(-200 + 25, 100), among: [ship]) == BodyID(10))
        #expect(HitTest.pick(Vec2(-200 + 35 + 1, 100), among: [ship]) == nil)
    }

    @Test func nearestEdgeWinsAndOverlapPrefersTheSmaller() {
        // Between the planet's edge (20) and the moon (27…33): closer to the moon's edge.
        #expect(HitTest.pick(Vec2(26, 0), among: [planet, moon]) == BodyID(6))
        // Both overlap the tap: the smaller (moon) stays selectable.
        let moonInside = HitTest.Target(id: BodyID(6), position: Vec2(10, 0), radius: 3)
        #expect(HitTest.pick(Vec2(10, 0), among: [planet, moonInside]) == BodyID(6))
    }

    @Test func emptySpaceSelectsNothing() {
        #expect(HitTest.pick(Vec2(500, 500), among: [planet, moon, ship]) == nil)
        #expect(HitTest.pick(Vec2(0, 0), among: []) == nil)
    }
}

@MainActor
struct SystemSceneTests {
    static func makeScene() -> SystemScene {
        let start = DemoSystem.prewarmed()
        let time = TimeControlsModel(clock: SimClock(timeline: Timeline(initial: start.world)))
        return SystemScene(time: time, trails: start.trails)
    }

    @Test func sceneBuildsAndTapSelects() throws {
        let scene = Self.makeScene()
        #expect(scene.size.width > 0 && scene.size.height > 0)
        scene.renderForTesting()
        let positions = scene.screenPositionsForTesting
        let world = scene.time.clock.world
        let i = try #require(world.index(of: DemoSystem.shipInner))
        var changes: [BodyID?] = []
        scene.onSelectionChange = { changes.append($0) }
        scene.select(at: positions[i] + Vec2(3, -2))
        #expect(scene.selectedID == DemoSystem.shipInner)
        scene.select(at: Vec2(1e5, 1e5))
        #expect(scene.selectedID == nil)
        #expect(changes == [DemoSystem.shipInner, nil])
    }

    @Test func scenePlacesBodiesThroughTheCamera() {
        let scene = Self.makeScene()
        scene.update(10)
        scene.update(10 + 2.5 / 120)    // mid-step, so interpolation is exercised
        let cam = Camera(center: Vec2(50, -20), scale: 2)
        scene.setCameraForTesting(cam)
        scene.renderForTesting()
        let clock = scene.time.clock
        #expect(abs(clock.alpha - 0.5) < 1e-6)
        for i in clock.world.bodies.indices {
            #expect(scene.screenPositionsForTesting[i] == cam.worldToScreen(SystemScene.displayPosition(i, clock)))
        }
    }

    @Test func longFrameGapCancelsInertiaWithoutMoving() {
        let scene = Self.makeScene()
        let cam = Camera(center: Vec2(10, 10), scale: 1)
        scene.update(50)
        scene.setCameraForTesting(cam)
        scene.setPanVelocityForTesting(Vec2(800, -300))
        scene.update(50 + 120)          // two minutes in the background
        #expect(scene.viewCamera == cam)
        scene.update(50 + 120 + 1.0 / 60)
        #expect(scene.viewCamera == cam) // inertia is gone, not deferred
        // Control: on a normal frame inertia does move the camera.
        scene.setPanVelocityForTesting(Vec2(800, -300))
        scene.update(50 + 120 + 2.0 / 60)
        #expect(scene.viewCamera != cam)
    }

    @Test func updateAdvancesTheSimAndCapsCatchUp() {
        let scene = Self.makeScene()
        let start = scene.time.clock.world.step
        scene.update(1000)
        #expect(scene.time.clock.world.step == start) // first frame only sets the clock
        // 2.5 steps of display time: two whole steps, half a step left over.
        scene.update(1000 + 2.5 / 120)
        #expect(scene.time.clock.world.step - start == 2)
        // Ten minutes "in the background": one clamped frame's worth, no explosion.
        let before = scene.time.clock.world.step
        scene.update(1000 + 600)
        let taken = scene.time.clock.world.step - before
        #expect(taken <= Int(SimClock.maxFrameSeconds * 120) + 1)
        #expect(taken <= SimClock.maxStepsPerFrame)
        #expect(scene.time.clock.world.bodies.allSatisfy { $0.position.x.isFinite && $0.position.y.isFinite })
    }
}
