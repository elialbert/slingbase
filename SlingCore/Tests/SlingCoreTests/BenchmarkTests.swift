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
}
