import SlingCore

/// Authoritative history of a run: the current world, the log of committed
/// impulses, and periodic snapshots. Rewind and undo are "restore the nearest
/// snapshot, replay the logged inputs" (AGENTS.md); nothing here touches the
/// engine's step.
///
/// Invariant: `world` and every snapshot have an empty pending-input queue.
/// Logged inputs are scheduled just-in-time, only for the span being advanced,
/// so a snapshot never holds inputs that replay would then schedule twice.
struct Timeline: Sendable {
    /// Tuning for snapshot spacing and memory.
    struct Policy: Sendable {
        /// A snapshot is taken every this many steps (120 = one game second).
        var snapshotInterval = 120
        /// Most snapshots kept. Beyond this the older half is thinned to every
        /// other one, so memory is bounded and old history gets coarser.
        var maxSnapshots = 256
        /// How far back (in steps) history is kept at all: 30 game minutes.
        /// Older snapshots and inputs are dropped; rewinding past them is refused.
        var historySteps = 120 * 60 * 30
    }

    let policy: Policy
    private(set) var world: World
    /// Committed impulses, in step order; same-step impulses in commit order.
    private(set) var inputs: [Impulse] = []
    /// Commit order of each entry of `inputs` (same indices): an increasing
    /// counter, so undo can take back the latest commit even when an earlier
    /// commit was aimed at a later step.
    private var commitSequence: [Int] = []
    private var nextSequence = 0
    /// Ascending by step; clean (no pending inputs).
    private(set) var snapshots: [World]
    /// The furthest step the world has reached. Below it (after a rewind),
    /// logged inputs at or after `step` are an abandoned-to-be future.
    private(set) var horizon: Int
    /// Δv each ship spent in inputs that aged out of kept history (0014), so
    /// dropping old inputs never refunds fuel. Only changes where history is
    /// dropped, which rewind can't reach back to.
    private(set) var retiredFuelSpent: [BodyID: Double] = [:]

    init(initial: World, policy: Policy = Policy()) {
        precondition(policy.snapshotInterval > 0 && policy.maxSnapshots >= 4)
        self.policy = policy
        world = initial
        snapshots = [initial]
        horizon = initial.step
    }

    var step: Int { world.step }
    /// The oldest step rewind can reach.
    var earliestStep: Int { snapshots[0].step }

    // MARK: Advance

    /// Advances `count` steps, snapshotting at interval boundaries.
    @discardableResult
    mutating func advance(steps count: Int) -> [Event] {
        guard count > 0 else { return [] }
        var events: [Event] = []
        var remaining = count
        while remaining > 0 {
            let toBoundary = policy.snapshotInterval - (world.step % policy.snapshotInterval)
            let chunk = min(remaining, toBoundary)
            events += run(&world, to: world.step + chunk, from: inputs)
            remaining -= chunk
            if world.step % policy.snapshotInterval == 0, world.step > snapshots[snapshots.count - 1].step {
                snapshots.append(world)
            }
        }
        horizon = max(horizon, world.step)
        thin()
        return events
    }

    /// Schedules the logged inputs due in `[world.step, target)` and advances.
    private func run(_ w: inout World, to target: Int, from log: [Impulse]) -> [Event] {
        for impulse in log where impulse.atStep >= w.step && impulse.atStep < target {
            // Validated when committed; a ship that crashed since is reported
            // by the engine as a discarded impulse, not an error.
            try? w.schedule(impulse)
        }
        return (try? w.advance(to: target)) ?? []
    }

    // MARK: Inputs

    /// Commits an impulse or burn at `step` (default: the current step; a
    /// later step is allowed, for an impulse aimed slightly ahead while the
    /// world runs). Several can be committed at the same step (they apply in
    /// commit order). After a rewind, anything logged at or after the current
    /// step is an abandoned future and is dropped: this is the alternative future.
    /// Throws the engine's error for a bad impulse or a past step, and
    /// `burnOverlap` while the ship has a finite burn pending or active
    /// (ticket 0013: at most one at a time; see `burnEnd(for:)`).
    mutating func commit(shipID: BodyID, deltaV: Vec2, atStep step: Int? = nil,
                         thrust: Impulse.Thrust = .instant) throws(SimError) {
        let impulse = Impulse(shipID: shipID, deltaV: deltaV, atStep: step ?? world.step, thrust: thrust)
        var probe = world
        try probe.schedule(impulse)
        // Judged against the log, not only the live world: a burn committed
        // ahead (the preview lead) or while paused hasn't started yet.
        if let end = burnEnd(for: shipID), end > world.step { throw .burnOverlap(shipID) }
        if world.step < horizon {
            let step = world.step
            removeInputs { $0.atStep >= step }
            horizon = world.step
        }
        snapshots.removeAll { $0.step > world.step }
        // After every input due at the same or an earlier step: step order.
        var at = inputs.count
        while at > 0, inputs[at - 1].atStep > impulse.atStep { at -= 1 }
        inputs.insert(impulse, at: at)
        commitSequence.insert(nextSequence, at: at)
        nextSequence += 1
    }

