import Observation
import QuartzCore
import SlingCore

/// Main-actor wrapper that drives a `SimClock` from the display link and
/// holds the controls' visibility. The scene can read `clock.world` and
/// `clock.alpha` each frame; it never mutates them.
@MainActor @Observable
final class TimeControlsModel {
    /// Seconds without a touch before the controls fade out.
    static let idleSeconds = 3.0
    /// Game seconds the accessible rewind action jumps back.
    static let jumpBackSeconds = 5.0

    private(set) var clock: SimClock
    private(set) var controlsVisible = true
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var lastTimestamp: CFTimeInterval?
    @ObservationIgnored private var lastTouch: CFTimeInterval = CACurrentMediaTime()

    init(clock: SimClock) { self.clock = clock }

    var isPaused: Bool { clock.isPaused }
    var speedLabel: String { clock.speed.label }
    var canUndo: Bool { clock.timeline.canUndo }

    // MARK: Frame loop

    func start() {
        guard link == nil else { return }
        let l = CADisplayLink(target: DisplayLinkTarget { [weak self] t in self?.frame(t) },
                              selector: #selector(DisplayLinkTarget.tick(_:)))
        l.add(to: .main, forMode: .common)
        link = l
    }

    func stop() {
        interrupt()
        link?.invalidate()
        link = nil
        lastTimestamp = nil
    }

    /// One frame at `timestamp`. A long gap (background, lock) is clamped by the clock.
    func frame(_ timestamp: CFTimeInterval) {
        defer { lastTimestamp = timestamp }
        if let last = lastTimestamp { clock.update(frameSeconds: timestamp - last) }
        let idle = timestamp - lastTouch > Self.idleSeconds && !clock.isRewinding
        if idle == controlsVisible { controlsVisible = !idle }
    }

    // MARK: Controls

    /// Any touch on the controls (or the scene) brings them back.
    func wake() {
        lastTouch = CACurrentMediaTime()
        controlsVisible = true
    }

    func togglePause() { clock.togglePause() }
    func faster() { clock.faster() }
    func slower() { clock.slower() }
    func undo() { clock.undo() }

    /// Commits an impulse or burn at `step` (default: the current step), the
    /// impulse gesture's release.
    func commit(shipID: BodyID, deltaV: Vec2, atStep step: Int? = nil,
                thrust: Impulse.Thrust = .instant) throws(SimError) {
        wake()
        try clock.commit(shipID: shipID, deltaV: deltaV, atStep: step, thrust: thrust)
    }

    func beginRewind() {
        guard !clock.isRewinding else { return }
        wake()
        clock.beginRewind()
    }

    func endRewind() {
        clock.endRewind()
        wake()
    }

    /// A touch was cancelled or the app left the foreground: never stay in rewind.
    func interrupt() {
        clock.endRewind()
        lastTimestamp = nil
        wake()
    }

    /// Accessible rewind: one jump back, no gesture needed.
    func jumpBack() {
        wake()
        clock.jumpBack(seconds: Self.jumpBackSeconds)
    }
}

private final class DisplayLinkTarget: NSObject {
    private let handler: @MainActor (CFTimeInterval) -> Void
    init(_ handler: @escaping @MainActor (CFTimeInterval) -> Void) { self.handler = handler }
    @MainActor @objc func tick(_ link: CADisplayLink) { handler(link.timestamp) }
}

extension TimeControlsModel {
    /// A star and one ship in orbit, until the renderer ticket supplies the
    /// real starting system.
    nonisolated static func demoWorld() -> World {
        let star = Body.massive(id: BodyID(0), position: .zero, mass: 1000, radius: 5, pinned: true)
        let orbit = Scenario.circularOrbit(around: star, radius: 100)
        let ship = Body.ship(id: BodyID(1), position: orbit.position, velocity: orbit.velocity)
        // Fixed, valid inputs: construction can't fail.
        return try! World(bodies: [star, ship])
    }
}
