import SlingCore

/// The rules of cycler, as two pure functions of the state and the world:
/// `apply` for what the player does, before a step's physics, and `afterStep`
/// for everything else, after it (web/src/game/cycler.ts, `cyclerRules`).
///
/// Skimming and beaming never touch a probe's motion. What does is in
/// Motion.swift, and goes through the engine's inputs.
///
/// Nothing here reads the clock, random numbers or an unordered collection:
/// probes, rocks and stations are walked in array order.
enum CyclerRules {
    // MARK: Before the step

    /// Does `action` at the world's current step, or nothing if it can't be done.
    static func apply(_ action: CyclerAction, state s: inout CyclerState, world: inout World, events: inout [CyclerEvent]) {
        let step = world.step, dt = world.config.dt
        switch action {
        case let .launch(launch):
            let load = launch.load ?? s.defaultLoad, id = s.nextID
            guard launch.isValid, s.canLaunch(load),
                  let with = try? world.adding(probeBody(id: id, direction: launch.direction, dv: launch.dv, atStep: step, system: s.system, dt: dt))
            else { return }
            world = with
            s.nextID = BodyID(id.rawValue + 1)
            s.probes.append(Probe(id: id, born: step, load: load, config: s.config))
            events.append(.launch(probe: id, load: load))

        case let .nudge(nudge):
            guard let i = s.index(ofProbe: nudge.probe) else { return }
            _ = commitNudge(nudge, on: &s.probes[i], world: &world)

        case let .retire(id):
            guard let i = s.index(ofProbe: id), let body = world.body(id) else { return }
            lose(s.probes[i], body, .retired, state: &s, world: world, events: &events)
            s.probes.remove(at: i)
            remove([id], from: &world)

        case let .deploy(id):
            guard let i = s.index(ofProbe: id), let seed = s.probes[i].seed, let body = world.body(id), body.crash == nil,
                  let slot = (0..<Cycler.stationSlots).first(where: { slot in !s.stations.contains { $0.id.slot == slot } }),
                  let track = deployOrbit(position: body.position, velocity: body.velocity, atStep: step, config: s.config, system: s.system, dt: dt)
            else { return }
            let station = StationID(slot: slot)
            s.stations.append(Station(id: station, kind: seed, orbit: track.orbit, born: step, snap: track.snap))
            s.probes.remove(at: i)
            // The slot may have been another gate's: nobody is inside this one yet.
            for k in s.probes.indices { s.probes[k].insideGates[station] = false }
            remove([id], from: &world)
            events.append(.deploy(probe: id, station: station, seed: seed, snap: track.snap, position: body.position))

        case let .reclaim(id):
            guard let i = s.stations.firstIndex(where: { $0.id == id }) else { return }
            let station = s.stations.remove(at: i)
            s.returningSeeds.append(.init(kind: station.kind, until: step + steps(Cycler.reclaimCooldown, dt)))
            events.append(.reclaim(station: id, seed: station.kind, position: station.orbit.position(atStep: Double(step), dt: dt)))

        case let .aimGate(id, turn):
            guard turn.isFinite, let i = s.stations.firstIndex(where: { $0.id == id }), s.stations[i].kind == .gate else { return }
            s.stations[i].turn = turn
        }
    }

    // MARK: After the step

    static func afterStep(state s: inout CyclerState, world: inout World, events: inout [CyclerEvent]) {
        let step = world.step, dt = world.config.dt
        guard s.finished == nil else { return keepFlying(state: &s, world: &world, events: &events) }
        cool(&s, step: step, events: &events)
        rollFlow(&s.flow, second: step / steps(1, dt))
        noticeNudges(&s, world: world, events: &events)
        let comet = Comet.present(at: Double(step) * dt, config: s.config, system: s.system)
        if let comet, s.comet.number != comet.number {
            s.comet = .init(number: comet.number, ore: Comet.untouched)
            events.append(.comet(comet.number))
        }

        let aura = s.aura, lost = s.system.lost
        var gone: [BodyID] = []
        for i in s.probes.indices {
            let id = s.probes[i].id
            guard let body = world.body(id) else { continue }
            let isBuilder = s.probes[i].isBuilder
            if isBuilder, let planet = arrival(of: body, rings: s.rings, system: s.system, world: world) {
                convert(planet, by: id, at: body.position, state: &s, step: step, dt: dt, events: &events)
                gone.append(id)
                continue
            }
            if let reason = loss(of: body, lost: lost) {
                lose(s.probes[i], body, reason, state: &s, world: world, events: &events)
                gone.append(id)
                continue
            }
            if !isBuilder, !s.stations.isEmpty,
               let fired = gateStep(s.stations, inside: &s.probes[i].insideGates, body: body, world: &world, config: s.config) {
                events.append(.gate(probe: id, station: fired))
            }
            // The game may have finished in this very step, by a probe before this one: then this one only flies on, as in `keepFlying`.
            guard s.finished == nil else { continue }
            let tell = (step + id.rawValue) % Cycler.eventEvery == 0
            if s.probes[i].isProbe { skim(&s, probe: i, body: body, comet: comet, step: step, dt: dt, tell: tell, events: &events) }
            visit(&s, probe: i, body: body, aura: aura, world: world, tell: tell, events: &events)
            if !isBuilder, s.finished == nil { sling(&s.probes[i], body: body, system: s.system, world: world, config: s.config, events: &events) }
        }
        if !gone.isEmpty {
            s.probes.removeAll { gone.contains($0.id) }
            remove(gone, from: &world)
        }
        // (told last of all, after whoever was still lost or pushed by a gate in this step)
        guard s.finished == nil else { return events.append(.finished) }

        lightSlots(&s, events: &events)
        while s.stageDue {
            s.stage += 1
            events.append(.stage(s.stage))
        }
        if s.config.renewal == .slowRegen, step % Cycler.eventEvery == 0 { regrow(&s, step: step, dt: dt) }
    }

