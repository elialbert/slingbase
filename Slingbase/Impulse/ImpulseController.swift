import Foundation
import Observation
import SlingCore
import UIKit

/// The impulse interaction (vision §4, ticket 0004): with a ship selected, a
/// drag that starts on it aims a thrust, a live preview follows the finger,
/// and lifting the finger commits the impulse into the timeline's input log
/// (so undo and rewind cover it).
///
/// The impulse applies at the step the finger lifts. While dragging, each
/// frame asks for a fresh preview from the current step with the candidate
/// Δv, so the preview stays anchored to where the impulse will really apply,
/// whether the world is running or paused.
@MainActor @Observable
final class ImpulseController {
    static let styleDefaultsKey = "SBThrustStyle"

    /// Which gesture variant is active. Persisted.
    var style: ThrustStyle {
        didSet { defaults?.set(style.rawValue, forKey: Self.styleDefaultsKey) }
    }

    /// The drag in progress: which ship, and the finger's offset from where
    /// the drag started (screen points, y up).
    struct Drag: Equatable {
        let shipID: BodyID
        var offset: Vec2
    }

    private(set) var drag: Drag?

    @ObservationIgnored let scheduler: PreviewScheduler
    @ObservationIgnored private let defaults: UserDefaults?
    /// Played when an impulse is committed.
    @ObservationIgnored var onCommit: () -> Void

    /// The committed path, shown briefly after release so it doesn't snap
    /// away. Always the exact preview of the committed request (same step,
    /// Δv, inputs and revision), never an older one. `since` is the frame
    /// time it was first drawn (set by the scene).
    struct Afterglow {
        let result: PreviewResult
        var since: TimeInterval?
    }
    @ObservationIgnored private(set) var afterglow: Afterglow?
    /// The committed request whose preview is still being computed, if the
    /// exact one wasn't ready at release.
    @ObservationIgnored private var awaitedAfterglow: PreviewKey?

    init(defaults: UserDefaults? = .standard,
         scheduler: PreviewScheduler = PreviewScheduler(),
         onCommit: (() -> Void)? = nil) {
        self.defaults = defaults
        self.scheduler = scheduler
        style = defaults?.string(forKey: Self.styleDefaultsKey).flatMap(ThrustStyle.init(rawValue:))
            ?? ThrustStyle.defaultStyle
        if let onCommit {
            self.onCommit = onCommit
        } else {
            let haptic = UIImpactFeedbackGenerator(style: .light)
            self.onCommit = { haptic.impactOccurred() }
        }
        scheduler.onResult = { [weak self] in self?.received($0) }
    }

    private func received(_ result: PreviewResult) {
        guard drag == nil, let awaited = awaitedAfterglow, result.key == awaited else { return }
        awaitedAfterglow = nil
        afterglow = Afterglow(result: result)
    }

    /// The Δv the current drag would commit (zero when not dragging).
    var deltaV: Vec2 {
        guard let drag else { return .zero }
        return ThrustMapping.deltaV(forDrag: drag.offset, style: style)
    }

    /// Whether `id` can take an impulse in `world` (a ship that hasn't crashed).
    static func canThrust(_ id: BodyID, in world: World) -> Bool {
        guard let body = world.body(id) else { return false }
        return body.isShip && body.crash == nil
    }

    // MARK: Gesture

    /// Starts aiming for `shipID`. Returns false (nothing starts) if it can't
    /// take an impulse.
    @discardableResult
    func begin(shipID: BodyID, in world: World) -> Bool {
        guard Self.canThrust(shipID, in: world) else { return false }
        scheduler.cancel()
        afterglow = nil
        awaitedAfterglow = nil
        drag = Drag(shipID: shipID, offset: .zero)
        return true
    }

    /// The finger moved: `offset` is its displacement from the drag's start.
    func move(to offset: Vec2) {
        drag?.offset = offset
    }

    /// Once per frame while dragging: asks for a preview from the clock's
    /// current step. Identical requests (paused, finger still) are skipped.
    func frame(_ clock: SimClock) {
        if let request = request(for: clock) { scheduler.submit(request) }
    }

    /// The request a commit right now would correspond to: this drag's Δv,
    /// applied at the clock's current step, after the inputs a commit keeps.
    func request(for clock: SimClock) -> PreviewRequest? {
        guard let drag else { return nil }
        let base = clock.previewBase
        guard Self.canThrust(drag.shipID, in: base.world) else { return nil }
        let candidate = Impulse(shipID: drag.shipID, deltaV: deltaV, atStep: base.world.step)
        return PreviewRequest(world: base.world, keptInputs: base.inputs, candidate: candidate,
                              revision: base.revision)
    }

    /// The valid preview: computed for exactly the request a release now
    /// would commit (same step, Δv, inputs and revision). Nil while that one
    /// is still being computed.
    func preview(for clock: SimClock) -> PreviewResult? {
        guard let request = request(for: clock), let latest = scheduler.latest,
              latest.key == request.key else { return nil }
        return latest
    }

    /// What to draw while aiming: the valid preview, or else the newest one
    /// for this ship and revision while the current request computes (one
    /// frame behind the finger or the clock, normally). Display only: a
    /// release never commits or keeps this one.
    func displayPreview(for clock: SimClock) -> PreviewResult? {
        if let exact = preview(for: clock) { return exact }
        guard let drag, let latest = scheduler.latest, latest.shipID == drag.shipID,
              latest.revision == clock.revision, latest.startStep <= clock.world.step else { return nil }
        return latest
    }

    /// The finger lifted: commits the impulse at the current step unless the
    /// drag ended inside the dead zone. Returns the committed Δv, if any.
    ///
    /// What is committed is exactly `request(for:)`: the current Δv at the
    /// current step. The afterglow is that request's own preview: the valid
    /// one if it is ready, otherwise it is computed now and shown when it
    /// lands. A preview of an older step or vector is never kept.
    @discardableResult
    func end(time: TimeControlsModel) -> Vec2? {
        guard drag != nil else { return nil }
        let request = request(for: time.clock)
        let exact = preview(for: time.clock)
        drag = nil
        scheduler.cancel()
        guard let request, request.candidate.deltaV != .zero else { return nil }
        do {
            try time.commit(shipID: request.shipID, deltaV: request.candidate.deltaV)
        } catch {
            return nil
        }
        if let exact {
            afterglow = Afterglow(result: exact)
        } else {
            awaitedAfterglow = request.key
            scheduler.submit(request)
        }
        onCommit()
        return request.candidate.deltaV
    }

    /// The drag was abandoned (gesture cancelled, second finger, selection
    /// lost). Commits nothing.
    func cancel() {
        drag = nil
        awaitedAfterglow = nil
        scheduler.cancel()
    }

    /// The scene marks when it first drew the afterglow (its frame clock).
    func startAfterglow(at time: TimeInterval) {
        if afterglow?.since == nil { afterglow?.since = time }
    }

    func clearAfterglow() { afterglow = nil }
}
