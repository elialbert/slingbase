/// The complete, authoritative simulation state. A value type: copying it is
/// a snapshot, and two worlds that compare `==` evolve bit-identically.
///
/// ## Step (kick–drift–kick leapfrog)
/// Advancing from step `n` to `n + 1`:
/// 1. Impulses due at step `n` are applied (see `Impulse`).
/// 2. Opening half kick `v += a·dt/2`, then drift `x += v·dt`, for every free body.
/// 3. Accelerations are recomputed at the new positions, summed over massive
///    bodies in ascending id order; the result is cached for the next step's
///    opening kick (one force evaluation per step).
/// 4. Closing half kick `v += a·dt/2`. The world is now at step `n + 1`.
/// 5. Crashed ships are moved to their host body; collisions and close
///    encounters are detected and reported for step `n + 1`.
///
/// Nothing in a step reads the clock, random numbers, or an unordered
/// collection, and there is no concurrency inside a step.
public struct World: Equatable, Sendable {
    public private(set) var config: Config
    /// The number of fixed steps taken since the world was created.
    public private(set) var step: Int
    /// All bodies, in ascending id order.
    public private(set) var bodies: [Body]
    /// Scheduled impulses not yet applied, in application order.
    public private(set) var pendingInputs: [Impulse] = []

    /// Acceleration of each body (same indices as `bodies`) at its current position.
    var accelerations: [Vec2]
    let massiveIndices: [Int]
    let shipIndices: [Int]
    /// Close-encounter tracking, `shipIndices.count × massiveIndices.count`, row per ship.
    var encounters: [EncounterState]
    /// Massive–massive contact flags, `massiveIndices.count²`.
    var contacts: [Bool]

    struct EncounterState: Equatable, Sendable {
        /// Distance at the previous step while inside the zone; +∞ when outside.
        var distance = Double.infinity
        var receding = false
    }

    public init(config: Config = .standard, bodies: [Body], step: Int = 0) throws(SimError) {
        try config.validate()
        let sorted = bodies.sorted { $0.id < $1.id }
        for (i, b) in sorted.enumerated() {
            try b.validate()
            if i > 0, sorted[i - 1].id == b.id { throw .duplicateBody(b.id) }
        }
        self.config = config
        self.step = step
        self.bodies = sorted
        massiveIndices = sorted.indices.filter { sorted[$0].kind == .massive }
        shipIndices = sorted.indices.filter { sorted[$0].kind == .ship }
        accelerations = Array(repeating: .zero, count: sorted.count)
        encounters = Array(repeating: EncounterState(), count: shipIndices.count * massiveIndices.count)
        contacts = Array(repeating: false, count: massiveIndices.count * massiveIndices.count)
        computeAccelerations()
        // Seed contact flags so bodies that start overlapping aren't reported
        // as a new collision on the first step.
        var ignored: [Event] = []
        updateMassiveContacts(events: &ignored)
    }

    // MARK: Lookup

