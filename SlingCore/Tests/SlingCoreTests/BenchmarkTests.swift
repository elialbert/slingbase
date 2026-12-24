import Foundation
import Testing
@testable import SlingCore

/// Logs timing only; never gates (debug builds and shared CI machines vary).
struct BenchmarkTests {
    @Test func predictTenThousandStepsWithTenBodiesAndFourShips() throws {
        let config = Config.standard
        let star = Body.massive(id: BodyID(1), position: .zero, mass: 1000, radius: 4)
        var bodies = [star]
        for k in 0..<9 {
            let o = Scenario.circularOrbit(around: star, radius: 30 + 15 * Double(k), angle: Double(k), satelliteMass: 1, config: config)
            bodies.append(.massive(id: BodyID(2 + k), position: o.position, velocity: o.velocity, mass: 1, radius: 0.5))
        }
        for k in 0..<4 {
            let o = Scenario.circularOrbit(around: star, radius: 25 + 20 * Double(k), angle: -Double(k), config: config)
            bodies.append(.ship(id: BodyID(100 + k), position: o.position, velocity: o.velocity))
        }
        let world = try World(config: config, bodies: bodies)
        let ships = (0..<4).map { BodyID(100 + $0) }
        let clock = ContinuousClock()
        var prediction: Prediction?
        let elapsed = try clock.measure {
            prediction = try World.predict(from: world, steps: 10_000, sampleEvery: 10, tracking: ships)
        }
        #expect(prediction?.sampleSteps.count == 1001)
        print("benchmark: predict 10k steps, 10 massive + 4 ships: \(elapsed)")
    }

    /// 0017: planets on rails against the same planets integrated. The best of
    /// several alternating runs, so a busy machine hurts both alike.
    @Test func railedAgainstIntegratedPlanets() throws {
        let steps = 5_000
        let railed = try CyclerFixture.world(ships: 10), integrated = try CyclerFixture.world(ships: 10, onRails: false)
        let clock = ContinuousClock()
        var best = (railed: Duration.seconds(1e6), integrated: Duration.seconds(1e6))
        for _ in 0..<7 {
            var a = railed, b = integrated
            best.railed = min(best.railed, try clock.measure { try a.advance(steps: steps) })
            best.integrated = min(best.integrated, try clock.measure { try b.advance(steps: steps) })
            #expect(a.step == steps && b.step == steps)
        }
        print("benchmark: a step, star + 3 planets + 10 ships: on rails \(best.railed / steps), integrated \(best.integrated / steps)")
    }
}
