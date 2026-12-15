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

/// Body positions after each step of the clock's last `update`, in step
/// order, so a trail recorder can sample at fixed steps (not at the chord
/// between display frames). Storage is reused: nothing allocates per frame.
struct StepLog: Sendable {
    /// The step of the first entry.
    private(set) var firstStep = 0
    /// Steps logged.
    private(set) var count = 0
    private var bodyCount = 0
    /// `count × bodyCount` positions, one row per step.
    private var positions: [Vec2] = []

    var lastStep: Int { firstStep + count - 1 }

    mutating func reserve(steps: Int, bodies: Int) { positions.reserveCapacity(steps * bodies) }

    mutating func reset() {
        count = 0
        positions.removeAll(keepingCapacity: true)
    }

    /// Logs `world` (the step just reached). A world that isn't the next
    /// step, or has a different body count, starts the log over.
    mutating func append(_ world: World) {
        let bodies = world.bodies
        if count > 0, world.step != lastStep + 1 || bodies.count != bodyCount { reset() }
        if count == 0 { firstStep = world.step; bodyCount = bodies.count }
        for b in bodies { positions.append(b.position) }
        count += 1
    }

    func contains(step: Int, bodies: Int) -> Bool {
        count > 0 && bodies == bodyCount && step >= firstStep && step <= lastStep
    }