    /// Index of `id` in `bodies` (binary search; bodies are sorted by id).
    public func index(of id: BodyID) -> Int? {
        var lo = 0, hi = bodies.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if bodies[mid].id < id { lo = mid + 1 } else { hi = mid }
        }
        return lo < bodies.count && bodies[lo].id == id ? lo : nil
    }

    public func body(_ id: BodyID) -> Body? { index(of: id).map { bodies[$0] } }

    // MARK: Inputs

    /// Schedules an impulse. Throws for an unknown id, a massive body, a
    /// crashed ship, a non-finite delta-v, or a step before the current one.
    /// An impulse at the current step applies at the start of the next advance.
    public mutating func schedule(_ impulse: Impulse) throws(SimError) {
        guard impulse.atStep >= step else { throw .stepInPast(requested: impulse.atStep, current: step) }
        guard let i = index(of: impulse.shipID) else { throw .unknownBody(impulse.shipID) }
        guard bodies[i].kind == .ship else { throw .notAShip(impulse.shipID) }
        guard bodies[i].crash == nil else { throw .shipCrashed(impulse.shipID) }
        guard impulse.deltaV.x.isFinite, impulse.deltaV.y.isFinite else { throw .nonFiniteImpulse(impulse.shipID) }
        // After every impulse due at the same or an earlier step: stable order.
        var at = pendingInputs.count
        while at > 0, pendingInputs[at - 1].atStep > impulse.atStep { at -= 1 }
        pendingInputs.insert(impulse, at: at)
    }

    // MARK: Advance

    /// Advances `steps` fixed steps and returns the events they produced.
    @discardableResult
    public mutating func advance(steps: Int) throws(SimError) -> [Event] {
        guard steps >= 0 else { throw .invalidArgument("steps must be ≥ 0") }
        var events: [Event] = []
        for _ in 0..<steps { stepOnce(events: &events) }
        return events
    }

    /// Advances until `step == target` and returns the events produced.
    @discardableResult
    public mutating func advance(to target: Int) throws(SimError) -> [Event] {
        guard target >= step else { throw .stepInPast(requested: target, current: step) }
        return try advance(steps: target - step)
    }

    /// One fixed step. See the type's documentation for the exact order.
    mutating func stepOnce(events: inout [Event]) {
        applyDueInputs(events: &events)

        let dt = config.dt
        let halfDt = dt * 0.5
        for i in bodies.indices where bodies[i].isFree {
            bodies[i].velocity = bodies[i].velocity + accelerations[i] * halfDt
            bodies[i].position = bodies[i].position + bodies[i].velocity * dt
        }
        computeAccelerations()
        for i in bodies.indices where bodies[i].isFree {
            bodies[i].velocity = bodies[i].velocity + accelerations[i] * halfDt
        }
        step += 1

        followHosts()
        detectShipEvents(events: &events)
        updateMassiveContacts(events: &events)
    }

    private mutating func applyDueInputs(events: inout [Event]) {
        var applied = 0
        while applied < pendingInputs.count, pendingInputs[applied].atStep == step {
            let impulse = pendingInputs[applied]
            applied += 1
            // schedule() validated the id and kind; bodies never change kind.
            guard let i = index(of: impulse.shipID) else { continue }
            if bodies[i].crash != nil {
                events.append(Event(step: step, kind: .impulseDiscarded(impulse)))
            } else {
                bodies[i].velocity = bodies[i].velocity + impulse.deltaV
            }
        }
        if applied > 0 { pendingInputs.removeFirst(applied) }
    }

    /// Recomputes every free body's acceleration from the massive bodies, in
    /// ascending id order. Pinned and crashed bodies get zero.
    mutating func computeAccelerations() {
        let g = config.gravitationalConstant
        let eps2 = config.softening * config.softening
        for i in bodies.indices {
            guard bodies[i].isFree else {
                accelerations[i] = .zero
                continue
            }
            let p = bodies[i].position
            var ax = 0.0, ay = 0.0
            for j in massiveIndices where j != i {
                let q = bodies[j].position
                let dx = q.x - p.x, dy = q.y - p.y
                let d2 = dx * dx + dy * dy + eps2
                // Coincident centres with no softening: no defined direction, no force.
                guard d2 > 0 else { continue }
                let s = g * bodies[j].mass / (d2 * d2.squareRoot())
                ax += s * dx
                ay += s * dy
            }
            accelerations[i] = Vec2(ax, ay)
        }
    }

    /// Crashed ships ride along with the body they hit.
    private mutating func followHosts() {
        for s in shipIndices {
            guard let crash = bodies[s].crash, let h = index(of: crash.body) else { continue }
            bodies[s].position = bodies[h].position + crash.offset
            bodies[s].velocity = bodies[h].velocity
        }
    }

    private mutating func detectShipEvents(events: inout [Event]) {
        let factor = config.closeEncounterFactor
        let m = massiveIndices.count
        for (row, s) in shipIndices.enumerated() where bodies[s].crash == nil {
            for (col, b) in massiveIndices.enumerated() {
                let rel = bodies[s].position - bodies[b].position
                let d = rel.length
                let contact = bodies[s].radius + bodies[b].radius
                if d <= contact {
                    crash(ship: s, into: b, rel: rel, distance: d, contact: contact)
                    events.append(Event(step: step, kind: .collision(body: bodies[s].id, with: bodies[b].id)))
                    break
                }
                guard factor > 0 else { continue }
                let k = row * m + col
                var state = encounters[k]
                if d < bodies[b].radius * factor {
                    if state.distance == .infinity {
                        events.append(Event(step: step, kind: .encounterBegan(ship: bodies[s].id, body: bodies[b].id, distance: d)))
                    } else if d > state.distance, !state.receding {
                        events.append(Event(step: step - 1, kind: .closestApproach(ship: bodies[s].id, body: bodies[b].id, distance: state.distance)))
                        state.receding = true
                    } else if d < state.distance {
                        state.receding = false
                    }
                    state.distance = d
                } else if state.distance != .infinity {
                    events.append(Event(step: step, kind: .encounterEnded(ship: bodies[s].id, body: bodies[b].id)))
                    state = EncounterState()
                }
                encounters[k] = state
            }
        }
    }

    /// Marks ship `s` crashed on body `b`: it sits on `b`'s surface along the
    /// line of contact (straight "east" if the centres coincide).
    private mutating func crash(ship s: Int, into b: Int, rel: Vec2, distance d: Double, contact: Double) {
        let dir = d > 0 ? rel * (1 / d) : Vec2(1, 0)
        let offset = dir * contact
        bodies[s].crash = Body.Crash(body: bodies[b].id, step: step, offset: offset)
        bodies[s].position = bodies[b].position + offset
        bodies[s].velocity = bodies[b].velocity
        accelerations[s] = .zero
    }

    /// Massive–massive contacts: reported once when they start.
    private mutating func updateMassiveContacts(events: inout [Event]) {
        let m = massiveIndices.count
        guard m > 1 else { return }
        for a in 0..<(m - 1) {
            for c in (a + 1)..<m {
                let ia = massiveIndices[a], ic = massiveIndices[c]
                let d = (bodies[ia].position - bodies[ic].position).length
                let touching = d <= bodies[ia].radius + bodies[ic].radius
                if touching, !contacts[a * m + c] {
                    events.append(Event(step: step, kind: .collision(body: bodies[ia].id, with: bodies[ic].id)))
                }
                contacts[a * m + c] = touching
            }
        }
    }
}
