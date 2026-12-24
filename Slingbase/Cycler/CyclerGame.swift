import CyclerCore
import Foundation
import SlingCore

extension Cycler.Planet {
    /// Where it is at `step` (fractions allowed). For drawing: the rules ask its `rail`.
    func position(atStep step: Double) -> Vec2 {
        let angle = rail.phase + rail.angularSpeed * (step * Cycler.engine.dt)
        return Vec2(orbitRadius * cos(angle), orbitRadius * sin(angle))
    }
}

/// Where a probe has been: its last places, every few steps, in fixed arrays.
final class WakeLog {
    /// Steps between samples, and samples kept: about 21 s of flight.
    static let every = 24, capacity = 106

    fileprivate(set) var owner: BodyID?
    /// Bumped by every sample.
    private(set) var version = 0
    private(set) var count = 0
    private var head = 0
    private var steps = [Int](repeating: 0, count: capacity)
    private var places = [Vec2](repeating: .zero, count: capacity)
    private var speeds = [Double](repeating: 0, count: capacity)
    private var loads = [Double](repeating: 0, count: capacity)

    fileprivate func begin(_ id: BodyID) {
        owner = id
        count = 0
        version += 1
    }

    fileprivate func push(step: Int, at place: Vec2, speed: Double, load: Double) {
        steps[head] = step
        places[head] = place
        speeds[head] = speed
        loads[head] = load
        head = (head + 1) % Self.capacity
        count = min(count + 1, Self.capacity)
        version += 1
    }

    /// The `k`-th newest sample. `load`: how full the hold was, 0...1.
    subscript(k: Int) -> (step: Int, place: Vec2, speed: Double, load: Double) {
        let i = (head - 1 - k + 2 * Self.capacity) % Self.capacity
        return (steps[i], places[i], speeds[i], loads[i])
    }
}

/// A game of cycler as the app runs it: the session, its clock, the launch or
/// nudge being aimed, the probe in hand, and the roads worked out ahead. No drawing and no SpriteKit;
/// `CyclerScene` hands it frames and fingers, and draws what it holds.
///
/// It touches the session in two ways only: whole steps, and logged actions.
@MainActor
final class CyclerGame {
    private(set) var session: CyclerSession
    private(set) var clock = CyclerClock()
    /// Real seconds played (a gap counts as one short frame).
    private(set) var time = 0.0

    /// The finger pulling back from Tide or on a probe, if one is.
    private(set) var aim: CyclerAim?
    /// The probe in hand. It is always there: one that is lost is let go of.
    private(set) var picked: CyclerPick?
    /// The road of the probe in hand, or for a while, until `until`, of one last thrown.
    private(set) var look: (road: CyclerRoad, until: Double)?
    /// How long that is, s: straight from the aim, or worked out after it left.
    static let lookSeconds = 5.0, lateLookSeconds = 6.0
    /// And of one just let go of.
    static let letGoLookSeconds = 0.8
    /// The road of the probe in hand is worked out again this often, game s;
    /// and this soon if none has come.
    static let lookEvery = 8.0, lookAgain = 0.5

    /// Every event of the session, once, in order, after the steps of the frame it happened in.
    var onEvent: ((CyclerEvent) -> Void)?
    /// What a finger let go of, once it is logged. For sound and touch.
    var onCommit: ((CyclerAction) -> Void)?

    /// One for every probe and seed there can be; one without an owner is free.
    let wakes: [WakeLog]

    /// Where each probe was before the last step (the picture is between the two).
    private var before: [(id: BodyID, place: Vec2)] = []
    private let aimRunner = RoadRunner(), lookRunner = RoadRunner()
    private var aims = 0
    /// A launch let go of before its road was known: it is worked out once it has left.
    private var lookFor: BodyID?
    /// The step the road of the probe in hand was last asked for at.
    private var lookAsked = 0

    init(config: CyclerConfig = CyclerConfig()) {
        session = CyclerSession(config: config)
        let seeds = SeedKind.allCases.reduce(0) { $0 + Cycler.seedStages($1).count }
        wakes = (0..<config.maxProbes + seeds).map { _ in WakeLog() }
        before.reserveCapacity(wakes.count)
    }

    var state: CyclerState { session.state }
    var dt: Double { Cycler.engine.dt }
    /// The moment on screen, in steps: between the last two.
    var now: Double { Double(session.step) - 1 + clock.part }

