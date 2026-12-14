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

    /// The preview shown last when an impulse was committed, and when; the
    /// scene lets it fade out so the release doesn't snap.
    @ObservationIgnored private(set) var afterglow: (result: PreviewResult, since: TimeInterval)?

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
        guard let drag else { return }
        let base = clock.previewBase
        guard Self.canThrust(drag.shipID, in: base.world) else { return }
        let candidate = Impulse(shipID: drag.shipID, deltaV: deltaV, atStep: base.world.step)
        scheduler.submit(PreviewRequest(world: base.world, keptInputs: base.inputs,
                                        candidate: candidate, revision: base.revision))
    }

    /// The preview to draw now: the newest result for this drag's ship and
    /// the clock's current revision (a rewind or undo makes older ones stale).
    func preview(for clock: SimClock) -> PreviewResult? {
        guard let drag, let latest = scheduler.latest,
              latest.shipID == drag.shipID, latest.revision == clock.revision else { return nil }
        return latest
    }

    /// The finger lifted: commits the impulse at the current step unless the
    /// drag ended inside the dead zone. Returns the committed Δv, if any.
    @discardableResult
    func end(time: TimeControlsModel, now: TimeInterval = 0) -> Vec2? {
        guard let drag else { return nil }
        let dv = deltaV
        let shown = preview(for: time.clock)
        self.drag = nil
        scheduler.cancel()
        guard dv != .zero else { return nil }
        do {
            try time.commit(shipID: drag.shipID, deltaV: dv)
        } catch {
            // The ship crashed mid-drag (or similar): nothing to commit.
            return nil
        }
        if let shown { afterglow = (shown, now) }
        onCommit()
        return dv
    }

    /// The drag was abandoned (gesture cancelled, second finger, selection
    /// lost). Commits nothing.
    func cancel() {
        drag = nil
        scheduler.cancel()
    }

    func clearAfterglow() { afterglow = nil }
}
