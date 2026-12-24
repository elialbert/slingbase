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

    /// A fresh system at step 0.
    public init(config: CyclerConfig = CyclerConfig()) {
        world = Cycler.makeWorld()
        state = CyclerState(config: config)
    }

    public var step: Int { world.step }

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

    public func checkpoint() -> Checkpoint { Checkpoint(world: world, state: state) }

    /// A session at `checkpoint` that will do again what `log` holds from there on.
    public static func replay(from checkpoint: Checkpoint, log: [LogEntry]) -> CyclerSession {
        var session = CyclerSession(config: checkpoint.state.config)
        session.world = checkpoint.world
        session.state = checkpoint.state
        session.log = log.filter { $0.step >= checkpoint.world.step }
        return session
    }
}
