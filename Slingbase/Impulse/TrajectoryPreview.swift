import SlingCore

/// Horizon and sampling of the live preview. Every tuning constant for it
/// lives here.
enum PreviewTuning {
    /// Steps predicted ahead: 120 game seconds at 120 steps/s (0009: up
    /// from 60 for the bigger system). Long enough to see a transfer from
    /// the inner ship's orbit out to Atlas (~35 s) or from the outer ship's
    /// orbit out to Rime (~120 s). Previews run without the asteroid belt
    /// (it can't affect a ship); in a Release build the demo system then
    /// predicts this in ~2–4 ms; Debug builds are ~100× slower, so a Debug
    /// preview trails the finger.
    static let horizonSteps = 14_400
    /// One sample every this many steps (1/20 game s): 2 401 samples, smooth
    /// enough for a close moon flyby at full zoom.
    static let sampleEvery = 6

    /// While the world runs, an aimed impulse applies a little ahead of the
    /// step its preview starts from, so the preview on screen stays exactly
    /// what a release would commit while the next one computes. The lead is
    /// `leadLatencyFactor ×` the measured preview latency plus a frame,
    /// clamped to these bounds (real seconds; paused: no lead). The impulse
    /// therefore lands at most `maxLeadSeconds` after the finger lifts.
    static let minLeadSeconds = 1.0 / 30
    static let maxLeadSeconds = 0.25
    static let leadLatencyFactor = 2.0

    /// Lead in steps for a preview latency of `latency` real seconds at
    /// `stepsPerRealSecond` (0 when paused).
    static func leadSteps(latency: Double, stepsPerRealSecond: Double) -> Int {
        guard stepsPerRealSecond > 0, latency.isFinite else { return 0 }
        let seconds = min(max(leadLatencyFactor * latency + 1.0 / 120, minLeadSeconds), maxLeadSeconds)
        return Int((seconds * stepsPerRealSecond).rounded(.up))
    }
}

/// One preview to compute: a copy of the world, the inputs a commit now
/// would keep, and the candidate impulse. `Sendable`, so it can go to a
/// background task; the authoritative world is never touched.
struct PreviewRequest: Equatable, Sendable {
    let world: World
    let keptInputs: [Impulse]
    let candidate: Impulse
    /// `SimClock.revision` when the request was made (rewind/undo bump it).
    let revision: Int
    /// `SimClock.inputVersion` when the request was made (commit/undo bump it).
    var inputVersion = 0
    var horizonSteps = PreviewTuning.horizonSteps
    var sampleEvery = PreviewTuning.sampleEvery

    var shipID: BodyID { candidate.shipID }
    /// The step the prediction starts from (the world's step).
    var step: Int { world.step }

    /// What identifies this request's outcome without comparing worlds: within
    /// one clock revision, the world at a given step is fixed, so step +
    /// revision + inputs + candidate (+ sampling) pin the result.
    var key: PreviewKey {
        PreviewKey(candidate: candidate, keptInputs: keptInputs, revision: revision, inputVersion: inputVersion,
                   horizonSteps: horizonSteps, sampleEvery: sampleEvery)
    }

    /// Whether two requests would compute the same thing (cheap: no world compare).
    func sameWork(as other: PreviewRequest) -> Bool { key == other.key }
}

/// The full identity of a preview: application step, Δv, ship, the inputs it
/// assumed, the clock and input-log versions and the sampling.
struct PreviewKey: Equatable, Sendable {
    let candidate: Impulse
    let keptInputs: [Impulse]
    let revision: Int
    let inputVersion: Int
    let horizonSteps: Int
    let sampleEvery: Int
}

/// A computed preview: the ship's predicted path, cut where it crashes, plus
/// where its close encounters peak.
struct PreviewResult: Equatable, Sendable {
    struct Marker: Equatable, Sendable {
        enum Kind: Equatable, Sendable { case collision, closestApproach }
        let kind: Kind
        let body: BodyID
        /// The step the event happened at.
        let step: Int
        /// Where to draw it: a sample of the path, not the exact event point.
        let position: Vec2
        /// The step `position` was sampled at (a reference frame must be
        /// subtracted at this step, not at `step`, to land on the path).
        let sampleStep: Int
    }

