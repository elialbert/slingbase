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
    /// Committed impulses, in commit order (which is also step order).
    private(set) var inputs: [Impulse] = []
    /// Ascending by step; clean (no pending inputs).
    private(set) var snapshots: [World]

    init(initial: World, policy: Policy = Policy()) {
        precondition(policy.snapshotInterval > 0 && policy.maxSnapshots >= 4)
        self.policy = policy
        world = initial
        snapshots = [initial]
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

    /// Commits an impulse at the current step. Anything logged at or after this
    /// step (an abandoned future, after a rewind) is dropped: this is the
    /// alternative future. Throws the engine's error for a bad impulse.
    mutating func commit(shipID: BodyID, deltaV: Vec2) throws(SimError) {
        let impulse = Impulse(shipID: shipID, deltaV: deltaV, atStep: world.step)
        var probe = world
        try probe.schedule(impulse)
        inputs.removeAll { $0.atStep >= world.step }
        snapshots.removeAll { $0.step > world.step }
        inputs.append(impulse)
    }

    /// Whether `undo()` would do anything.
    var canUndo: Bool { inputs.last.map { $0.atStep >= earliestStep } ?? false }

    /// Removes the last committed impulse and re-simulates to the current
    /// step without it. Returns false (changing nothing) if there is none, or
    /// its step is older than the oldest snapshot.
    @discardableResult
    mutating func undo() -> Bool {
        guard let last = inputs.last, last.atStep >= earliestStep else { return false }
        let target = world.step
        inputs.removeLast()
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
        // Drop history beyond the window (always keeping one snapshot).
        let oldestWanted = world.step - policy.historySteps
        let firstKept = snapshots.lastIndex { $0.step <= oldestWanted } ?? 0
        if firstKept > 0 {
            snapshots.removeFirst(firstKept)
            let floor = snapshots[0].step
            inputs.removeAll { $0.atStep < floor }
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