    // MARK: Where things are

    /// Where a body is at the moment on screen. Nil once it is gone.
    func place(_ id: BodyID) -> Vec2? {
        if id == Cycler.star { return .zero }
        if let planet = Cycler.planets.first(where: { $0.id == id }) { return planet.position(atStep: now) }
        guard let body = session.world.body(id) else { return nil }
        // (one launched in the last step has nowhere it was)
        guard let old = before.first(where: { $0.id == id }) else { return body.position }
        return Interpolation.lerp(old.place, body.position, clock.part)
    }

    func wake(of id: BodyID) -> WakeLog? { wakes.first { $0.owner == id } }

    // MARK: Frames

    /// One frame, `seconds` after the last. However long that was, the game
    /// goes on from where it was: it never races to catch up.
    /// Returns the game seconds that passed.
    @discardableResult
    func frame(seconds: Double) -> Double {
        let real = seconds.isFinite ? min(max(seconds, 0), SimClock.maxFrameSeconds) : 0
        time += real
        // A pick doesn't outstay its use; a hand on something keeps it.
        if aim != nil { keepPick() } else if let picked, time > picked.until { unpick() }
        let ran = clock.advance(seconds: real, toward: rate, dt: dt)
        for _ in 0..<ran.steps { stepOnce() }
        for event in session.takeEvents() { heard(event) }
        lookAhead()
        return ran.gameSeconds
    }

    /// The clock's rate: slow under a finger.
    private var rate: Double {
        let config = state.config
        return switch aim?.target {
        case nil: config.speed
        case .tide: config.aimTimeScale
        case .probe: config.nudgeTimeScale
        }
    }

    private func stepOnce() {
        before.removeAll(keepingCapacity: true)
        for probe in session.state.probes {
            if let body = session.world.body(probe.id) { before.append((probe.id, body.position)) }
        }
        session.stepOnce()
        let step = session.step
        for probe in session.state.probes {
            guard let body = session.world.body(probe.id) else { continue }
            var log = wake(of: probe.id)
            let fresh = log == nil
            if fresh {
                log = wakes.first { $0.owner == nil }
                log?.begin(probe.id)
            }
            // (not all of them on the same step)
            guard let log, fresh || (step + 5 * probe.id.rawValue) % WakeLog.every == 0 else { continue }
            log.push(step: step, at: body.position, speed: body.velocity.length,
                     load: probe.cargo / probe.hold(session.state.config))
        }
        for log in wakes where log.owner != nil && !session.state.probes.contains(where: { $0.id == log.owner }) { log.owner = nil }
    }

    private func heard(_ event: CyclerEvent) {
        switch event {
        case let .launch(id, _) where id == lookFor:
            lookFor = nil
            askForLook(at: id)
        case let .lost(id, _, _, _), let .deploy(id, _, _, _, _):
            // There is nothing left to pull on.
            if aim?.probe == id { cancelPull() }
            if picked?.id == id { unpick() }
        default: break
        }
        onEvent?(event)
    }

    // MARK: Picking

    /// From now on a pull anywhere is for this one, and its road stays up.
    func pick(_ id: BodyID) {
        guard session.world.body(id) != nil, state.probe(id) != nil else { return }
        picked = CyclerPick(id: id, since: time, until: time + CyclerTouch.pickSeconds)
        if look?.road.probe != id { look = nil }
        lookFor = nil
        lookRunner.cancel()
        askForLook(at: id)
    }

    func unpick() {
        guard let id = picked?.id else { return }
        picked = nil
        if look?.road.probe == id { look?.until = time + Self.letGoLookSeconds }
        lookFor = nil
        lookRunner.cancel()
    }

    /// Something is being done with the pick: it stays a little longer.
    func keepPick() {
        guard let until = picked?.until else { return }
        picked?.until = max(until, time + CyclerTouch.afterNudge)
    }

    /// A finger turned out to mean something else: what was picked before it came is picked again.
    func restorePick(_ id: BodyID?) {
        guard id != picked?.id else { return }
        if let id, state.probe(id) != nil { pick(id) } else { unpick() }
    }

    /// Lets it go for good; its slot lights again after a while.
    func retire(_ id: BodyID) { try? session.commit(.retire(id)) }