    /// After a finished game's step: what flies goes on flying, gates push it (a preview has them
    /// push it), and it can be lost. It skims nothing and hands nothing over, and Tide is as it was.
    private static func keepFlying(state s: inout CyclerState, world: inout World, events: inout [CyclerEvent]) {
        let lost = s.system.lost
        var gone: [BodyID] = []
        for i in s.probes.indices {
            let id = s.probes[i].id
            guard let body = world.body(id) else { continue }
            if let reason = loss(of: body, lost: lost) {
                lose(s.probes[i], body, reason, state: &s, world: world, events: &events)
                gone.append(id)
            } else if !s.stations.isEmpty,
                      let fired = gateStep(s.stations, inside: &s.probes[i].insideGates, body: body, world: &world, config: s.config) {
                events.append(.gate(probe: id, station: fired))
            }
        }
        guard !gone.isEmpty else { return }
        s.probes.removeAll { gone.contains($0.id) }
        remove(gone, from: &world)
    }

    /// Lost probes' slots light again; seeds and the builder arrive back at Tide.
    private static func cool(_ s: inout CyclerState, step: Int, events: inout [CyclerEvent]) {
        let lit = s.cooling.firstIndex { $0 > step } ?? s.cooling.count
        if lit > 0 { s.cooling.removeFirst(lit) }
        if let back = s.builderBack, back <= step {
            s.builderBack = nil
            events.append(.builderReady)
        }
        guard !s.returningSeeds.isEmpty else { return }
        for seed in s.returningSeeds where seed.until <= step { events.append(.seedReady(seed.kind)) }
        s.returningSeeds.removeAll { $0.until <= step }
    }

    /// When a new second begins, the oldest falls out of the minute.
    private static func rollFlow(_ flow: inout CyclerState.Flow, second: Int) {
        guard second != flow.second else { return }
        flow.peak = max(flow.peak, flow.buckets.reduce(0, +))
        let window = Cycler.flowWindow
        for k in stride(from: max(flow.second + 1, second - window + 1), through: second, by: 1) { flow.buckets[k % window] = 0 }
        flow.second = second
        // (added up afresh, so what is left is exactly what the buckets hold)
        flow.rate = flow.buckets.reduce(0, +)
    }

    /// A nudge whose burn began with this step undoes the probe's streak, unless
    /// it is a gentle one. (A burn already over took one step: too small to count.)
    private static func noticeNudges(_ s: inout CyclerState, world: World, events: inout [CyclerEvent]) {
        for burn in world.activeBurns where burn.startStep == world.step - 1 {
            guard let i = s.index(ofProbe: burn.shipID), s.probes[i].isProbe,
                  undoesAttunement(dv: burn.impulse.deltaV.length, s.config) else { continue }
            if s.probes[i].isAttuned(s.config) { events.append(.detune(probe: burn.shipID)) }
            s.probes[i].streak = 0
        }
    }

