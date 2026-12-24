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

/// A game of cycler as the app runs it: the session, its clock, the launch
/// being aimed, and the roads worked out ahead. No drawing and no SpriteKit;
/// `CyclerScene` hands it frames and fingers, and draws what it holds.
///
/// It touches the session in two ways only: whole steps, and logged actions.
@MainActor
final class CyclerGame {
    private(set) var session: CyclerSession
    private(set) var clock = CyclerClock()
    /// Real seconds played (a gap counts as one short frame).
    private(set) var time = 0.0

    /// The finger on Tide, if one is.
    private(set) var aim: LaunchAim?
    /// The road of the probe last thrown, for a while, until `until`.
    private(set) var look: (road: CyclerRoad, until: Double)?
    /// How long that is, s: straight from the aim, or worked out after it left.
    static let lookSeconds = 5.0, lateLookSeconds = 6.0

    /// Every event of the session, once, in order, after the steps of the frame it happened in.
    var onEvent: ((CyclerEvent) -> Void)?

    /// One for every probe and seed there can be; one without an owner is free.
    let wakes: [WakeLog]

    /// Where each probe was before the last step (the picture is between the two).
    private var before: [(id: BodyID, place: Vec2)] = []
    private let aimRunner = RoadRunner(), lookRunner = RoadRunner()
    private var aims = 0
    /// A launch let go of before its road was known: it is worked out once it has left.
    private var lookFor: BodyID?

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
        let config = session.state.config
        let ran = clock.advance(seconds: real, toward: aim == nil ? config.speed : config.aimTimeScale, dt: dt)
        for _ in 0..<ran.steps { stepOnce() }
        for event in session.takeEvents() { heard(event) }
        lookAhead()
        return ran.gameSeconds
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
        if case let .launch(id, _) = event, id == lookFor {
            lookFor = nil
            lookRunner.ask(.probe(id), of: session) { [weak self] road in
                guard let self else { return }
                look = (road, time + Self.lateLookSeconds)
            }
        }
        onEvent?(event)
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
        aim = LaunchAim(serial: aims, start: point, finger: point)
        return true
    }

    func movePull(to point: Vec2) {
        guard var a = aim else { return }
        defer { aim = a }
        a.finger = point
        a.power = Pull.strength(a.pull.length)
        guard a.power > 0, let tide = session.world.body(Cycler.tide) else {
            a.want = nil
            a.locked = false
            return
        }
        let config = state.config, way = config.slingshotDrag ? -1.0 : 1.0
        let d = Pull.detent(atan2(a.pull.y * way, a.pull.x * way), ahead: atan2(tide.velocity.y, tide.velocity.x))
        a.locked = d.locked
        a.want = Launch(direction: Vec2(cos(d.angle), sin(d.angle)), dv: a.power * config.maxLaunchDv, load: load)
    }

    /// Calls the pull off.
    func cancelPull() {
        aim = nil
        aimRunner.cancel()
    }

    /// Lets go: throws, unless the finger is back where the pull began.
    func endPull() {
        guard let a = aim else { return }
        cancelPull()
        guard let want = a.want, canLaunch else { return }
        // What was on screen is what flies, to the bit, as long as its moment hasn't passed.
        var throwing = PlannedLaunch(launch: want, step: session.step, id: probeID(leavingAt: session.step)), road: CyclerRoad?
        if let shown = a.shown, let planned = shown.planned, planned.step >= session.step, planned.id == probeID(leavingAt: planned.step) {
            throwing = planned
            road = shown
        }
        guard (try? session.commit(.launch(throwing.launch), atStep: throwing.step)) != nil else { return }
        lookRunner.cancel()
        if let road {
            look = (road, time + Self.lookSeconds)
            lookFor = nil
        } else {
            look = nil
            lookFor = throwing.id
        }
    }

    /// Keeps the road under the thumb true: worked out again when the thumb
    /// moves, or its moment is about to pass. The last whole one stays up meanwhile.
    private func lookAhead() {
        if let look {
            let gone = look.road.probe < state.nextID && session.world.body(look.road.probe) == nil
            if time > look.until || gone { self.look = nil }
        }
        guard let a = aim else { return }
        guard var want = a.want else {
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
        want.load = load
        if let asked = a.asked, asked.launch == want, asked.step >= session.step + 3, asked.id == probeID(leavingAt: asked.step) { return }
        let step = session.step + Cycler.lead
        let plan = PlannedLaunch(launch: want, step: step, id: probeID(leavingAt: step))
        aim?.want = want
        aim?.asked = plan
        aimRunner.ask(.launch(plan), of: session) { [weak self] road in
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