    /// Removes inputs (and their commit-order entries) matching `drop`.
    private mutating func removeInputs(where drop: (Impulse) -> Bool) {
        var keptInputs: [Impulse] = []
        var keptSequence: [Int] = []
        for (impulse, seq) in zip(inputs, commitSequence) where !drop(impulse) {
            keptInputs.append(impulse)
            keptSequence.append(seq)
        }
        inputs = keptInputs
        commitSequence = keptSequence
    }

    /// Logged inputs that playback applies when advancing over `steps`
    /// (those due at a step in the range), in application order.
    func inputs(appliedOver steps: Range<Int>) -> [Impulse] {
        inputs.filter { steps.contains($0.atStep) }
    }

    /// The logged inputs that would still be due from the current step on if
    /// an impulse were committed now, in application order. A preview
    /// schedules these, then its candidate, on a copy of `world`, so it runs
    /// exactly what `commit` followed by `advance` will run: earlier commits
    /// at this same step stay (and apply first); after a rewind, the abandoned
    /// future that `commit` would drop is left out.
    var inputsKeptByCommit: [Impulse] {
        guard world.step >= horizon else { return [] }
        return inputs.filter { $0.atStep >= world.step }
    }

    /// The logged inputs playback runs from the current step on: unlike
    /// `inputsKeptByCommit`, after a rewind this includes the replayable future
    /// (0010: a passive coasting future is what playback will do, not what a
    /// commit would leave).
    var inputsPlayedAhead: [Impulse] {
        inputs.filter { $0.atStep >= world.step }
    }

    /// The step at which `ship`'s last committed finite burn that is still
    /// pending or active ends, or nil if it has none: the burn in progress in
    /// `world`, and any a commit now would keep (`inputsKeptByCommit`). A
    /// commit for the ship is refused until the world reaches this step, and
    /// the preview aims its burn to start there at the earliest.
    func burnEnd(for ship: BodyID) -> Int? {
        let dt = world.config.dt
        var end = world.activeBurn(for: ship)?.endStep
        for input in inputsKeptByCommit where input.shipID == ship && input.isBurn {
            let e = input.endStep(dt: dt)
            if e > input.atStep { end = max(end ?? e, e) }
        }
        return end
    }

    /// Whether `undo()` would do anything.
    var canUndo: Bool { undoIndex != nil }

    /// The last input inside kept history that is either at or before the
    /// current step, or committed ahead of it and not yet reached (not the
    /// replayable future after a rewind).
    /// Of those, the most recently committed.
    private var undoIndex: Int? {
        var best: Int?
        for (i, impulse) in inputs.enumerated()
        where impulse.atStep >= earliestStep && (impulse.atStep <= world.step || world.step >= horizon) {
            if best.map({ commitSequence[i] > commitSequence[$0] }) ?? true { best = i }
        }
        return best
    }

    /// Removes the last committed impulse (see `undoIndex`) and
    /// re-simulates to the current step without it. Returns false (changing
    /// nothing) if there is none within kept history.
    @discardableResult
    mutating func undo() -> Bool {
        guard let index = undoIndex else { return false }
        let last = inputs[index]
        let target = world.step
        inputs.remove(at: index)
        commitSequence.remove(at: index)
        snapshots.removeAll { $0.step > last.atStep }
        // Snapshots at or before the input's step don't include its effect.
        var w = snapshots[snapshots.count - 1]
        _ = run(&w, to: max(target, w.step), from: inputs)
        world = w
        return true
    }

    // MARK: Rewind

    /// Restores the world at `target`: nearest snapshot at or before it, then
    /// replay. Logged inputs after `target` stay logged, so playing forward
    /// reproduces the original run. Refused (false, nothing changed) for a
    /// step before the oldest snapshot or after the current step.
    @discardableResult
    mutating func rewind(to target: Int) -> Bool {
        guard target >= earliestStep, target <= world.step else { return false }
        guard target < world.step else { return true }
        snapshots.removeAll { $0.step > target }
        var w = snapshots[snapshots.count - 1]
        _ = run(&w, to: target, from: inputs)
        world = w
        return true
    }

    // MARK: Memory

    private mutating func thin() {
        // Drop history older than the window, so the floor moves with the
        // present however coarse thinning has made the old snapshots. The
        // newest snapshot always stays.
        let oldestWanted = world.step - policy.historySteps
        let dropCount = min(snapshots.prefix { $0.step < oldestWanted }.count, snapshots.count - 1)
        if dropCount > 0 {
            snapshots.removeFirst(dropCount)
            let floor = snapshots[0].step
            // In log order, so the sums are deterministic.
            for input in inputs where input.atStep < floor {
                retiredFuelSpent[input.shipID, default: 0] += input.deltaV.length
            }
            removeInputs { $0.atStep < floor }
        }
        // Over budget: keep the newest half, halve the density of the rest.
        while snapshots.count > policy.maxSnapshots {
            let recent = policy.maxSnapshots / 2
            let olderCount = snapshots.count - recent
            var kept: [World] = []
            for i in 0..<olderCount where i % 2 == 0 { kept.append(snapshots[i]) }
            kept += snapshots[olderCount...]
            snapshots = kept
        }
    }
}