    /// The request this preview was computed for.
    let key: PreviewKey
    var shipID: BodyID { key.candidate.shipID }
    var revision: Int { key.revision }
    /// The Δv this preview was computed for.
    var deltaV: Vec2 { key.candidate.deltaV }
    /// The step its impulse applies at (≥ `startStep`).
    var applyStep: Int { key.candidate.atStep }
    /// Step of each sample; the first is the request's step.
    let steps: [Int]
    /// The ship's predicted position at each of `steps`.
    let positions: [Vec2]
    let markers: [Marker]
    /// Spans of steps over which the ship is thrusting along this path (its
    /// burn in progress, burns already committed, and the candidate's own),
    /// ascending, cut at a crash. The renderer draws them brighter (0013).
    var burns: [Range<Int>] = []
    /// Closest points to each body the path passes through the zone of (0015),
    /// ascending by step. Empty for a path built without them.
    var approaches: [Approach] = []

    /// Whether the ship is thrusting during the step that starts at `step`.
    func isBurning(at step: Double) -> Bool {
        burns.contains { Double($0.lowerBound) <= step && step < Double($0.upperBound) }
    }

    var startStep: Int { steps.first ?? 0 }
    var horizonEnd: Int { steps.last ?? 0 }

    /// Runs the engine's `predict` (the same step function as the real run)
    /// on a copy of the request's world. Throws `CancellationError` when the
    /// task is cancelled mid-run.
    static func compute(_ r: PreviewRequest) throws -> PreviewResult {
        // Logged inputs are scheduled the way playback (`Timeline.run`) does:
        // one whose ship has already crashed is skipped, not an error, so it
        // can't abort the preview of another ship. One whose ship crashes
        // later is discarded by the engine at its step, as in playback.
        // Without particles (asteroids): the ship and every event come out
        // bit-identical (SlingCore pins it), at a fraction of the cost.
        var start = r.world.withoutParticles()
        for impulse in r.keptInputs { try? start.schedule(impulse) }
        // The massive bodies are tracked too, for the closest-approach search.
        let massive = r.world.bodies.indices.filter { r.world.bodies[$0].kind == .massive }
        let p = try World.predict(from: start, extraInputs: [r.candidate],
                                  steps: r.horizonSteps, sampleEvery: r.sampleEvery,
                                  tracking: [r.shipID] + massive.map { r.world.bodies[$0].id })
        var steps = p.sampleSteps
        var positions = p.track(r.shipID)?.positions ?? []
        var markers: [Marker] = []

        /// The sample nearest `step`: its step and position.
        func sample(near step: Int) -> (step: Int, position: Vec2)? {
            guard !steps.isEmpty else { return nil }
            let k = min(max(0, (step - steps[0] + r.sampleEvery / 2) / r.sampleEvery), steps.count - 1)
            return (steps[k], positions[k])
        }

        var crashStep: Int?
        for event in p.events {
            switch event.kind {
            case let .collision(body, with) where body == r.shipID && crashStep == nil:
                crashStep = event.step
                // After the crash the ship rides its host: end the path at the
                // first sample at or after contact, which is on the surface.
                let keep = min(steps.count, (event.step - steps[0] + r.sampleEvery - 1) / r.sampleEvery + 1)
                steps.removeSubrange(keep...)
                positions.removeSubrange(keep...)
                if let last = positions.last, let lastStep = steps.last {
                    markers.append(Marker(kind: .collision, body: with, step: event.step, position: last,
                                          sampleStep: lastStep))
                }
            case let .closestApproach(ship, body, _) where ship == r.shipID && crashStep == nil:
                if let at = sample(near: event.step) {
                    markers.append(Marker(kind: .closestApproach, body: body, step: event.step, position: at.position,
                                          sampleStep: at.step))
                }
            default:
                break
            }
        }
        // Thrust spans, from the same inputs the run used; a crash ends a burn.
        let dt = r.world.config.dt
        var burns: [Range<Int>] = []
        if let active = r.world.activeBurn(for: r.shipID) { burns.append(r.world.step..<active.endStep) }
        for impulse in r.keptInputs + [r.candidate] where impulse.shipID == r.shipID && impulse.isBurn {
            burns.append(impulse.atStep..<impulse.endStep(dt: dt))
        }
        let cut = crashStep ?? Int.max
        burns = burns.compactMap { $0.lowerBound < cut ? $0.lowerBound..<min($0.upperBound, cut) : nil }
            .filter { !$0.isEmpty }
            .sorted { $0.lowerBound < $1.lowerBound }
        // Closest approaches over the (crash-truncated) path.
        let subjects = zip(massive, p.tracks.dropFirst()).map { index, track in
            ClosestApproach.Subject(id: track.id, zone: ClosestApproach.zoneRadius(ofBodyAt: index, in: r.world),
                                    positions: track.positions)
        }
        let approaches = ClosestApproach.find(steps: steps, ship: positions, subjects: subjects)
        return PreviewResult(key: r.key, steps: steps, positions: positions, markers: markers, burns: burns,
                             approaches: approaches)
    }
}