    /// Where body `j` was after `step` (needs `contains(step:bodies:)`).
    func position(ofBody j: Int, atStep step: Int) -> Vec2 {
        positions[(step - firstStep) * bodyCount + j]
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
    /// Bumped by every undo that took effect. Undo changes history without
    /// changing the step, which `revision` alone can't tell apart from a
    /// rewind when both happen between two observations (undo during a rewind hold).
    private(set) var undoCount = 0
    /// Positions after each step of the last `update` (empty after a frame
    /// that didn't step forward).
    private(set) var stepLog = StepLog()
    /// While rewinding: the step `previousPositions` were loaded for.
    private var rewindPreviousStep: Int?

    init(timeline: Timeline) {
        self.timeline = timeline
        previousPositions = timeline.world.bodies.map(\.position)
        stepLog.reserve(steps: Self.maxStepsPerFrame, bodies: previousPositions.count)
    }

    var world: World { timeline.world }
    /// Where between `previousPositions` and `world` to draw, 0...1. Playing
    /// forward, the fraction of the way to the next step. While rewinding,
    /// `previousPositions` are the step before `world` and the leftover
    /// fraction is progress back towards them, so the draw point is
    /// `1 − leftover` of the way from them to `world`.
    var alpha: Double {
        let f = accumulator / world.config.dt
        return isRewinding ? 1 - f : f
    }

    /// Keeps the step fraction, so a paused frame doesn't snap back by up to a step.
    mutating func pause() { isPaused = true }
    mutating func resume() { isPaused = false }
    mutating func togglePause() { isPaused ? resume() : pause() }
    mutating func faster() { speed = speed.faster }
    mutating func slower() { speed = speed.slower }

    /// Starts a rewind hold without moving what is drawn: the forward
    /// fraction `a` (drawn `a` of the way from the previous step to the
    /// current) becomes rewind leftover `1 − a`, since a rewind frame draws
    /// `1 − leftover` of the way. With nothing to blend from (previous equals
    /// current, e.g. just after a jump) the drawn point is the current step.
    mutating func beginRewind() {
        guard !isRewinding else { return }
        let dt = world.config.dt
        let blends = previousPositions.indices.contains { previousPositions[$0] != timeline.world.bodies[$0].position }
        accumulator = blends ? (1 - min(max(accumulator / dt, 0), 1)) * dt : 0
        isRewinding = true
        rewindPreviousStep = nil
    }

    /// Ends a rewind hold. With no rewind active it changes nothing (an
    /// interruption while paused or playing keeps the step fraction, so the
    /// drawn position doesn't move). Otherwise the drawn point is kept: the
    /// rewind's `1 − leftover` becomes the forward fraction, with the
    /// previous positions (the step before `world`) as they are.
    mutating func endRewind() {
        guard isRewinding else { return }
        let dt = world.config.dt
        isRewinding = false
        accumulator = (1 - min(max(accumulator / dt, 0), 1)) * dt
        rewindPreviousStep = nil
    }

    /// Jumps back `seconds` of game time (clamped to the oldest kept step):
    /// the non-gesture rewind, e.g. for VoiceOver.
    mutating func jumpBack(seconds: Double) {
        let steps = Int(seconds * world.config.stepsPerSecond)
        timeline.rewind(to: max(timeline.earliestStep, timeline.step - steps))
        accumulator = 0
        discontinuity()
    }

    mutating func commit(shipID: BodyID, deltaV: Vec2, atStep step: Int? = nil,
                         thrust: Impulse.Thrust = .instant) throws {
        // A burn reserves its whole Δv now (0014): refuse one the ship can't pay for.
        let remaining = timeline.fuelRemaining(for: shipID)
        let requested = deltaV.length
        if requested.isFinite, requested > remaining + FuelTuning.epsilon {
            throw FuelError.insufficient(shipID, requested: requested, remaining: remaining)
        }
        try timeline.commit(shipID: shipID, deltaV: deltaV, atStep: step, thrust: thrust)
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

    /// Like `previewBase`, for a body's passive coasting future (0010): the
    /// inputs are everything playback will replay, including logged burns
    /// ahead of the clock after a rewind.
    var futureBase: (world: World, inputs: [Impulse], revision: Int, inputVersion: Int) {
        (timeline.world, timeline.inputsPlayedAhead, revision, inputVersion)
    }

    @discardableResult
    mutating func undo() -> Bool {
        let undone = timeline.undo()
        if undone {
            inputVersion &+= 1
            undoCount &+= 1
            discontinuity()
        }
        return undone
    }

    /// The world jumped: no previous step to interpolate from.
    private mutating func discontinuity() {
        revision &+= 1
        rewindPreviousStep = nil
        let bodies = timeline.world.bodies
        for i in previousPositions.indices { previousPositions[i] = bodies[i].position }
    }

    /// Advances by one rendered frame of `seconds`. Returns the events produced.
    @discardableResult
    mutating func update(frameSeconds: Double) -> [Event] {
        stepLog.reset()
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
            loadRewindPrevious()
            return []
        }
        guard !isPaused else { return [] }
        accumulator += seconds * speed.multiplier
        let n = min(Int(accumulator / dt), Self.maxStepsPerFrame)
        // At the cap, drop the backlog rather than carrying it forward.
        accumulator = n == Self.maxStepsPerFrame ? 0 : accumulator - Double(n) * dt
        guard n > 0 else { return [] }
        // Step one at a time, logging each state; note the positions one
        // step before the end for interpolation.
        var events: [Event] = []
        for k in 0..<n {
            if k == n - 1 {
                let bodies = timeline.world.bodies
                for i in previousPositions.indices { previousPositions[i] = bodies[i].position }
            }
            events += timeline.advance(steps: 1)
            stepLog.append(timeline.world)
        }
        return events
    }

    /// While rewinding, keeps `previousPositions` at the step before `world`
    /// (so scrubbing draws between steps like forward play). Replays from
    /// the nearest snapshot to that step and one step forward again; done
    /// once per step reached, not per frame.
    private mutating func loadRewindPrevious() {
        let s = timeline.step
        guard rewindPreviousStep != s else { return }
        rewindPreviousStep = s
        if s > timeline.earliestStep {
            timeline.rewind(to: s - 1)
            let bodies = timeline.world.bodies
            for i in previousPositions.indices { previousPositions[i] = bodies[i].position }
            timeline.advance(steps: 1)
        } else {
            let bodies = timeline.world.bodies
            for i in previousPositions.indices { previousPositions[i] = bodies[i].position }
        }
    }
}
