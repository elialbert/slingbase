import Foundation
import SlingCore
@testable import CyclerCore

/// The numbers the web wrote (fixtures/cycler/golden.json; `golden.json` here
/// is a link to it, copied into the test bundle as a resource).
struct Golden: Decodable {
    /// An object of numbers, strings, flags, lists and more objects: for
    /// `config` and `constants`, which are looked up by name.
    indirect enum Value: Decodable, Equatable {
        case number(Double), string(String), flag(Bool), list([Value]), object([String: Value])

        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let v = try? c.decode(Bool.self) { self = .flag(v) }
            else if let v = try? c.decode(Double.self) { self = .number(v) }
            else if let v = try? c.decode(String.self) { self = .string(v) }
            else if let v = try? c.decode([Value].self) { self = .list(v) }
            else { self = .object(try c.decode([String: Value].self)) }
        }
        subscript(key: String) -> Value? { if case let .object(o) = self { o[key] } else { nil } }
    }

    struct Setup: Decodable {
        struct Placed: Decodable { let id: Int; let x, y, vx, vy, w: Double }
        let prng20261: [Double]
        let planetsAtStep0: [Placed]
        /// r, w, phase, radius, grade, cap.
        let rocks: [[Double]]
    }
    struct GoldenComet: Decodable { let n: Int; let t0, q, w, dir, grade, span: Double; let at3: [[Double]] }
    struct GoldenOrbit: Decodable { let a, e, peri, n, m0: Double }
    struct Deployed: Decodable { let state: [Double]; let orbit: GoldenOrbit; let snap: Int; let at: [[Double]] }
    struct GoldenLaunch: Decodable {
        let rel, dv: Double; let step: Int; let dir, spawn: [Double]; let everySecond: [[Double]]; let cargo, worth: Double
    }
    struct Gate: Decodable {
        struct GoldenStation: Decodable { let id: Int; let kind: String; let orbit: GoldenOrbit; let turn: Double }
        let stations: [GoldenStation]; let probe, fromStep: Int; let firedAtStep: [Int]; let delivered: Double
        let game, preview: [[Double]]
    }
    struct Game: Decodable {
        struct Throw: Decodable { let step: Int; let rel, dv: Double }
        struct Push: Decodable { let step, ship: Int; let dx, dy, dv, accel: Double }
        struct Minute: Decodable {
            struct GoldenProbe: Decodable { let id: Int; let cargo, worth: Double; let streak: Int; let brought: Double; let at: [Double] }
            let step: Int; let total, banked: Double; let slots, stage: Int; let flow, peak: Double; let comet: Int
            let probes: [GoldenProbe]; let oreLeft: Double
        }
        let script: [Throw]; let dirs: [[Double]]; let nudge: Push; let minutes: [Minute]; let events: [String: Int]
    }

    let config, constants: Value
    let setup: Setup
    let comets: [GoldenComet]
    let orbits: [Deployed]
    let launch: GoldenLaunch
    let gate: Gate
    let game: Game

    static func load() throws -> Golden {
        guard let url = Bundle.module.url(forResource: "golden", withExtension: "json") else { throw CocoaError(.fileNoSuchFile) }
        return try JSONDecoder().decode(Golden.self, from: Data(contentsOf: url))
    }
}
