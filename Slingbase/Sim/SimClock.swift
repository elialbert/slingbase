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

    init(timeline: Timeline) { self.timeline = timeline }

    var world: World { timeline.world }
    /// Fraction (0..<1) of the way to the next step, for interpolation.
    var alpha: Double { accumulator / world.config.dt }

    mutating func pause() { isPaused = true; accumulator = 0 }
    mutating func resume() { isPaused = false }
    mutating func togglePause() { isPaused ? resume() : pause() }
    mutating func faster() { speed = speed.faster }
    mutating func slower() { speed = speed.slower }

    mutating func beginRewind() { guard !isRewinding else { return }; isRewinding = true; accumulator = 0 }
    mutating func endRewind() { isRewinding = false; accumulator = 0 }

    /// Jumps back `seconds` of game time (clamped to the oldest kept step):
    /// the non-gesture rewind, e.g. for VoiceOver.
    mutating func jumpBack(seconds: Double) {
        let steps = Int(seconds * world.config.stepsPerSecond)
        timeline.rewind(to: max(timeline.earliestStep, timeline.step - steps))
        accumulator = 0
    }

    mutating func commit(shipID: BodyID, deltaV: Vec2) throws(SimError) {
        try timeline.commit(shipID: shipID, deltaV: deltaV)
    }

    @discardableResult
    mutating func undo() -> Bool { timeline.undo() }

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
            if n > 0 { timeline.rewind(to: max(timeline.earliestStep, timeline.step - n)) }
            return []
        }
        guard !isPaused else { return [] }
        accumulator += seconds * speed.multiplier
        let n = min(Int(accumulator / dt), Self.maxStepsPerFrame)
        // At the cap, drop the backlog rather than carrying it forward.
        accumulator = n == Self.maxStepsPerFrame ? 0 : accumulator - Double(n) * dt
        return timeline.advance(steps: n)
    }
}