    private func askForLook(at id: BodyID) {
        lookAsked = session.step
        lookRunner.ask(.probe(id), of: session) { [weak self] road in
            guard let self, session.world.body(id) != nil else { return }
            look = (road, time + Self.lateLookSeconds)
        }
    }

    // MARK: Nudging

    /// Nudge Δv a probe has left, less what nudges logged but not yet done will take.
    private func fuel(of id: BodyID) -> Double {
        var left = state.probe(id)?.fuel ?? 0
        for entry in session.log.reversed() {
            guard entry.step >= session.step else { break }
            if case let .nudge(n) = entry.action, n.probe == id { left -= n.deltaV.length }
        }
        return max(0, left)
    }

    /// The most a nudge of it can be now. (The rules refuse one there isn't the
    /// fuel for, all of it: so none is ever asked for.)
    private func mostNudge(_ id: BodyID) -> Double { min(state.config.maxNudgeDv, fuel(of: id)) }

    /// A finger at `point` that will bend the orbit of `id`; `onIt`: it came down on it.
    func beginNudge(of id: BodyID, at point: Vec2, onIt: Bool) {
        guard state.probe(id) != nil else { return }
        aims += 1
        aim = CyclerAim(serial: aims, target: .probe(id), isOnTarget: onIt, start: point, finger: point)
    }

    // MARK: Launching

    /// Launches let go of that haven't left yet: each has a slot already.
    private var leaving: Int {
        var n = 0
        for entry in session.log.reversed() {
            guard entry.step >= session.step else { break }
            if case .launch = entry.action { n += 1 }
        }
        return n
    }

    /// Which probe a launch asked for now, to leave at `step`, will be. They are
    /// numbered as they leave, not as they were asked for: one waiting for a
    /// later step comes after it.
    private func probeID(leavingAt step: Int) -> BodyID {
        var n = state.nextID.rawValue
        for entry in session.log.reversed() {
            guard entry.step >= session.step else { break }
            if case .launch = entry.action, entry.step <= step { n += 1 }
        }
        return BodyID(n)
    }

    /// Whether Tide has a probe for a finger to throw.
    var canLaunch: Bool { state.slotsReady > leaving }

    /// What it would be. A heavy one already on its way out may have been the
    /// one that was due, so behind it goes a light one: that is never refused.
    private var load: Load { leaving == 0 ? state.defaultLoad : .light }

    /// A finger on Tide, at `point`. False, and nothing happens, with no slot ready.
    func beginPull(at point: Vec2) -> Bool {
        guard canLaunch else { return false }
        aims += 1
        aim = CyclerAim(serial: aims, target: .tide, isOnTarget: true, start: point, finger: point)
        return true
    }

    // MARK: The pull

    /// What the finger pulls moves this way, and this much of a push is all there is.
    private func handle(_ target: CyclerAim.Target) -> (velocity: Vec2, most: Double)? {
        switch target {
        case .tide: session.world.body(Cycler.tide).map { ($0.velocity, state.config.maxLaunchDv) }
        case let .probe(id): session.world.body(id).map { ($0.velocity, mostNudge(id)) }
        }
    }

    func movePull(to point: Vec2) {
        guard var a = aim else { return }
        defer { aim = a }
        a.finger = point
        a.power = Pull.strength(a.pull.length, full: a.target == .tide ? CyclerTouch.fullPull : CyclerTouch.fullNudge)
        guard a.power > 0, let (velocity, most) = handle(a.target), most >= Self.leastPush else {
            a.want = nil
            a.locked = false
            return
        }
        let config = state.config, way = config.slingshotDrag ? -1.0 : 1.0
        let d = Pull.detent(atan2(a.pull.y * way, a.pull.x * way), ahead: atan2(velocity.y, velocity.x))
        a.locked = d.locked
        a.want = .init(direction: Vec2(cos(d.angle), sin(d.angle)), dv: a.power * most)
        a.gentle = a.probe.flatMap(state.probe).map { $0.seed == nil && $0.streak > 0 } == true ? Pull.gentle(config.gentleNudge, most: most) : 0
    }

    /// With less Δv than this to give, a pull does nothing.
    private static let leastPush = 0.05

    /// Calls the pull off.
    func cancelPull() {
        aim = nil
        aimRunner.cancel()
    }

