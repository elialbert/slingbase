import SlingCore
import Testing
@testable import Slingbase

struct SimClockTests {
    let dt = 1.0 / 120.0

    @Test func stepsAccumulateWholeSteps() {
        var clock = SimClock(dt: dt)
        // 60 Hz frames at 1x: two steps per frame on average, alpha stays in [0, 1).
        var total = 0
        for _ in 0..<600 {
            total += clock.steps(forRealDelta: 1.0 / 60.0)
            #expect(clock.alpha >= 0 && clock.alpha < 1)
        }
        // 10 s of frames ≈ 1200 steps (floating accumulation may leave one in the bucket).
        #expect(abs(total - 1200) <= 1)
    }

    @Test func catchUpIsCappedPerFrame() {
        var clock = SimClock(dt: dt)
        clock.maxFrameDelta = 10
        clock.maxStepsPerFrame = 8
        let n = clock.steps(forRealDelta: 5)
        #expect(n == 8)
        #expect(clock.alpha >= 0 && clock.alpha < 1)
        // The backlog was dropped, not queued: the next normal frame is normal.
        #expect(clock.steps(forRealDelta: 1.0 / 120.0) <= 2)
    }

    @Test func longGapCountsAsAtMostMaxFrameDelta() {
        // Coming back from minutes in the background: at most maxFrameDelta
        // of game time passes in one frame, so nothing jumps.
        var clock = SimClock(dt: dt)
        let n = clock.steps(forRealDelta: 300)
        #expect(n == Int((clock.maxFrameDelta / dt).rounded(.down)) || n == Int((clock.maxFrameDelta / dt).rounded()))
        #expect(n <= clock.maxStepsPerFrame)
    }

    @Test func pauseAndBadDeltasTakeNoSteps() {
        var clock = SimClock(dt: dt)
        _ = clock.steps(forRealDelta: 0.004)
        let alpha = clock.alpha
        clock.isPaused = true
        #expect(clock.steps(forRealDelta: 1) == 0)
        #expect(clock.alpha == alpha)
        clock.isPaused = false
        for bad in [0, -1, .nan, .infinity] { #expect(clock.steps(forRealDelta: bad) == 0) }
        #expect(clock.alpha == alpha)
    }

    @Test func timeScaleMultipliesSteps() {
        var clock = SimClock(dt: dt)
        clock.timeScale = 4
        var total = 0
        for _ in 0..<60 { total += clock.steps(forRealDelta: 1.0 / 60.0) }
        #expect(abs(total - 480) <= 1)
    }
}

struct InterpolationTests {
    @Test func endpointsAreExactlyTheStepStates() {
        let a = Vec2(0.1, -321.7), b = Vec2(1234.5678, 9.87654321)
        #expect(Interpolation.lerp(a, b, 0) == a)
        #expect(Interpolation.lerp(a, b, 1) == b)
        let mid = Interpolation.lerp(a, b, 0.5)
        #expect(abs(mid.x - (a.x + b.x) / 2) < 1e-9 && abs(mid.y - (a.y + b.y) / 2) < 1e-9)
    }

    @MainActor
    @Test func driverDisplaysPreviousAndCurrentStep() {
        let driver = SimDriver(world: DemoSystem.makeWorld(), trailSeconds: { _ in 0 })
        driver.advance(steps: 3)
        var before = driver.world
        // One step's worth of display time minus a bit: exactly one step, alpha near 1.
        driver.advance(realDelta: driver.world.config.dt * 1.5)
        #expect(driver.step == before.step + 1)
        let current = driver.world
        _ = try? before.advance(steps: 1)
        #expect(current == before) // the driver steps the engine exactly, nothing else
        for i in current.bodies.indices {
            let prev = driver.previousPositions[i]
            let p = driver.displayPosition(i)
            let expected = Interpolation.lerp(prev, current.bodies[i].position, driver.alpha)
            #expect(p == expected)
        }
        #expect(abs(driver.alpha - 0.5) < 1e-9)
    }
}

struct TrailBufferTests {
    @Test func keepsTheNewestSamplesInOrder() {
        var t = TrailBuffer(capacity: 4, sampleInterval: 1)
        #expect(t.count == 0 && t.last == nil)
        for i in 0..<10 { t.append(Vec2(Double(i), 0)) }
        #expect(t.count == 4)
        #expect((0..<4).map { t[$0].x } == [6, 7, 8, 9])
        #expect(t.last == Vec2(9, 0))
        t.removeAll()
        #expect(t.count == 0)
    }

    @Test func intervalCoversTheRequestedTime() {
        let t = TrailBuffer(covering: 12, stepsPerSecond: 120, capacity: 96)
        #expect(t.sampleInterval == 15)
        #expect(TrailBuffer(covering: 0.001, stepsPerSecond: 120, capacity: 96).sampleInterval == 1)
    }

    @MainActor
    @Test func driverTrailsAreBoundedAndEndAtTheBody() {
        let driver = SimDriver.demo()
        for (i, trail) in driver.trails.enumerated() {
            #expect(trail.count <= SimDriver.trailCapacity)
            if let last = trail.last {
                // The newest sample is at most one interval old: within that
                // many steps of travel of the current position.
                let b = driver.world.bodies[i]
                let reach = b.velocity.length * driver.world.config.dt * Double(trail.sampleInterval) * 1.5 + 1e-9
                #expect((last - b.position).length <= reach)
            }
        }
        // Prewarm filled the trails of everything that has one.
        let withTrails = DemoSystem.looks.filter { $0.trailSeconds > 0 }.count
        #expect(driver.trails.filter { $0.count == SimDriver.trailCapacity }.count == withTrails)
    }
}
