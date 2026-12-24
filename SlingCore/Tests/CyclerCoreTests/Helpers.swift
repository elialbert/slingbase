import Foundation
import SlingCore
import Testing
@testable import CyclerCore

let dt = Cycler.engine.dt

/// The classic system's other planets.
extension Cycler {
    static let dune = BodyID(3), atlas = BodyID(4)
}

extension Vec2 {
    init(angle: Double, length: Double = 1) { self.init(length * cos(angle), length * sin(angle)) }
}

extension CyclerSession {
    /// The direction `rel` radians round from where Tide is heading.
    func heading(_ rel: Double) -> Vec2 {
        let v = world.body(Cycler.tide)!.velocity
        return Vec2(angle: atan2(v.y, v.x) + rel)
    }

    mutating func launch(_ rel: Double, _ dv: Double, _ load: Load? = nil) throws {
        try commit(.launch(Launch(direction: heading(rel), dv: dv, load: load)))
    }

    /// Puts a probe straight onto a path, as if it had been flying for ages. By
    /// hand, so not in the log.
    @discardableResult
    mutating func put(_ position: Vec2, _ velocity: Vec2, load: Load = .light, cargo: Double = 0, worth: Double? = nil) throws -> BodyID {
        let id = state.nextID
        state.nextID = BodyID(id.rawValue + 1)
        world = try world.adding(.ship(id: id, position: position, velocity: velocity, radius: Cycler.probeRadius))
        var p = Probe(id: id, born: -1_000_000, load: load, config: state.config)
        p.cargo = cargo
        p.worth = worth ?? cargo
        state.probes.append(p)
        return id
    }

    /// Puts one on a circle round the star, `angle` round. `direction` 1: with the planets.
    @discardableResult
    mutating func put(radius r: Double, angle: Double, direction: Double = 1, load: Load = .light, cargo: Double = 0) throws -> BodyID {
        let v = (state.system.starMass / r).squareRoot() * direction
        return try put(Vec2(angle: angle, length: r), Vec2(-v * sin(angle), v * cos(angle)), load: load, cargo: cargo)
    }

    /// A seed put onto a circle and unfolded there.
    mutating func putStation(_ kind: SeedKind, radius: Double, angle: Double) throws -> Station {
        let id = try put(radius: radius, angle: angle, load: .seed(kind))
        advance(steps: 1)
        try commit(.deploy(id))
        advance(steps: 1)
        return try #require(state.stations.last)
    }

    /// Changes a probe by hand.
    mutating func edit(_ id: BodyID, _ change: (inout Probe) -> Void) { change(&state.probes[state.index(ofProbe: id)!]) }

    func distance(_ id: BodyID, to other: BodyID) -> Double { (world.body(id)!.position - world.body(other)!.position).length }
}

/// Bit for bit the same game.
func expectSame(_ a: CyclerSession, _ b: CyclerSession, sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(a.world == b.world, sourceLocation: sourceLocation)
    #expect(a.state == b.state, sourceLocation: sourceLocation)
}

/// Flies `session` along `path` and expects it at every sample still ahead, to the bit.
/// (A launch's first sample is before it leaves, so there it is only made.)
func expectFlown(_ path: PredictedPath, by session: inout CyclerSession, sourceLocation: SourceLocation = #_sourceLocation) {
    let id = path.probe.id
    for (step, position) in zip(path.steps, path.positions) where step >= session.step {
        session.advance(steps: step - session.step)
        if session.world.body(id) == nil, step == path.probe.born { continue }
        guard session.step == step, session.world.body(id)?.position == position else {
            Issue.record("off the path at step \(step): \(String(describing: session.world.body(id)?.position)), not \(position)", sourceLocation: sourceLocation)
            return
        }
    }
}

extension [CyclerEvent] {
    func contains(where match: (CyclerEvent) -> Bool, count: Int) -> Bool { self.count(where: match) == count }
    var kinds: [String: Int] { reduce(into: [:]) { $0[$1.kind, default: 0] += 1 } }
}

extension CyclerEvent {
    /// What the web calls it.
    var kind: String {
        switch self {
        case .skim: "skim"
        case .deliver: "deliver"
        case .slingshot: "slingshot"
        case .launch: "launch"
        case .deploy: "deploy"
        case .reclaim: "reclaim"
        case .gate: "gate"
        case .seedReady: "seed"
        case .attune: "attune"
        case .detune: "detune"
        case .stage: "stage"
        case .comet: "comet"
        case .lost: "lost"
        case .slot: "slot"
        // (not the web's)
        case .builderReady: "builder"
        case .convert: "convert"
        case .ringClosed: "ring"
        case .homeRing: "home"
        case .finished: "finished"
        }
    }
}