    /// What letting go of `a` would do, planned for `step`. Nil in the dead zone.
    private func plan(_ a: CyclerAim, forStep step: Int) -> CyclerRoad.Question? {
        guard let want = a.want else { return nil }
        switch a.target {
        case .tide:
            return .launch(PlannedLaunch(launch: Launch(direction: want.direction, dv: want.dv, load: load),
                                         step: step, id: probeID(leavingAt: step)))
        case let .probe(id):
            return .nudge(Nudge(probe: id, deltaV: want.direction * want.dv, startStep: step))
        }
    }

    /// Lets go: throws or pushes, unless the finger is back where the pull
    /// began. Gives what was done.
    @discardableResult
    func endPull() -> CyclerAction? {
        guard let a = aim else { return nil }
        cancelPull()
        // What was on screen is what flies, to the bit, as long as its moment hasn't passed.
        guard var doing = plan(a, forStep: session.step) else { return nil }
        var road: CyclerRoad?
        if let shown = a.shown, isStillGood(shown.question) {
            doing = shown.question
            road = shown
        }
        let action: CyclerAction, step: Int, id: BodyID
        switch doing {
        case let .launch(p):
            guard canLaunch else { return nil }
            (action, step, id) = (.launch(p.launch), p.step, p.id)
        case let .nudge(n):
            // (its fuel is set aside at once: it says itself when it burns)
            guard state.probe(n.probe) != nil else { return nil }
            (action, step, id) = (.nudge(n), session.step, n.probe)
        case .probe: return nil
        }
        guard (try? session.commit(action, atStep: step)) != nil else { return nil }
        // A road asked for before this doesn't have it in it.
        lookRunner.cancel()
        lookFor = nil
        lookAsked = session.step
        if let road {
            look = (road, time + Self.lookSeconds)
        } else {
            look = nil
            if a.target == .tide { lookFor = id } else { askForLook(at: id) }
        }
        // Done with it, unless another push follows soon.
        if a.probe != nil, picked?.id == a.probe { picked?.until = time + CyclerTouch.afterNudge }
        onCommit?(action)
        return action
    }

    /// A plan can still be carried out as it was drawn.
    private func isStillGood(_ plan: CyclerRoad.Question) -> Bool {
        guard let step = plan.step, step >= session.step else { return false }
        if case let .launch(p) = plan { return p.id == probeID(leavingAt: p.step) }
        return true
    }

    /// Keeps the road under the thumb true: worked out again when the thumb
    /// moves, or its moment is about to pass. The last whole one stays up
    /// meanwhile. And the road of the probe in hand, every few seconds.
    private func lookAhead() {
        if let look {
            let id = look.road.probe, gone = id < state.nextID && session.world.body(id) == nil
            if (time > look.until && id != picked?.id) || gone { self.look = nil }
        }
        if let picked, aim?.want == nil {
            let wait = look?.road.probe == picked.id ? Self.lookEvery : Self.lookAgain
            if Double(session.step - lookAsked) * dt > wait { askForLook(at: picked.id) }
        }
        guard let a = aim else { return }
        guard a.want != nil else {
            aim?.asked = nil
            aim?.ready = nil
            aim?.shown = nil
            aimRunner.cancel()
            return
        }
        if let ready = a.ready {
            aim?.shown = ready
            aim?.ready = nil
        }
        if let asked = a.asked, let step = asked.step, step >= session.step + 3, plan(a, forStep: step) == asked { return }
        guard let question = plan(a, forStep: session.step + Cycler.lead) else { return }
        aim?.asked = question
        aimRunner.ask(question, of: session) { [weak self] road in
            guard let self, aim?.serial == a.serial, aim?.want != nil else { return }
            aim?.ready = road
        }
    }

    // MARK: Coming and going

    /// The app is going away: a finger that never lifts mustn't throw.
    func interrupt() { cancelPull() }

    #if DEBUG
    /// Demos and tests: straight on by `steps`, events and all.
    func skip(steps: Int) {
        for _ in 0..<steps { stepOnce() }
        for event in session.takeEvents() { heard(event) }
    }
    /// Tests: whether a road is still being worked out.
    var isLookingAhead: Bool { aimRunner.isWorking || lookRunner.isWorking }
    /// Demos and tests: an action with no finger, now.
    func commit(_ action: CyclerAction) { try? session.commit(action) }
    #endif
}
