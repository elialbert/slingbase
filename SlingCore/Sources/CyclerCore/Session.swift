import SlingCore

/// A game of cycler: the world, the rules' state, and a log of what the player
/// did. A value: everything it will do follows from what it holds.
///
/// The player acts only through `commit`, which logs an action at a step. It is
/// done just before that step's physics, so a checkpoint plus the log gives the
/// same game again bit for bit (`replay`), whenever the checkpoint was taken.
public struct CyclerSession: Sendable {
    /// An action and the step it is done at.
    public struct LogEntry: Equatable, Sendable {
        public let step: Int
        public let action: CyclerAction
    }

    /// A moment to go on from.
    public struct Checkpoint: Equatable, Sendable {
        public internal(set) var world: World
        public internal(set) var state: CyclerState
    }

    public internal(set) var world: World
    public internal(set) var state: CyclerState
    /// Everything the player did, and has asked for, in step order; within a
    /// step, in the order it was asked.
    public internal(set) var log: [LogEntry] = []
    /// The first entry of `log` not yet done.
    private var next = 0
    /// What has happened since they were last taken.
    private(set) var events: [CyclerEvent] = []

    /// A game in `system` at step 0.
    public init(config: CyclerConfig = CyclerConfig(), system: CyclerSystem = .classic) {
        world = system.makeWorld()
        state = CyclerState(config: config, system: system)
    }

    /// To go on from a moment, with what was asked for and not yet done (`log`, in step order).
    init(world: World, state: CyclerState, log: [LogEntry]) {
        self.world = world
        self.state = state
        self.log = log
    }

    public var step: Int { world.step }

    /// What has been asked for and not yet done.
    var pending: ArraySlice<LogEntry> { log[next...] }

    /// Logs `action` for `step` (now, if left out), after any already there.
    /// Launches are committed for the step they were planned for; everything
    /// else for now (a nudge says itself when its burn starts).
    public mutating func commit(_ action: CyclerAction, atStep step: Int? = nil) throws(SimError) {
        let step = step ?? world.step
        guard step >= world.step else { throw .stepInPast(requested: step, current: world.step) }
        var at = log.count
        while at > next, log[at - 1].step > step { at -= 1 }
        log.insert(LogEntry(step: step, action: action), at: at)
    }

    /// One fixed step: what the player asked for, the physics, the rules.
    public mutating func stepOnce() {
        doDueActions()
        do { try world.advance(steps: 1) } catch { preconditionFailure("one step on: \(error)") }
        CyclerRules.afterStep(state: &state, world: &world, events: &events)
    }

    public mutating func advance(steps: Int) {
        for _ in 0..<max(0, steps) { stepOnce() }
    }

    /// Hands over what has happened since the last call, in order.
    public mutating func takeEvents() -> [CyclerEvent] {
        defer { events.removeAll(keepingCapacity: true) }
        return events
    }

    /// Does the actions logged for the step about to be taken. A preview does
    /// this first too, to a copy: they come before anything it could add.
    mutating func doDueActions() {
        while next < log.count, log[next].step == world.step {
            CyclerRules.apply(log[next].action, state: &state, world: &world, events: &events)
            next += 1
        }
    }

    /// Forgets the oldest actions already done once there are twice as many as
    /// `keep`: a game goes on for ever, and nothing in it asks what was done
    /// long ago. (A replay then only reaches back as far as the log does.)
    public mutating func trimLog(keeping keep: Int) {
        guard next > 2 * max(keep, 0) else { return }
        let old = next - max(keep, 0)
        log.removeFirst(old)
        next -= old
    }

    public func checkpoint() -> Checkpoint { Checkpoint(world: world, state: state) }

    /// A session at `checkpoint` that will do again what `log` holds from there on.
    public static func replay(from checkpoint: Checkpoint, log: [LogEntry]) -> CyclerSession {
        CyclerSession(world: checkpoint.world, state: checkpoint.state, log: log.filter { $0.step >= checkpoint.world.step })
    }
}
