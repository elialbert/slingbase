import Foundation
import Observation
import SlingCore
import UIKit

/// The impulse interaction (vision §4, ticket 0004): with a ship selected, a
/// drag that starts on it aims a thrust, a live preview follows the finger,
/// and lifting the finger commits the impulse into the timeline's input log
/// (so undo and rewind cover it).
///
/// What you see is what you get: each frame asks for a preview from the
/// current step with the impulse aimed a short lead ahead (none when paused;
/// `PreviewTuning`), and a preview is drawn only while the world hasn't
/// passed that step. Release commits exactly the drawn preview's impulse
/// (its Δv at its step), so the committed path equals the path on screen.
///
/// Since 0013 the committed impulse is a finite burn (`ThrustTuning`). A ship
/// takes one burn at a time: while its last committed burn is pending or
/// running, the preview aims the new burn at that burn's end and is shown
/// dimmed (`isBlocked`), and a release commits nothing.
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
    /// How a commit delivers its Δv: a finite burn by default; `.instant`
    /// gives the 0004 impulse.
    @ObservationIgnored var thrust: Impulse.Thrust = ThrustTuning.burn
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

    /// The Δv the finger asks for, before the fuel limit (zero when not dragging).
    var requestedDeltaV: Vec2 {
        guard let drag else { return .zero }
        return ThrustMapping.deltaV(forDrag: drag.offset, style: style)
    }

    /// The Δv the current drag would commit: the finger's, clamped to what the
    /// ship has left (0014). Zero when not dragging or out of fuel.
    func deltaV(for clock: SimClock) -> Vec2 {
        guard let drag else { return .zero }
        return deltaV(for: clock, ship: drag.shipID, offset: drag.offset)
    }

    private func deltaV(for clock: SimClock, ship: BodyID, offset: Vec2) -> Vec2 {
        FuelTuning.clamp(ThrustMapping.deltaV(forDrag: offset, style: style),
                         toRemaining: clock.timeline.fuelRemaining(for: ship))
    }

    /// The Δv a release would commit right now: the preview on screen when it
    /// is still valid (what `end` commits), else the finger's clamped Δv.
    /// Zero when a release would commit nothing.
    private func committableDeltaV(for clock: SimClock, drag: Drag) -> Vec2 {
        guard ThrustMapping.deltaV(forDrag: drag.offset, style: style) != .zero,
              deltaV(for: clock, ship: drag.shipID, offset: drag.offset) != .zero else { return .zero }
        if let shown = drawn.flatMap({ isValid($0, clock) ? $0 : nil }), shown.deltaV != .zero {
            return shown.deltaV
        }
        return deltaV(for: clock, ship: drag.shipID, offset: drag.offset)
    }

    /// The gauge for the ship being aimed: what is left and what a release
    /// spends (the same Δv `end` commits, not the finger's latest position).
    func fuelReadout(for clock: SimClock) -> FuelReadout? {
        guard let drag else { return nil }
        let committed = committableDeltaV(for: clock, drag: drag)
        var readout = clock.timeline.fuelReadout(for: drag.shipID)
        readout.spend = committed.length
        // Clamped when the burn takes everything left and the finger asked for more.
        readout.wanted = committed.length >= readout.remaining - FuelTuning.epsilon
            ? max(committed.length, requestedDeltaV.length) : committed.length
        return readout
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
        drawn = nil
        drag = Drag(shipID: shipID, offset: .zero)
        return true
    }

    /// The finger moved: `offset` is its displacement from the drag's start.
    func move(to offset: Vec2) {
        drag?.offset = offset
    }

    /// Once per frame while dragging: asks for a preview from the clock's
    /// current step. Identical requests (paused, finger still) are skipped.
    /// If the ship can no longer take an impulse (it crashed), the drag ends
    /// without committing.
    func frame(_ clock: SimClock) {
        guard let drag else { return }
        guard Self.canThrust(drag.shipID, in: clock.world) else {
            cancel()
            return
        }
        if let request = request(for: clock) { scheduler.submit(request) }
    }

    /// The request for this drag's current Δv, predicted from the clock's
    /// current step with the impulse applied `lead` steps ahead (default:
    /// `PreviewTuning`'s lead for the measured latency; none when paused),
    /// but never before the ship's last committed burn ends.
    func request(for clock: SimClock, lead: Int? = nil) -> PreviewRequest? {
        guard let drag else { return nil }
        let base = clock.previewBase
        guard Self.canThrust(drag.shipID, in: base.world) else { return nil }
        let running = !clock.isPaused && !clock.isRewinding
        let stepsPerRealSecond = running ? base.world.config.stepsPerSecond * clock.speed.multiplier : 0
        let ahead = lead ?? PreviewTuning.leadSteps(latency: scheduler.latency, stepsPerRealSecond: stepsPerRealSecond)
        let earliest = clock.timeline.burnEnd(for: drag.shipID) ?? base.world.step
        let candidate = Impulse(shipID: drag.shipID,
                                deltaV: deltaV(for: clock),
                                atStep: max(base.world.step + max(0, ahead), earliest), thrust: thrust)
        return PreviewRequest(world: base.world, keptInputs: base.inputs, candidate: candidate,
                              revision: base.revision, inputVersion: base.inputVersion)
    }

    /// The preview to draw, and the one a release commits: the newest result
    /// for this ship that is still exactly what committing it would do. That
    /// holds while the world hasn't passed its impulse's step and nothing
    /// else changed (no rewind or undo, no other commit). Between its start
    /// step and the impulse the world runs the same steps the prediction ran.
    func preview(for clock: SimClock) -> PreviewResult? {
        scheduler.latest.flatMap { isValid($0, clock) ? $0 : nil }
    }

    /// The preview drawn by the scene's last frame (`drawPreview(for:)`).
    /// Release commits this one, never a result that landed after the draw.
    @ObservationIgnored private(set) var drawn: PreviewResult?

    /// For the scene, once per frame: the preview to draw, latched as the
    /// one a release will commit.
    func drawPreview(for clock: SimClock) -> PreviewResult? {
        drawn = preview(for: clock)
        return drawn
    }

    /// Whether committing `r` now does exactly what it predicted.
    /// - same ship as the drag, same clock revision and input-log version;
    /// - the world is between its start step and its impulse step;
    /// - the logged inputs it assumed are exactly what the committed run
    ///   gets: those playback already applied since its start, then those a
    ///   commit now keeps. After a rewind a preview assumes none (a commit
    ///   drops the abandoned future), but playback still replays that future
    ///   until the commit, and once the world is back at the furthest step
    ///   reached, a commit keeps what is logged there; either invalidates it.
    func isValid(_ r: PreviewResult, _ clock: SimClock) -> Bool {
        guard let drag, r.shipID == drag.shipID, r.revision == clock.revision,
              r.key.inputVersion == clock.inputVersion else { return false }
        let now = clock.world.step
        guard r.startStep <= now, now <= r.applyStep else { return false }
        let assumed = r.key.keptInputs
        let applied = now > r.startStep ? clock.timeline.inputs(appliedOver: r.startStep..<now) : []
        let kept = clock.timeline.inputsKeptByCommit
        return applied == assumed.filter { $0.atStep < now } && kept == assumed.filter { $0.atStep >= now }
    }

    /// Whether committing now would be refused because `r`'s ship still has a
    /// burn pending or running (the scene draws such a preview dimmed).
    func isBlocked(_ r: PreviewResult, _ clock: SimClock) -> Bool {
        clock.timeline.burnEnd(for: r.shipID).map { $0 > clock.world.step } ?? false
    }

    /// The finger lifted. Commits nothing if the finger ended inside the dead
    /// zone. Otherwise, if the preview last drawn (`drawPreview(for:)`) is still valid, commits
    /// exactly its impulse (its Δv at its step) and keeps it as the
    /// afterglow: what was shown is what happens. With nothing valid on
    /// screen, commits the finger's Δv at the current step and shows that
    /// request's own preview when it has been computed.
    @discardableResult
    func end(time: TimeControlsModel) -> Vec2? {
        guard let drag else { return nil }
        // The preview actually on screen, if it is still exactly right.
        let shown = drawn.flatMap { isValid($0, time.clock) ? $0 : nil }
        drawn = nil
        let now = request(for: time.clock, lead: 0)
        self.drag = nil
        scheduler.cancel()
        guard ThrustMapping.deltaV(forDrag: drag.offset, style: style) != .zero else { return nil }
        // Out of fuel: the clamp leaves nothing to commit (0014).
        guard deltaV(for: time.clock, ship: drag.shipID, offset: drag.offset) != .zero else { return nil }
        if let shown, shown.deltaV != .zero {
            do {
                try time.commit(shipID: shown.shipID, deltaV: shown.deltaV, atStep: shown.applyStep,
                                thrust: shown.key.candidate.thrust)
            } catch {
                return nil
            }
            afterglow = Afterglow(result: shown)
            onCommit()
            return shown.deltaV
        }
        guard let now else { return nil }
        do {
            try time.commit(shipID: now.shipID, deltaV: now.candidate.deltaV, atStep: now.candidate.atStep,
                            thrust: now.candidate.thrust)
        } catch {
            return nil
        }
        // The commit bumped the input version; the afterglow is matched by key.
        awaitedAfterglow = now.key
        scheduler.submit(now)
        onCommit()
        return now.candidate.deltaV
    }

    /// The drag was abandoned (gesture cancelled, second finger, selection
    /// lost). Commits nothing.
    func cancel() {
        drag = nil
        drawn = nil
        awaitedAfterglow = nil
        scheduler.cancel()
    }

    /// The scene marks when it first drew the afterglow (its frame clock).
    func startAfterglow(at time: TimeInterval) {
        if afterglow?.since == nil { afterglow?.since = time }
    }

    func clearAfterglow() { afterglow = nil }
}