    /// Every rock in reach gives, nearer and slower gives more. So does a
    /// comet's dust: the same, from further off, and worth far more.
    private static func skim(
        _ s: inout CyclerState, probe i: Int, body: Body, comet: Comet?, step: Int, dt: Double, tell: Bool, events: inout [CyclerEvent]
    ) {
        let c = s.config, probe = s.probes[i], reach = probe.reach(c), boost = probe.overdriveEnd > step ? c.overdriveBoost : 1
        let r = body.position.length
        var hold = Hold(cargo: probe.cargo, worth: probe.worth, capacity: probe.hold(c))
        for k in s.rocks.indices {
            // (most rocks are ruled out by their distance from the star alone)
            guard abs(s.rocks[k].track.radius - r) < reach, s.rocks[k].ore > 0, hold.takes(grade: s.rocks[k].grade) else { continue }
            let track = s.rocks[k].track, grade = s.rocks[k].grade
            let at = track.position(atStep: Double(step), dt: dt), d = (body.position - at).length
            guard d < reach else { continue }
            let speed = (body.velocity - track.velocity(at: at)).length
            let take = min(s.rocks[k].ore, skimFlow(c, distance: d, relativeSpeed: speed, reach: reach) * boost * dt)
            s.rocks[k].ore -= take
            s.rocks[k].touched = step
            hold.stow(take, grade: grade)
            if tell, take > 0 {
                events.append(.skim(probe: probe.id, source: .rock(k), amount: take * Double(Cycler.eventEvery), grade: grade))
            }
        }
        let time = Double(step) * dt
        if let comet, (body.position - comet.position(at: time)).length < Cycler.cometTail {
            let far = reach * Cycler.cometReach
            for j in s.comet.ore.indices where s.comet.ore[j] > 0 && hold.takes(grade: comet.grade) {
                let mote = comet.mote(j, at: time, dt: dt), d = (body.position - mote.position).length
                guard d < far else { continue }
                let speed = (body.velocity - mote.velocity).length
                let take = min(s.comet.ore[j], skimFlow(c, distance: d, relativeSpeed: speed, reach: far) * boost * dt)
                s.comet.ore[j] -= take
                hold.stow(take, grade: comet.grade)
                if tell, take > 0 {
                    events.append(.skim(probe: probe.id, source: .mote(j), amount: take * Double(Cycler.eventEvery), grade: comet.grade))
                }
            }
        }
        s.probes[i].cargo = hold.cargo
        s.probes[i].worth = hold.worth
    }

    /// Home, a relay station or a panel: beam and recharge while passing.
    private static func visit(
        _ s: inout CyclerState, probe i: Int, body: Body, aura: Double, world: World, tell: Bool, events: inout [CyclerEvent]
    ) {
        let c = s.config, step = world.step, dt = world.config.dt
        guard let haven = haven(at: body.position, system: s.system, stations: s.stations, rings: s.rings, aura: aura, born: s.probes[i].born, step: step, config: c, dt: dt)?.haven else {
            // Out the other side: a pass that brought something counts toward attuning.
            if s.probes[i].gave > 0 {
                if s.probes[i].gave >= 1 {
                    s.probes[i].streak += 1
                    if s.probes[i].streak == c.attuneAfter { events.append(.attune(probe: s.probes[i].id)) }
                }
                s.probes[i].gave = 0
            }
            return
        }
        if s.probes[i].cargo > 0 {
            let cargo = s.probes[i].cargo, held = s.probes[i].worth
            let amount = min(cargo, c.beamRate * dt), worth = amount >= cargo ? held : (held * amount) / cargo
            s.probes[i].cargo -= amount
            s.probes[i].worth -= worth
            s.probes[i].gave += amount
            s.probes[i].brought += worth
            s.banked += worth
            s.total += worth
            s.flow.buckets[s.flow.second % Cycler.flowWindow] += worth
            s.flow.rate += worth
            if case let .relay(id) = haven, let k = s.stations.firstIndex(where: { $0.id == id }) { s.stations[k].relayed += worth }
            if tell || s.probes[i].cargo == 0 {
                events.append(.deliver(probe: s.probes[i].id, amount: amount, worth: worth, at: haven))
            }
            grow(&s, by: worth, step: step, events: &events)
        }
        refuel(&s.probes[i], by: c.rechargeRate * dt, c)
    }

    /// Where a probe at `position` can hand over at `step`, if anywhere, and how
    /// far that is: Tide's aura (not just after its launch), else a relay's reach
    /// (of two, the one unfolded last), else a panel (of which no two are in reach of
    /// each other: their planets' tracks are far apart). `readPath` asks the same of a path.
    static func haven(
        at position: Vec2, system: CyclerSystem, stations: [Station], rings: Rings, aura: Double, born: Int, step: Int, config c: CyclerConfig, dt: Double
    ) -> (haven: Haven, distance: Double)? {
        let home = (position - system.home.rail.state(atStep: step, dt: dt).position).length
        if home < aura { return Double(step - born) * dt > Cycler.launchGrace ? (.tide, home) : nil }
        for station in stations.reversed() where station.kind == .relay {
            let d = (position - station.orbit.position(atStep: Double(step), dt: dt)).length
            if d < c.relayRadius { return (.relay(station.id), d) }
        }
        for ring in rings {
            if let d = ring.distance(to: position, atStep: Double(step), dt: dt) { return (.panel(ring.planet), d) }
        }
        return nil
    }