/// Runs previews off the main thread, newest wins.
///
/// At most one computation is in flight. A request made while one runs waits
/// in a single pending slot; a newer request replaces it, so superseded
/// requests are dropped without being computed. The in-flight run is not
/// cancelled when superseded (it is at most a frame old, and cancelling on
/// every frame could starve the preview); it is cancelled, and its result
/// dropped, by `cancel()` (drag ended or abandoned).
@MainActor
final class PreviewScheduler {
    typealias Compute = @Sendable (PreviewRequest) throws -> PreviewResult

    /// The newest delivered result (nil until one lands, and after `cancel`).
    private(set) var latest: PreviewResult?
    /// Called on the main actor whenever `latest` changes.
    var onResult: ((PreviewResult) -> Void)?

    private let compute: Compute
    private var inFlight: Task<PreviewResult, any Error>?
    private var pending: PreviewRequest?
    private var lastSubmitted: PreviewRequest?
    /// Bumped by `cancel()`: results from an older epoch are discarded.
    private var epoch = 0

    /// Smoothed real time from submitting a run to its result landing
    /// (seconds), for sizing the impulse lead. Starts at one 120 Hz frame.
    private(set) var latency = 1.0 / 120

    /// Counters, for tests and the debug overlay.
    private(set) var computedCount = 0
    private(set) var droppedCount = 0

    init(compute: @escaping Compute = PreviewResult.compute) {
        self.compute = compute
    }

    var isBusy: Bool { inFlight != nil }

    /// Asks for a preview. A request identical to the last one submitted is
    /// ignored (paused with a still finger costs nothing).
    func submit(_ request: PreviewRequest) {
        if let last = lastSubmitted, last.sameWork(as: request) { return }
        lastSubmitted = request
        if inFlight == nil {
            start(request)
        } else {
            if pending != nil { droppedCount += 1 }
            pending = request
        }
    }

    /// Drops everything: the pending request, the in-flight run (cancelled;
    /// its result will not be delivered) and the latest result.
    func cancel() {
        epoch &+= 1
        inFlight?.cancel()
        inFlight = nil
        if pending != nil { droppedCount += 1 }
        pending = nil
        lastSubmitted = nil
        latest = nil
    }

    private func start(_ request: PreviewRequest) {
        let compute = self.compute
        let myEpoch = epoch
        // The engine run happens off the main actor; `cancel()` cancels it
        // directly (a detached task doesn't inherit its parent's cancellation).
        let work = Task.detached(priority: .userInitiated) { try compute(request) }
        inFlight = work
        let started = ContinuousClock.now
        Task { [weak self] in
            let outcome = try? await work.value
            let elapsed = ContinuousClock.now - started
            self?.finish(outcome, epoch: myEpoch, elapsed: elapsed)
        }
    }

    private func finish(_ result: PreviewResult?, epoch finished: Int, elapsed: Duration) {
        guard finished == epoch else { return }  // cancelled meanwhile
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) * 1e-18
        latency += (seconds - latency) * 0.25
        inFlight = nil
        if let result {
            computedCount += 1
            latest = result
            onResult?(result)
        }
        if let next = pending {
            pending = nil
            start(next)
        }
    }
}
