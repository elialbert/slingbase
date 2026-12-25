import SlingCore
import Testing
@testable import CyclerCore

/// Logs timing only; never gates (debug builds and shared CI machines vary).
/// For the numbers that count: `swift test -c release -Xswiftc -enable-testing`.
struct BenchmarkTests {
    /// Ten probes, three stations and a comet in the system.
    static func busy() throws -> CyclerSession {
        var s = CyclerSession()
        s.state.stage = Cycler.builderStage - 1
        s.advance(steps: Int(Comet(number: 0, config: s.state.config, system: .classic).periapsisTime / dt) - 600)
        _ = try s.putStation(.gate, radius: 240, angle: 0.9)
        _ = try s.putStation(.relay, radius: 240, angle: 0.6)
        _ = try s.putStation(.relay, radius: 300, angle: 3)
        // On circles through the belts and between, never near enough a planet to be lost.
        for k in 0..<10 { try s.put(radius: 100 + 12 * Double(k), angle: 1.7 * Double(k)) }
        s.advance(steps: 1)
        return s
    }

    @Test func aStepAndAPreview() throws {
        let start = try Self.busy(), clock = ContinuousClock(), steps = 1200
        #expect(start.state.probes.count == 10)
        #expect(start.state.stations.count == 3)
        #expect(Comet.present(at: Double(start.step) * dt, config: start.state.config, system: .classic) != nil)
        var step = Duration.seconds(1e6), preview = step, reading = step
        for _ in 0..<7 {
            var s = start
            step = min(step, clock.measure { s.advance(steps: steps) } / steps)
            #expect(s.state.probes.count == 10)
            var ahead = try #require(start.predictor(probe: start.state.probes[5].id)), road: PredictedPath?
            preview = min(preview, try clock.measure { road = try ahead.run() })
            let path = try #require(road)
            #expect(path.steps.last == start.step + 10_800)
            var read: PathReading?
            reading = min(reading, clock.measure { read = start.state.readPath(path) })
            #expect(read != nil)
        }
        print("benchmark: a step with 10 probes, 3 stations and a comet: \(step)")
        print("benchmark: a 90 s preview (10 800 steps) with a gate: \(preview); reading it: \(reading)")
    }
}