    private static func refuel(_ p: inout Probe, by dv: Double, _ c: CyclerConfig) {
        p.fuel = max(p.fuel, min(p.tank(c), p.fuel + dv))
    }

    /// The nearest moment of a pass by a planet other than home gives fuel and an overdrive.
    private static func sling(
        _ p: inout Probe, body: Body, system: CyclerSystem, world: World, config c: CyclerConfig, events: inout [CyclerEvent]
    ) {
        for k in 1..<system.planets.count {
            let planet = system.planets[k]
            guard let at = world.body(planet.id)?.position,
                  let closeness = p.passes[k - 1].move(to: (body.position - at).length, zone: planet.slingRadius) else { continue }
            p.overdriveEnd = world.step + steps(c.overdriveSec, world.config.dt)
            events.append(.slingshot(probe: p.id, planet: planet.id, closeness: closeness))
            refuel(&p, by: c.slingshotCharge, c)
        }
    }

    // MARK: The endgame

    /// The builder becomes the beginning of a planet's panel. There is another for the next, if there is a next.
    private static func convert(
        _ planet: BodyID, by id: BodyID, at position: Vec2, state s: inout CyclerState, step: Int, dt: Double, events: inout [CyclerEvent]
    ) {
        guard let hub = s.system.planet(planet) else { return }
        s.rings.append(Ring(hub, born: step))
        if s.hasPlanetToConvert { s.builderBack = step + steps(Cycler.builderCooldown, dt) }
        events.append(.convert(probe: id, planet: planet, position: position))
    }

    /// Whatever is handed over, wherever, grows the oldest open ring as well (it is spent on
    /// nothing: all that worth does, it does besides). What is over when that closes goes to the
    /// next. When every other planet's is closed, Tide's own begins, and when that closes the game is finished.
    private static func grow(_ s: inout CyclerState, by worth: Double, step: Int, events: inout [CyclerEvent]) {
        var more = worth / s.system.ringCost
        while more > 0, let k = s.rings.firstIndex(where: { !$0.isClosed }) {
            let length = s.rings[k].length, built = s.rings[k].built + more
            guard built >= length else {
                s.rings[k].built = built
                return
            }
            s.rings[k].built = length
            more = built - length
            events.append(.ringClosed(s.rings[k].planet))
            if s.rings[k].planet == s.system.home.id {
                // (`afterStep` tells of it, at the end of the step)
                s.finished = step
            } else if s.isHomeDue {
                s.rings.append(Ring(s.system.home, born: step))
                events.append(.homeRing)
            }
        }
    }

    private static func lightSlots(_ s: inout CyclerState, events: inout [CyclerEvent]) {
        // (Not without end in one step, if the goal is next to nothing: what is over is for the next.)
        for _ in 0..<1000 {
            guard s.goal > 0, s.banked >= s.goal else { return }
            s.banked -= s.goal
            s.goal *= s.config.slotGrow
            if s.slots < s.config.maxProbes { s.slots += 1 }
            events.append(.slot(s.slots))
        }
    }

    /// Twelve steps' growth at once, for every rock left alone long enough.
    private static func regrow(_ s: inout CyclerState, step: Int, dt: Double) {
        let add = s.config.regenRate * dt * Double(Cycler.eventEvery), wait = steps(Cycler.regenAfter, dt)
        for k in s.rocks.indices where s.rocks[k].ore < s.rocks[k].cap && step - s.rocks[k].touched > wait {
            s.rocks[k].ore = min(s.rocks[k].cap, s.rocks[k].ore + add)
        }
    }

    // MARK: Losing one

    private static func lose(
        _ p: Probe, _ body: Body, _ reason: LossReason, state s: inout CyclerState, world: World, events: inout [CyclerEvent]
    ) {
        let dt = world.config.dt
        events.append(.lost(probe: p.id, reason: reason, position: body.position, velocity: body.velocity))
        // A seed is never gone for good, nor is the builder: it is back at Tide after a moment.
        if p.isBuilder { s.builderBack = world.step + steps(Cycler.builderCooldown, dt) }
        else if let seed = p.seed { s.returningSeeds.append(.init(kind: seed, until: world.step + steps(Cycler.seedCooldown, dt))) }
        else { s.cooling.append(world.step + steps(Cycler.cooldown, dt)) }
    }

    /// Takes away ships known to be there.
    private static func remove(_ ids: [BodyID], from world: inout World) {
        do { world = try world.removing(ships: ids) } catch { preconditionFailure("removing \(ids): \(error)") }
    }

    /// Whole steps in `seconds`.
    static func steps(_ seconds: Double, _ dt: Double) -> Int { Int((seconds / dt).rounded()) }
}
