import SlingCore

/// Horizon and sampling of the live preview. Every tuning constant for it
/// lives here.
enum PreviewTuning {
    /// Steps predicted ahead: 60 game seconds at 120 steps/s. Long enough to
    /// see a transfer from the inner ship's orbit out to Atlas (~35 s) or most
    /// of the outer ship's orbit (~76 s). In a Release build the demo system
    /// predicts this in ~1–2 ms; Debug builds are ~100× slower, so a Debug
    /// preview trails the finger.
    static let horizonSteps = 7_200
    /// One sample every this many steps (1/30 game s): 1 801 samples, smooth
    /// enough for a close moon flyby at full zoom.
    static let sampleEvery = 4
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
    var horizonSteps = PreviewTuning.horizonSteps
    var sampleEvery = PreviewTuning.sampleEvery

    var shipID: BodyID { candidate.shipID }
    var step: Int { candidate.atStep }

    /// What identifies this request's outcome without comparing worlds: within
    /// one clock revision, the world at a given step is fixed, so step +
    /// revision + inputs + candidate (+ sampling) pin the result.
    var key: PreviewKey {
        PreviewKey(candidate: candidate, keptInputs: keptInputs, revision: revision,
                   horizonSteps: horizonSteps, sampleEvery: sampleEvery)
    }

    /// Whether two requests would compute the same thing (cheap: no world compare).
    func sameWork(as other: PreviewRequest) -> Bool { key == other.key }
}

/// The full identity of a preview: application step, Δv, ship, the inputs it
/// assumed, the clock revision and the sampling. A preview is valid for a
/// drag only when its key equals the key of the request the drag makes now.
struct PreviewKey: Equatable, Sendable {
    let candidate: Impulse
    let keptInputs: [Impulse]
    let revision: Int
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
        let step: Int
        let position: Vec2
    }

    /// The request this preview was computed for.
    let key: PreviewKey
    var shipID: BodyID { key.candidate.shipID }
    var revision: Int { key.revision }
    /// The Δv this preview was computed for.
    var deltaV: Vec2 { key.candidate.deltaV }
    /// Step of each sample; the first is the request's step.
    let steps: [Int]
    /// The ship's predicted position at each of `steps`.
    let positions: [Vec2]
    let markers: [Marker]

    var startStep: Int { steps.first ?? 0 }
    var horizonEnd: Int { steps.last ?? 0 }

    /// Runs the engine's `predict` (the same step function as the real run)
    /// on a copy of the request's world. Throws `CancellationError` when the
    /// task is cancelled mid-run.
    static func compute(_ r: PreviewRequest) throws -> PreviewResult {
        let p = try World.predict(from: r.world, extraInputs: r.keptInputs + [r.candidate],
                                  steps: r.horizonSteps, sampleEvery: r.sampleEvery, tracking: [r.shipID])
        var steps = p.sampleSteps
        var positions = p.track(r.shipID)?.positions ?? []
        var markers: [Marker] = []

        func position(at step: Int) -> Vec2? {
            guard !steps.isEmpty else { return nil }
            let k = min(max(0, (step - steps[0] + r.sampleEvery / 2) / r.sampleEvery), steps.count - 1)
            return positions[k]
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
                if let last = positions.last {
                    markers.append(Marker(kind: .collision, body: with, step: event.step, position: last))
                }
            case let .closestApproach(ship, body, _) where ship == r.shipID && crashStep == nil:
                if let at = position(at: event.step) {
                    markers.append(Marker(kind: .closestApproach, body: body, step: event.step, position: at))
                }
            default:
                break
            }
        }
        return PreviewResult(key: r.key, steps: steps, positions: positions, markers: markers)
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
        Task { [weak self] in
            let outcome = try? await work.value
            self?.finish(outcome, epoch: myEpoch)
        }
    }

    private func finish(_ result: PreviewResult?, epoch finished: Int) {
        guard finished == epoch else { return }  // cancelled meanwhile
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
