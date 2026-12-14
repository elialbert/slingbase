import SlingCore

/// Playback rates, as multiples of real time (1× = `Config.stepsPerSecond`).
enum SimSpeed: Int, CaseIterable, Sendable {
    case quarter, half, one, two, four, eight, sixteen

    var multiplier: Double {
        switch self {
        case .quarter: 0.25
        case .half: 0.5
        case .one: 1
        case .two: 2
        case .four: 4
        case .eight: 8
        case .sixteen: 16
        }
    }

    var faster: SimSpeed { SimSpeed(rawValue: rawValue + 1) ?? self }
    var slower: SimSpeed { SimSpeed(rawValue: rawValue - 1) ?? self }

    /// The only number the UI shows.
    var label: String {
        switch self {
        case .quarter: "¼×"
        case .half: "½×"
        default: "\(Int(multiplier))×"
        }
    }
}

/// Turns frame time into simulation steps and owns the pause / speed /
/// rewind-hold state. Frame rate and simulation rate stay independent: the
/// leftover fraction of a step is `alpha`, for render interpolation.
///
/// This is the app's single sim-time source: the scene draws
/// `previousPositions` → `world` at `alpha` and never steps the world itself.
struct SimClock: Sendable {
    /// Steps per frame never exceed this, so 16× can't stall a frame.
    static let maxStepsPerFrame = 64
    /// A frame longer than this (backgrounding, a hitch) counts as this long,
    /// so coming back never fast-forwards the sim.
    static let maxFrameSeconds = 0.1
    /// Rewind scrubs at this multiple of real time.
    static let rewindMultiplier = 4.0

    private(set) var timeline: Timeline
    private(set) var speed: SimSpeed = .one
    private(set) var isPaused = false
    private(set) var isRewinding = false
    private var accumulator = 0.0   // seconds of sim time not yet stepped
    /// Body positions one step before `world` (same indices as
    /// `world.bodies`), for render interpolation. After a rewind, undo or
    /// jump they equal the current positions: there is nothing to blend from.
    private(set) var previousPositions: [Vec2]
    /// Bumped whenever the world changes other than by stepping forward
    /// (rewind, jump, undo), so renderers can drop derived history.
    private(set) var revision = 0

    init(timeline: Timeline) {
        self.timeline = timeline
        previousPositions = timeline.world.bodies.map(\.position)
    }

    var world: World { timeline.world }
    /// Fraction (0..<1) of the way to the next step, for interpolation.
    var alpha: Double { accumulator / world.config.dt }

    /// Keeps the step fraction, so a paused frame doesn't snap back by up to a step.
    mutating func pause() { isPaused = true }
    mutating func resume() { isPaused = false }
    mutating func togglePause() { isPaused ? resume() : pause() }
    mutating func faster() { speed = speed.faster }
    mutating func slower() { speed = speed.slower }

    mutating func beginRewind() { guard !isRewinding else { return }; isRewinding = true; accumulator = 0 }
    /// Ends a rewind hold. With no rewind active it changes nothing (an
    /// interruption while paused or playing keeps the step fraction, so the
    /// drawn position doesn't move).
    mutating func endRewind() {
        guard isRewinding else { return }
        isRewinding = false
        accumulator = 0
    }

    /// Jumps back `seconds` of game time (clamped to the oldest kept step):
    /// the non-gesture rewind, e.g. for VoiceOver.
    mutating func jumpBack(seconds: Double) {
        let steps = Int(seconds * world.config.stepsPerSecond)
        timeline.rewind(to: max(timeline.earliestStep, timeline.step - steps))
        accumulator = 0
        discontinuity()
    }

    mutating func commit(shipID: BodyID, deltaV: Vec2, atStep step: Int? = nil) throws(SimError) {
        try timeline.commit(shipID: shipID, deltaV: deltaV, atStep: step)
        inputVersion &+= 1
    }

    /// Bumped whenever the input log changes (commit, undo), so a preview
    /// that assumed the old log can be recognised as stale.
    private(set) var inputVersion = 0

    /// Everything a preview needs to reproduce a commit made now: the world,
    /// the inputs a commit would keep, and the versions it belongs to.
    var previewBase: (world: World, inputs: [Impulse], revision: Int, inputVersion: Int) {
        (timeline.world, timeline.inputsKeptByCommit, revision, inputVersion)
    }

    @discardableResult
    mutating func undo() -> Bool {
        let undone = timeline.undo()
        if undone {
            inputVersion &+= 1
            discontinuity()
        }
        return undone
    }

    /// The world jumped: no previous step to interpolate from.
    private mutating func discontinuity() {
        revision &+= 1
        let bodies = timeline.world.bodies
        for i in previousPositions.indices { previousPositions[i] = bodies[i].position }
    }

    /// Advances by one rendered frame of `seconds`. Returns the events produced.
    @discardableResult
    mutating func update(frameSeconds: Double) -> [Event] {
        guard frameSeconds > 0, frameSeconds.isFinite else { return [] }
        let dt = world.config.dt
        let seconds = min(frameSeconds, Self.maxFrameSeconds)
        if isRewinding {
            accumulator += seconds * Self.rewindMultiplier
            let n = min(Int(accumulator / dt), Self.maxStepsPerFrame)
            // Keep the fractional step so scrub speed doesn't depend on frame
            // rate; at the cap, drop the backlog like forward play does.
            accumulator = n == Self.maxStepsPerFrame ? 0 : accumulator - Double(n) * dt
            if n > 0 {
                let before = timeline.step
                timeline.rewind(to: max(timeline.earliestStep, before - n))
                if timeline.step != before { discontinuity() }
            }
            return []
        }
        guard !isPaused else { return [] }
        accumulator += seconds * speed.multiplier
        let n = min(Int(accumulator / dt), Self.maxStepsPerFrame)
        // At the cap, drop the backlog rather than carrying it forward.
        accumulator = n == Self.maxStepsPerFrame ? 0 : accumulator - Double(n) * dt
        guard n > 0 else { return [] }
        // Step to one before the end, note positions, take the last step.
        var events = timeline.advance(steps: n - 1)
        let bodies = timeline.world.bodies
        for i in previousPositions.indices { previousPositions[i] = bodies[i].position }
        events += timeline.advance(steps: 1)
        return events
    }
}
