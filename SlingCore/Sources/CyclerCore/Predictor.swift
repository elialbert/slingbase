import SlingCore

/// Where one probe will go, sampled: what `CyclerPredictor` found.
public struct PredictedPath: Equatable, Sendable {
    /// How a path ends before it was asked to: the probe's last moment.
    public struct End: Equatable, Sendable {
        /// Nil: it isn't lost. It is the builder, and converts `body`.
        public let reason: LossReason?
        public let step: Int
        /// Where the probe is then (if it crashed, on the planet's surface).
        public let position: Vec2
        /// What it crashed into, or converts.
        public let body: BodyID?
    }

    /// The probe as it was when the prediction was made: just launched, or
    /// as the nudges committed so far (and the one being aimed) leave it.
    public let probe: Probe
    /// The session's step when the prediction was made.
    public let madeAt: Int
    /// The step of each sample: the first, then every `Cycler.sampleEvery`
    /// steps. For a launch the first is the step it leaves at, just off Tide.
    public internal(set) var steps: [Int] = []
    public internal(set) var positions: [Vec2] = []
    /// Nil if the probe is still flying after the last sample.
    public internal(set) var end: End?

    /// The planet the builder converts at its end, if it does.
    public var converts: BodyID? { end.flatMap { $0.reason == nil ? $0.body : nil } }
}

/// Works out one probe's path: a copy of the world without the other probes,
/// stepped by the same engine, with the gates' rule (or the builder's) run after
/// each step as `CyclerRules` runs it. What it gives is what will be flown, to the bit, as
/// long as the player does nothing more to the probe or to the gates.
///
/// A value that shares nothing: make it from the session, then run it anywhere
/// (`Task.detached`). It throws `CancellationError` when its task is cancelled.
public struct CyclerPredictor: Sendable {
    public private(set) var path: PredictedPath
    private var world: World
    /// Only the gates: a relay never touches a probe's motion.
    private let gates: [Station]
    private var insideGates: SlotSet
    private let config: CyclerConfig
    private let lost: Double
    /// For the builder: which planets there are for it.
    private let system: CyclerSystem, rings: Rings

    private init(_ probe: Probe, session: CyclerSession, madeAt: Int) {
        var probe = probe
        // A real push on its way takes the attunement with it.
        for p in session.world.pendingInputs where p.shipID == probe.id && p.isBurn && undoesAttunement(dv: p.deltaV.length, session.state.config) {
            probe.streak = 0
        }
        let others = session.world.bodies.filter { $0.isShip && $0.id != probe.id }.map(\.id)
        do { world = try session.world.removing(ships: others) } catch { preconditionFailure("removing \(others): \(error)") }
        // (none does anything to the builder)
        gates = probe.isBuilder ? [] : session.state.stations.filter { $0.kind == .gate }
        insideGates = probe.insideGates
        config = session.state.config
        lost = session.state.system.lost
        (system, rings) = (session.state.system, session.state.rings)
        path = PredictedPath(probe: probe, madeAt: madeAt)
        sample()
    }

    /// The road ahead of a probe, with `nudge` on it if there is one. Nil if
    /// the probe isn't there.
    ///
    /// Actions logged for the coming step are done first, so a road asked for
    /// right after a commit has it in it. Those logged for later steps aren't
    /// foreseen. A nudge that would be refused for want of fuel isn't on the road.
    init?(session: CyclerSession, probe id: BodyID, nudge: Nudge?) {
        var ahead = session
        ahead.doDueActions()
        guard let i = ahead.state.index(ofProbe: id), ahead.world.body(id) != nil else { return nil }
        if let nudge, nudge.probe == id { _ = commitNudge(nudge, on: &ahead.state.probes[i], world: &ahead.world) }
        self.init(ahead.state.probes[i], session: ahead, madeAt: session.step)
    }

    /// The road of a launch leaving at `step`, whether or not Tide could make
    /// it (`CyclerState.canLaunch`). Nil for a launch that isn't one: a step in
    /// the past, a direction that isn't a unit vector.
    init?(session: CyclerSession, launch: Launch, atStep step: Int) {
        guard launch.isValid, step >= session.step else { return nil }
        var ahead = session
        ahead.doDueActions()
        let load = launch.load ?? ahead.state.defaultLoad, id = ahead.state.nextID
        do {
            // Everybody else is out of it; only the rails move until it leaves.
            ahead.world = try ahead.world.removing(ships: ahead.world.bodies.filter(\.isShip).map(\.id))
            try ahead.world.advance(to: step)
            ahead.world = try ahead.world.adding(
                probeBody(id: id, direction: launch.direction, dv: launch.dv, atStep: step,
                          system: ahead.state.system, dt: ahead.world.config.dt))
        } catch { return nil }
        self.init(Probe(id: id, born: step, load: load, config: ahead.state.config), session: ahead, madeAt: session.step)
    }

    /// Steps on until `step`, or until the probe is lost.
    public mutating func run(toStep step: Int) throws(CancellationError) {
        while path.end == nil, world.step < step {
            if world.step % 256 == 0, Task.isCancelled { throw CancellationError() }
            stepOnce()
        }
    }

    /// Runs `CyclerConfig.previewSec` on from when the prediction was made (or
    /// for `seconds`) and gives the path.
    public mutating func run(seconds: Double? = nil) throws(CancellationError) -> PredictedPath {
        try run(toStep: path.madeAt + CyclerRules.steps(seconds ?? config.previewSec, world.config.dt))
        return path
    }

    private mutating func stepOnce() {
        do { try world.advance(steps: 1) } catch { preconditionFailure("one step on: \(error)") }
        guard let body = world.body(path.probe.id) else { return }
        // (in the order of `CyclerRules.afterStep`)
        if path.probe.isBuilder, let planet = arrival(of: body, rings: rings, system: system, world: world) {
            path.end = .init(reason: nil, step: world.step, position: body.position, body: planet)
            return
        }
        if let reason = loss(of: body, lost: lost) {
            path.end = .init(reason: reason, step: world.step, position: body.position, body: body.crash?.body)
            return
        }
        if !gates.isEmpty { _ = gateStep(gates, inside: &insideGates, body: body, world: &world, config: config) }
        if (world.step - path.steps[0]) % Cycler.sampleEvery == 0 { sample() }
    }

    private mutating func sample() {
        guard let body = world.body(path.probe.id) else { return }
        path.steps.append(world.step)
        path.positions.append(body.position)
    }
}

extension CyclerSession {
    /// The road ahead of a probe or a seed in flight, with `nudge` on it if
    /// there is one. Nil if it isn't there.
    public func predictor(probe: BodyID, nudge: Nudge? = nil) -> CyclerPredictor? {
        CyclerPredictor(session: self, probe: probe, nudge: nudge)
    }

    /// The road of a launch leaving at `step`, whether or not Tide has it to launch.
    public func predictor(launch: Launch, atStep step: Int) -> CyclerPredictor? {
        CyclerPredictor(session: self, launch: launch, atStep: step)
    }
}
