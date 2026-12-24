/// The complete, authoritative simulation state. A value type: copying it is
/// a snapshot, and two worlds that compare `==` evolve bit-identically.
///
/// ## Step (kick–drift–kick leapfrog)
/// Advancing from step `n` to `n + 1`:
/// 0. Any free ship already touching a massive body (e.g. created inside a
///    planet) crashes now, reported at step `n`, before any force acts on it.
/// 1. Impulses due at step `n` are applied (see `Impulse`); finite burns due
///    at step `n` start (`activeBurns`).
/// 2. A burning ship gets half of this step's thrust Δv; then opening half
///    kick `v += a·dt/2` and drift `x += v·dt` for every free body. Bodies on
///    rails are then placed where their rail is at step `n + 1` (`Rail`), in
///    ascending id order; they are never kicked or drifted.
/// 3. Accelerations are recomputed at the new positions, summed over massive
///    bodies in ascending id order; the result is cached for the next step's
///    opening kick (one force evaluation per step).
/// 4. Closing half kick `v += a·dt/2`, then the other half of a burning
///    ship's thrust Δv. The world is now at step `n + 1`.
/// 5. Crashed ships are moved to their host body. Ship collisions are found
///    by sweeping each ship's straight segment, relative to each massive
///    body, across the step (so fast ships can't tunnel through a planet);
///    the earliest contact wins. Collisions and close encounters are
///    reported for step `n + 1`. Burns that have delivered their Δv, or
///    whose ship crashed, end.
///
/// Splitting each step's thrust across the two half kicks keeps the
/// integrator symmetric (second order for a constant thrust) and makes the
/// delivered Δv exactly the sum of the per-step parts.
///
/// Particles (`Body.Kind.particle`) only take part in steps 2–4: they are
/// integrated like any free body but never collide or report events.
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
    /// Finite burns in progress, in the order they started. At most one per ship.
    public private(set) var activeBurns: [ActiveBurn] = []

    /// Acceleration of each body (same indices as `bodies`) at its current position.
    var accelerations: [Vec2]
    /// Positions at the start of the current step (for swept collisions).
    var startPositions: [Vec2]
    let massiveIndices: [Int]
    let shipIndices: [Int]
    /// Bodies on rails, ascending: a railed host comes before what rides round it.
    let railedIndices: [RailedIndex]
    /// The massive pairs whose contact is checked each step: all but those
    /// that rails keep apart for good.
    let contactPairs: [ContactPair]
    /// Close-encounter tracking, `shipIndices.count × massiveIndices.count`, row per ship.
    var encounters: [EncounterState]
    /// Massive–massive contact flags, `massiveIndices.count²`.
    var contacts: [Bool]

    /// Where a railed body and its rail's host are in `bodies`, with a copy of
    /// the rail to keep the step's loop tight.
    struct RailedIndex: Equatable, Sendable {
        let body: Int
        let host: Int
        let rail: Rail
    }

    /// Two entries of `massiveIndices`, `a < c`.
    struct ContactPair: Equatable, Sendable {
        let a: Int
        let c: Int
    }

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
        try Self.validateRails(sorted, dt: config.dt)
        self.config = config
        self.step = step
        self.bodies = sorted
        massiveIndices = sorted.indices.filter { sorted[$0].kind == .massive }
        shipIndices = sorted.indices.filter { sorted[$0].kind == .ship }
        railedIndices = Self.railedIndices(sorted)
        contactPairs = Self.contactPairs(sorted, massiveIndices)
        accelerations = Array(repeating: .zero, count: sorted.count)
        startPositions = sorted.map(\.position)
        encounters = Array(repeating: EncounterState(), count: shipIndices.count * massiveIndices.count)
        contacts = Array(repeating: false, count: massiveIndices.count * massiveIndices.count)
        placeRails(at: step)
        for r in railedIndices { startPositions[r.body] = self.bodies[r.body].position }
        computeAccelerations()
        // Seed contact flags so bodies that start overlapping aren't reported
        // as a new collision on the first step.
        var ignored: [Event] = []
        updateMassiveContacts(events: &ignored)
    }

    /// A world to go on with from what was written down of one: its bodies as
    /// they were at `step`, the inputs still to come and the burns under way
    /// (each by the input it came from), both in the order the world had them.
    /// It evolves bit-identically to the world it was taken from; what isn't
    /// asked for here is worked out from what is. A body on a rail is where its
    /// rail says at `step`, whatever position it is given with. (As with
    /// `adding`, a close encounter that was going on begins anew.)
    ///
    /// Throws for anything a world couldn't have held, as `init` and `schedule` do.
    public init(resuming bodies: [Body], at step: Int, config: Config, pendingInputs: [Impulse], burning: [Impulse]) throws(SimError) {
        try self.init(config: config, bodies: bodies, step: step)
        for impulse in burning {
            guard let i = index(of: impulse.shipID) else { throw .unknownBody(impulse.shipID) }
            guard self.bodies[i].isShip else { throw .notAShip(impulse.shipID) }
            guard self.bodies[i].crash == nil else { throw .shipCrashed(impulse.shipID) }
            guard impulse.deltaV.x.isFinite, impulse.deltaV.y.isFinite else { throw .nonFiniteImpulse(impulse.shipID) }
            guard case let .finite(a) = impulse.thrust, a.isFinite, a > 0 else { throw .invalidThrust(impulse.shipID) }
            guard impulse.checkedEndStep(dt: config.dt) != nil else { throw .burnTooLong(impulse.shipID) }
            guard activeBurn(for: impulse.shipID) == nil else { throw .burnOverlap(impulse.shipID) }
            guard let burn = ActiveBurn(impulse, dt: config.dt), burn.startStep < step, step < burn.endStep else {
                throw .invalidArgument("a burn that isn't under way")
            }
            activeBurns.append(burn)
        }
        for impulse in pendingInputs { try schedule(impulse) }
    }

    /// A copy of a world with only the bodies at `keep` (ascending indices,
    /// every massive body among them). Caches and event state carry over, and
    /// so do the inputs and burns of every ship kept.
    private init(_ w: World, keeping keep: [Int]) {
        config = w.config
        step = w.step
        bodies = keep.map { w.bodies[$0] }
        accelerations = keep.map { w.accelerations[$0] }
        startPositions = keep.map { w.startPositions[$0] }
        let kept = bodies
        massiveIndices = kept.indices.filter { kept[$0].kind == .massive }
        shipIndices = kept.indices.filter { kept[$0].kind == .ship }
        railedIndices = Self.railedIndices(kept)
        contactPairs = w.contactPairs
        contacts = w.contacts
        if shipIndices.count == w.shipIndices.count {
            pendingInputs = w.pendingInputs
            activeBurns = w.activeBurns
            encounters = w.encounters
        } else {
            let ships = shipIndices.map { kept[$0].id }
            pendingInputs = w.pendingInputs.filter { ships.contains($0.shipID) }
            activeBurns = w.activeBurns.filter { ships.contains($0.shipID) }
            let m = w.massiveIndices.count
            encounters = []
            for (row, s) in w.shipIndices.enumerated() where ships.contains(w.bodies[s].id) {
                encounters += w.encounters[(row * m)..<((row + 1) * m)]
            }
        }
    }

    /// A copy of `w` with `ship` (an uncrashed ship, its id not in `w`) put in
    /// at body index `at`. Everything known about the other bodies carries over.
    private init(_ w: World, inserting ship: Body, at: Int) {
        config = w.config
        step = w.step
        pendingInputs = w.pendingInputs
        activeBurns = w.activeBurns
        contacts = w.contacts
        var all = w.bodies
        all.insert(ship, at: at)
        bodies = all
        massiveIndices = all.indices.filter { all[$0].kind == .massive }
        shipIndices = all.indices.filter { all[$0].kind == .ship }
        railedIndices = Self.railedIndices(all)
        contactPairs = w.contactPairs
        accelerations = w.accelerations
        accelerations.insert(.zero, at: at)
        startPositions = w.startPositions
        startPositions.insert(ship.position, at: at)
        let m = w.massiveIndices.count
        let row = w.shipIndices.count { $0 < at }
        encounters = w.encounters
        encounters.insert(contentsOf: Array(repeating: EncounterState(), count: m), at: row * m)
        accelerations[at] = acceleration(ofBodyAt: at)
    }

    // MARK: Ships that come and go

    /// This world with `ship` added at the current step. Nothing is attracted
    /// by a ship, so every other body evolves bit-identically with or without
    /// it; and the ship moves exactly as if it had been in this state in the
    /// world all along (only the close encounters it is already in begin anew).
    /// A ship added inside a massive body crashes at the start of the next step.
    ///
    /// Not an input: a caller that replays (cycler's rules) must log what it
    /// adds and removes, and do the same between the same steps.
    public func adding(_ ship: Body) throws(SimError) -> World {
        guard ship.kind == .ship else { throw .notAShip(ship.id) }
        guard ship.crash == nil else { throw .shipCrashed(ship.id) }
        try ship.validate()
        guard index(of: ship.id) == nil else { throw .duplicateBody(ship.id) }
        let at = bodies.firstIndex { $0.id > ship.id } ?? bodies.count
        return World(self, inserting: ship, at: at)
    }

    /// This world without the ships `ids` (flying or crashed), and without
    /// their pending inputs and active burns, at the current step. Every other
    /// body evolves bit-identically to how it would have with them present.
    /// Throws, for the first id at fault, if one isn't here or isn't a ship.
    public func removing(ships ids: [BodyID]) throws(SimError) -> World {
        for id in ids {
            guard let b = body(id) else { throw .unknownBody(id) }
            guard b.kind == .ship else { throw .notAShip(id) }
        }
        return ids.isEmpty ? self : World(self, keeping: bodies.indices.filter { !ids.contains(bodies[$0].id) })
    }

    // MARK: Rails

    /// `bodies` ascending by id, ids unique.
    private static func validateRails(_ bodies: [Body], dt: Double) throws(SimError) {
        for b in bodies {
            guard let rail = b.rail else { continue }
            guard rail.isValid(dt: dt), let host = bodies.first(where: { $0.id == rail.host }),
                  host.kind == .massive, host.pinned || (host.rail != nil && host.id < b.id)
            else { throw .invalidRail(b.id) }
        }
    }

    /// `bodies` with valid rails.
    private static func railedIndices(_ bodies: [Body]) -> [RailedIndex] {
        bodies.indices.compactMap { i in
            guard let rail = bodies[i].rail, let h = bodies.firstIndex(where: { $0.id == rail.host }) else { return nil }
            return RailedIndex(body: i, host: h, rail: rail)
        }
    }

    /// Every pair of massive bodies, in ascending id order, except those on
    /// rails that can never touch.
    private static func contactPairs(_ bodies: [Body], _ massive: [Int]) -> [ContactPair] {
        massive.indices.flatMap { a in
            massive.indices.dropFirst(a + 1).compactMap { c in
                railsKeepApart(bodies[massive[a]], bodies[massive[c]], in: bodies) ? nil : ContactPair(a: a, c: c)
            }
        }
    }

    /// Whether two bodies can never touch because of their rails: one rides
    /// round the other, or both round the same body, on circles further apart
    /// than their radii. Only for a pinned centre; the margin is far above the
    /// rounding of a position.
    private static func railsKeepApart(_ a: Body, _ c: Body, in bodies: [Body]) -> Bool {
        let gap: Double, centre: BodyID
        switch (a.rail, c.rail) {
        case let (ra?, rc?) where ra.host == rc.host: (gap, centre) = (abs(ra.radius - rc.radius), ra.host)
        case let (ra?, _) where ra.host == c.id: (gap, centre) = (ra.radius, c.id)
        case let (_, rc?) where rc.host == a.id: (gap, centre) = (rc.radius, a.id)
        default: return false
        }
        guard let host = bodies.first(where: { $0.id == centre }), host.pinned else { return false }
        let reach = host.position.length + max(a.rail?.radius ?? 0, c.rail?.radius ?? 0)
        return gap > a.radius + c.radius + 1e-9 * reach
    }

    /// Puts every railed body where its rail is at `step`, hosts first.
    private mutating func placeRails(at step: Int) {
        for r in railedIndices {
            let s = r.rail.state(atStep: step, dt: config.dt,
                                 hostPosition: bodies[r.host].position, hostVelocity: bodies[r.host].velocity)
            bodies[r.body].position = s.position
            bodies[r.body].velocity = s.velocity
        }
    }

    /// This world without its particles. Particles feel gravity but exert
    /// none, take no inputs and are never in an event, so every other body
    /// (and every event) evolves bit-identically with or without them: a
    /// prediction that only needs ships and massive bodies can drop them.
    public func withoutParticles() -> World {
        let keep = bodies.indices.filter { bodies[$0].kind != .particle }
        return keep.count == bodies.count ? self : World(self, keeping: keep)
    }

    /// This world without its particles except `ids` (0010: a particle's own
    /// future path). Same exactness as `withoutParticles()`: a particle
    /// exerts no force on anything, so each one kept moves bit-identically
    /// whichever others are dropped.
    public func withoutParticles(except ids: [BodyID]) -> World {
        let keep = bodies.indices.filter { bodies[$0].kind != .particle || ids.contains(bodies[$0].id) }
        return keep.count == bodies.count ? self : World(self, keeping: keep)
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

    /// The finite burn `id` is executing, if any.
    public func activeBurn(for id: BodyID) -> ActiveBurn? { activeBurns.first { $0.shipID == id } }

    // MARK: Inputs

    /// Schedules an impulse or burn. Throws for an unknown id, a body that
    /// isn't a ship (massive or particle), a crashed ship, a non-finite
    /// delta-v, a step before the current one, a finite burn with a bad
    /// acceleration or an unrepresentable duration, or a finite burn that
    /// overlaps another burn of the same ship (active, or pending with an
    /// overlapping span of steps).
    /// An impulse at the current step applies at the start of the next advance.
    public mutating func schedule(_ impulse: Impulse) throws(SimError) {
        guard impulse.atStep >= step else { throw .stepInPast(requested: impulse.atStep, current: step) }
        guard let i = index(of: impulse.shipID) else { throw .unknownBody(impulse.shipID) }
        guard bodies[i].kind == .ship else { throw .notAShip(impulse.shipID) }
        guard bodies[i].crash == nil else { throw .shipCrashed(impulse.shipID) }
        guard impulse.deltaV.x.isFinite, impulse.deltaV.y.isFinite else { throw .nonFiniteImpulse(impulse.shipID) }
        if case let .finite(a) = impulse.thrust {
            guard a.isFinite, a > 0 else { throw .invalidThrust(impulse.shipID) }
            let dt = config.dt
            // Checked before any conversion or addition can trap.
            guard let end = impulse.checkedEndStep(dt: dt) else { throw .burnTooLong(impulse.shipID) }
            if end > impulse.atStep {
                if let active = activeBurn(for: impulse.shipID), active.endStep > impulse.atStep {
                    throw .burnOverlap(impulse.shipID)
                }
                for p in pendingInputs where p.shipID == impulse.shipID && p.isBurn
                    && p.atStep < end && impulse.atStep < p.endStep(dt: dt) {
                    throw .burnOverlap(impulse.shipID)
                }
            }
        }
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
        resolveOverlaps(events: &events)
        applyDueInputs(events: &events)
        for i in bodies.indices { startPositions[i] = bodies[i].position }

        let dt = config.dt
        let halfDt = dt * 0.5
        applyThrustHalfKick()
        for i in bodies.indices where bodies[i].isFree {
            bodies[i].velocity = bodies[i].velocity + accelerations[i] * halfDt
            bodies[i].position = bodies[i].position + bodies[i].velocity * dt
        }
        placeRails(at: step + 1)
        computeAccelerations()
        for i in bodies.indices where bodies[i].isFree {
            bodies[i].velocity = bodies[i].velocity + accelerations[i] * halfDt
        }
        applyThrustHalfKick()
        step += 1

        followHosts()
        detectShipEvents(events: &events)
        updateMassiveContacts(events: &events)
        endBurns()
    }

    /// Half of this step's thrust Δv for every burning ship (the step that
    /// starts at `step`). Burns are only active on free ships.
    private mutating func applyThrustHalfKick() {
        for burn in activeBurns {
            guard let i = index(of: burn.shipID), bodies[i].isFree else { continue }
            bodies[i].velocity = bodies[i].velocity + burn.deltaV(forStepAt: step) * 0.5
        }
    }

    /// Drops burns that have delivered their Δv or whose ship crashed.
    private mutating func endBurns() {
        guard !activeBurns.isEmpty else { return }
        let kept = activeBurns.filter { burn in
            step < burn.endStep && index(of: burn.shipID).map { bodies[$0].crash == nil } == true
        }
        if kept.count != activeBurns.count { activeBurns = kept }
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
            } else if impulse.isBurn {
                if let burn = ActiveBurn(impulse, dt: config.dt) { activeBurns.append(burn) }
            } else {
                bodies[i].velocity = bodies[i].velocity + impulse.deltaV
            }
        }
        if applied > 0 { pendingInputs.removeFirst(applied) }
    }

    /// Recomputes every body's acceleration (`acceleration(ofBodyAt:)`).
    mutating func computeAccelerations() {
        for i in bodies.indices { accelerations[i] = acceleration(ofBodyAt: i) }
    }

    /// The acceleration of the body at index `i` from the massive bodies,
    /// summed in ascending id order: a pure function of the positions. Zero
    /// for a body that isn't integrated (pinned, railed or crashed).
    @inline(__always)
    private func acceleration(ofBodyAt i: Int) -> Vec2 {
        let g = config.gravitationalConstant
        let eps2 = config.softening * config.softening
        let minD = config.minimumForceDistance
        let minD2 = minD * minD
        guard bodies[i].isFree else { return .zero }
        let p = bodies[i].position
        var ax = 0.0, ay = 0.0
        for j in massiveIndices where j != i {
            let q = bodies[j].position
            let dx = q.x - p.x, dy = q.y - p.y
            let raw2 = dx * dx + dy * dy
            // Coincident centres: no defined direction, no force.
            guard raw2 > 0 else { continue }
            // Below minimumForceDistance the distance is clamped, so a
            // near-zero separation can't make the force inf/NaN.
            let d2 = max(raw2 + eps2, minD2)
            let s = g * bodies[j].mass / (d2 * d2.squareRoot())
            ax += s * dx
            ay += s * dy
        }
        return Vec2(ax, ay)
    }

    /// Crashed ships ride along with the body they hit.
    private mutating func followHosts() {
        for s in shipIndices {
            guard let crash = bodies[s].crash, let h = index(of: crash.body) else { continue }
            bodies[s].position = bodies[h].position + crash.offset
            bodies[s].velocity = bodies[h].velocity
        }
    }

    /// Ships touching a massive body at the start of a step crash before
    /// any force is applied (a ship created inside a planet would otherwise
    /// feel an enormous force and be flung out before collision detection).
    private mutating func resolveOverlaps(events: inout [Event]) {
        for s in shipIndices where bodies[s].crash == nil {
            for b in massiveIndices {
                let rel = bodies[s].position - bodies[b].position
                let contact = bodies[s].radius + bodies[b].radius
                if rel.lengthSquared <= contact * contact {
                    crash(ship: s, into: b, direction: rel, contact: contact)
                    events.append(Event(step: step, kind: .collision(body: bodies[s].id, with: bodies[b].id)))
                    break
                }
            }
        }
    }

    /// Earliest fraction `t` ∈ [0, 1] of the step at which the ship–body
    /// separation, moving linearly from `rel0` to `rel1`, reaches `contact`;
    /// nil if it doesn't. The direction of contact is returned too.
    private static func sweptContact(rel0: Vec2, rel1: Vec2, contact: Double) -> (t: Double, direction: Vec2)? {
        let r2 = contact * contact
        if rel0.lengthSquared <= r2 { return (0, rel0) }
        let d = rel1 - rel0
        let a = d.lengthSquared
        if a > 0 {
            let b = 2 * rel0.dot(d)
            let c = rel0.lengthSquared - r2
            let disc = b * b - 4 * a * c
            if b < 0, disc >= 0 {
                let t = (-b - disc.squareRoot()) / (2 * a)
                if t >= 0, t <= 1 { return (t, rel0 + d * t) }
            }
        }
        // Rounding can put the root just past 1 although the end point touches.
        if rel1.lengthSquared <= r2 { return (1, rel1) }
        return nil
    }

    private mutating func detectShipEvents(events: inout [Event]) {
        let factor = config.closeEncounterFactor
        let m = massiveIndices.count
        for (row, s) in shipIndices.enumerated() where bodies[s].crash == nil {
            // Collisions: earliest swept contact; ties go to the lower id.
            var hit: (t: Double, body: Int, direction: Vec2)?
            for b in massiveIndices {
                let rel0 = startPositions[s] - startPositions[b]
                let rel1 = bodies[s].position - bodies[b].position
                let contact = bodies[s].radius + bodies[b].radius
                if let c = Self.sweptContact(rel0: rel0, rel1: rel1, contact: contact), c.t < (hit?.t ?? .infinity) {
                    hit = (c.t, b, c.direction)
                }
            }
            if let hit {
                crash(ship: s, into: hit.body, direction: hit.direction, contact: bodies[s].radius + bodies[hit.body].radius)
                events.append(Event(step: step, kind: .collision(body: bodies[s].id, with: bodies[hit.body].id)))
                continue
            }

            guard factor > 0 else { continue }
            for (col, b) in massiveIndices.enumerated() {
                let d = (bodies[s].position - bodies[b].position).length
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
                    // Leaving while still approaching: the last sample inside
                    // was the closest.
                    if !state.receding {
                        events.append(Event(step: step - 1, kind: .closestApproach(ship: bodies[s].id, body: bodies[b].id, distance: state.distance)))
                    }
                    events.append(Event(step: step, kind: .encounterEnded(ship: bodies[s].id, body: bodies[b].id)))
                    state = EncounterState()
                }
                encounters[k] = state
            }
        }
    }

    /// Marks ship `s` crashed on body `b`: it sits on `b`'s surface along
    /// `direction` (the line of contact; straight "east" if that is zero).
    private mutating func crash(ship s: Int, into b: Int, direction: Vec2, contact: Double) {
        let len = direction.length
        let dir = len > 0 ? direction * (1 / len) : Vec2(1, 0)
        let offset = dir * contact
        bodies[s].crash = Body.Crash(body: bodies[b].id, step: step, offset: offset)
        bodies[s].position = bodies[b].position + offset
        bodies[s].velocity = bodies[b].velocity
        accelerations[s] = .zero
    }

    /// Massive–massive contacts: reported once when they start.
    private mutating func updateMassiveContacts(events: inout [Event]) {
        let m = massiveIndices.count
        for pair in contactPairs {
            let ia = massiveIndices[pair.a], ic = massiveIndices[pair.c]
            let d = (bodies[ia].position - bodies[ic].position).length
            let touching = d <= bodies[ia].radius + bodies[ic].radius
            if touching, !contacts[pair.a * m + pair.c] {
                events.append(Event(step: step, kind: .collision(body: bodies[ia].id, with: bodies[ic].id)))
            }
            contacts[pair.a * m + pair.c] = touching
        }
    }
}
