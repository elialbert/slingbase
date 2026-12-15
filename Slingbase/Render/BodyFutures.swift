import Foundation
import SlingCore

/// Tuning for coasting future paths (0010). Every constant for them lives here.
enum FutureTuning {
    /// One sample every this many steps (1/10 game s). Coarser than the burn
    /// preview's: these paths are quiet context, and the renderer walks every
    /// sample each frame, for up to a dozen paths at once.
    static let sampleEvery = 12
    /// A cached path is rebuilt once the world is this many steps past its
    /// start (10 game s: the drawn horizon shrinks by under 9 % meanwhile).
    static let refreshSteps = 1_200
    /// Whether the show-all toggle includes moons (owner-may-flip: off, so a
    /// planet's moon doesn't crowd the planet's own path).
    static let showAllIncludesMoons = false
}

/// Runs a body's future-path preview: a ship's coast through the same
/// engine run as a burn preview; an asteroid's through a world holding only
/// the massive bodies and that one particle.
enum BodyFuturesCompute {
    static func compute(_ r: PreviewRequest) throws -> PreviewResult {
        guard r.world.body(r.shipID)?.isParticle == true else { return try PreviewResult.compute(r) }
        let start = r.world.withoutParticles(except: [r.shipID])
        let p = try World.predict(from: start, steps: r.horizonSteps, sampleEvery: r.sampleEvery, tracking: [r.shipID])
        return PreviewResult(key: r.key, steps: p.sampleSteps, positions: p.track(r.shipID)?.positions ?? [],
                             markers: [])
    }
}

/// The coasting future of any body, for drawing without planning a burn.
///
/// Massive bodies (planets, moons) read `Ephemeris`, which is exact for them
/// whatever the player does. Ships and asteroids are computed by the same
/// engine run as the burn preview, from a clone of the world with the inputs
/// already logged and no new impulse; each body has its own
/// `PreviewScheduler`, so none of this touches the burn preview's.
///
/// A computed path stays valid while the clock revision and input-log
/// version are unchanged (the future of a deterministic world from step s
/// is the same from any later step on it), so a path is recomputed only
/// when something was committed, undone or rewound, or once it is
/// `FutureTuning.refreshSteps` old: not every frame.
@MainActor
final class BodyFutures {
    private var schedulers: [BodyID: PreviewScheduler] = [:]
    private var massivePaths: [BodyID: PreviewResult] = [:]

    /// The paths to draw this frame for `ids` (ascending id order), refreshing
    /// as needed. Bodies with no path to show (crashed ships, an ephemeris
    /// that doesn't reach yet, a rewind in progress) are left out.
    func paths(for ids: [BodyID], clock: SimClock, ephemeris: Ephemeris) -> [(id: BodyID, result: PreviewResult)] {
        guard !clock.isRewinding else { return [] }
        let world = clock.world
        // Drop the work of bodies no longer wanted.
        for id in schedulers.keys where !ids.contains(id) {
            schedulers[id]?.cancel()
            schedulers[id] = nil
        }
        for id in massivePaths.keys where !ids.contains(id) { massivePaths[id] = nil }

        var out: [(BodyID, PreviewResult)] = []
        out.reserveCapacity(ids.count)
        for id in ids.sorted() {
            guard let i = world.index(of: id) else { continue }
            let body = world.bodies[i]
            if body.kind == .massive {
                if let r = massivePath(id, index: i, world: world, ephemeris: ephemeris) { out.append((id, r)) }
            } else if body.isParticle || ImpulseController.canThrust(id, in: world) {
                if let r = coastPath(id, clock: clock) { out.append((id, r)) }
            }
        }
        return out
    }

    // MARK: Massive bodies

    private func massivePath(_ id: BodyID, index: Int, world: World, ephemeris: Ephemeris) -> PreviewResult? {
        let now = world.step
        let end = now + PreviewTuning.horizonSteps
        if let cached = massivePaths[id], cached.startStep <= now, now - cached.startStep < FutureTuning.refreshSteps {
            // Rebuilt early only while it is short because the ephemeris
            // hadn't covered the horizon yet and now covers more.
            let complete = cached.horizonEnd >= cached.startStep + PreviewTuning.horizonSteps - FutureTuning.sampleEvery
            if complete || ephemeris.lastStep < cached.horizonEnd + FutureTuning.sampleEvery { return cached }
        }
        var steps: [Int] = []
        var positions: [Vec2] = []
        steps.reserveCapacity(PreviewTuning.horizonSteps / FutureTuning.sampleEvery + 1)
        positions.reserveCapacity(steps.capacity)
        var s = now
        while s <= end, let p = ephemeris.position(index, at: s) {
            steps.append(s)
            positions.append(p)
            s += FutureTuning.sampleEvery
        }
        guard steps.count > 1 else { return massivePaths[id] }
        let key = PreviewKey(candidate: Impulse(shipID: id, deltaV: .zero, atStep: now), keptInputs: [],
                             revision: 0, inputVersion: 0, horizonSteps: end - now,
                             sampleEvery: FutureTuning.sampleEvery)
        let r = PreviewResult(key: key, steps: steps, positions: positions, markers: [])
        massivePaths[id] = r
        return r
    }

    // MARK: Ships and asteroids

    private func coastPath(_ id: BodyID, clock: SimClock) -> PreviewResult? {
        let scheduler: PreviewScheduler
        if let s = schedulers[id] {
            scheduler = s
        } else {
            scheduler = PreviewScheduler(compute: { try BodyFuturesCompute.compute($0) })
            schedulers[id] = scheduler
        }
        let now = clock.world.step
        let latest = scheduler.latest.flatMap { Self.isDrawable($0, clock) ? $0 : nil }
        if !scheduler.isBusy, latest.map({ now - $0.startStep >= FutureTuning.refreshSteps }) ?? true {
            let base = clock.previewBase
            scheduler.submit(PreviewRequest(
                world: base.world, keptInputs: base.inputs,
                candidate: Impulse(shipID: id, deltaV: .zero, atStep: base.world.step),
                revision: base.revision, inputVersion: base.inputVersion,
                horizonSteps: PreviewTuning.horizonSteps, sampleEvery: FutureTuning.sampleEvery))
        }
        return latest
    }

    /// A result still describes the world's future: same clock revision and
    /// input log, and the world hasn't run backwards past its start.
    static func isDrawable(_ r: PreviewResult, _ clock: SimClock) -> Bool {
        r.revision == clock.revision && r.key.inputVersion == clock.inputVersion && r.startStep <= clock.world.step
    }

    /// Whether any ship or asteroid computation is running (tests).
    var isComputing: Bool { schedulers.values.contains { $0.isBusy } }
}
