import SlingCore

/// What a predicted path meets, sample by sample: what the app paints it with.
public struct PathReading: Equatable, Sendable {
    /// A moment on the path: which sample.
    public struct Pass<Place: Equatable & Sendable>: Equatable, Sendable {
        public let sample: Int
        public let place: Place
    }
    /// Where a rock is best skimmed, and how much it gives on the whole path.
    public struct RockPass: Equatable, Sendable {
        public let rock: Int
        public let sample: Int
        public let ore: Double
    }

    /// Ore a second skimmed at each sample.
    public internal(set) var glow: [Double]
    /// Whether any of that is a comet's dust.
    public internal(set) var rich: [Bool]
    /// The planet whose slingshot zone each sample is in, if any.
    public internal(set) var sling: [BodyID?]
    /// Each pass through Tide's aura, a relay's reach or by a panel, at its nearest.
    public internal(set) var returns: [Pass<Haven>] = []
    /// Each gate it threads, at the sample nearest the gate's middle.
    public internal(set) var gates: [Pass<StationID>] = []
    /// Each rock it skims, in the rocks' order.
    public internal(set) var rocks: [RockPass] = []
    /// The sample at which most comet dust is skimmed, if any is.
    public internal(set) var cometSample: Int?
    /// The planet the builder converts, if it does: at the last sample, where the road ends.
    public internal(set) var converts: Pass<BodyID>?
}

extension CyclerState {
    /// Reads a predicted path: rocks, Tide and stations are looked up where
    /// they will be, and the comet if one is in the system now (one that has yet
    /// to arrive isn't foreseen: it is a surprise). Not a rule: it is close to
    /// them, but sampled, so amounts are estimates. The path itself is exact.
    ///
    /// - Parameters:
    ///   - probe: the probe as it is at sample `from`; left out, as it was when
    ///     the prediction was made. For a path read again further along.
    ///   - from: the first sample that counts.
    ///   - now: the step the game is at; left out, when the prediction was made.
    public func readPath(_ path: PredictedPath, probe: Probe? = nil, from: Int = 0, now: Int? = nil) -> PathReading {
        var reader = PathReader(state: self, path: path, probe: probe ?? path.probe, now: now ?? path.madeAt)
        for i in max(0, from)..<max(max(0, from), path.steps.count) { reader.read(i, from: max(0, from)) }
        return reader.finish()
    }
}

private struct PathReader {
    let state: CyclerState
    let config: CyclerConfig
    let path: PredictedPath
    let probe: Probe
    let dt = Cycler.engine.dt
    let aura: Double
    let reach: Double
    /// The comet in the system now, and what this path has left of its dust.
    let comet: Comet?
    var dust: [Double]
    var hold: Hold
    var overdriveEnd: Int
    var out: PathReading

    /// Per rock: what has been taken, the best flow so far and where.
    var taken: [Double]
    var best: [(flow: Double, sample: Int)]
    var bestDust = 0.0
    /// The pass being made now: nearest so far.
    var visit: (haven: Haven, distance: Double, sample: Int)?
    var threading: [(distance: Double, sample: Int)?]

    init(state s: CyclerState, path: PredictedPath, probe: Probe, now: Int) {
        state = s
        config = s.config
        self.path = path
        self.probe = probe
        aura = s.aura
        reach = probe.reach(s.config)
        comet = Comet.present(at: Double(now) * Cycler.engine.dt, config: s.config, system: s.system)
        dust = comet?.number == s.comet.number ? s.comet.ore : Comet.untouched
        hold = Hold(cargo: probe.cargo, worth: probe.worth, capacity: probe.hold(s.config))
        overdriveEnd = probe.overdriveEnd
        let n = path.steps.count
        out = PathReading(glow: Array(repeating: 0, count: n), rich: Array(repeating: false, count: n), sling: Array(repeating: nil, count: n))
        taken = Array(repeating: 0, count: s.rocks.count)
        best = Array(repeating: (0, -1), count: s.rocks.count)
        threading = Array(repeating: nil, count: s.stations.count)
    }

    mutating func read(_ i: Int, from: Int) {
        let step = path.steps[i], position = path.positions[i]
        // Its speed is the way to the next sample (the last one's: from the one before).
        let j = i + 1 < path.steps.count ? i : max(from, i - 1), next = min(path.steps.count - 1, j + 1)
        let span = Double(path.steps[next] - path.steps[j]) * dt
        let velocity = span > 0 ? (path.positions[next] - path.positions[j]) * (1 / span) : .zero

        // Neither gates nor slingshots do anything to the builder, and it takes nothing.
        guard !probe.isBuilder else { return }
        thread(i, step, position)
        // A seed takes nothing and brings nothing: its road is only a road. So is every road once the game is finished.
        guard state.finished == nil else { return }
        if probe.isProbe {
            let boost = overdriveEnd > step ? config.overdriveBoost : 1
            skimRocks(i, step, position, velocity, span: span, boost: boost)
            skimDust(i, step, position, velocity, span: span, boost: boost)
            comeHome(i, step, position, span: span)
        }
        for planet in state.system.slingers
        where (position - planet.rail.state(atStep: step, dt: dt).position).length < planet.slingRadius {
            out.sling[i] = planet.id
            overdriveEnd = step + CyclerRules.steps(config.overdriveSec, dt)
        }
    }

    private mutating func thread(_ i: Int, _ step: Int, _ position: Vec2) {
        for (k, gate) in state.stations.enumerated() where gate.kind == .gate {
            let d = (position - gate.orbit.position(atStep: Double(step), dt: dt)).length
            // (sampled: a little wider than the gate, so a quick pass between two samples still shows)
            if d < config.gateRadius * 1.5 {
                if d < threading[k]?.distance ?? .infinity { threading[k] = (d, i) }
            } else if let pass = threading[k] {
                out.gates.append(.init(sample: pass.sample, place: gate.id))
                threading[k] = nil
            }
        }
    }

    private mutating func skimRocks(_ i: Int, _ step: Int, _ position: Vec2, _ velocity: Vec2, span: Double, boost: Double) {
        let r = position.length
        for (k, rock) in state.rocks.enumerated() {
            guard abs(rock.track.radius - r) < reach, taken[k] < rock.ore, hold.takes(grade: rock.grade) else { continue }
            let at = rock.track.position(atStep: Double(step), dt: dt), d = (position - at).length
            let flow = skimFlow(config, distance: d, relativeSpeed: (velocity - rock.track.velocity(at: at)).length, reach: reach) * boost
            let take = min(rock.ore - taken[k], flow * span)
            guard take > 0 else { continue }
            out.glow[i] += flow
            hold.stow(take, grade: rock.grade)
            taken[k] += take
            if flow > best[k].flow { best[k] = (flow, i) }
        }
    }

    private mutating func skimDust(_ i: Int, _ step: Int, _ position: Vec2, _ velocity: Vec2, span: Double, boost: Double) {
        let time = Double(step) * dt, far = reach * Cycler.cometReach
        guard let comet, comet.isPresent(at: time), hold.takes(grade: comet.grade),
              (position - comet.position(at: time)).length < Cycler.cometTail else { return }
        for m in dust.indices where dust[m] > 0 {
            let mote = comet.mote(m, at: time, dt: dt), d = (position - mote.position).length
            let flow = skimFlow(config, distance: d, relativeSpeed: (velocity - mote.velocity).length, reach: far) * boost
            let take = min(dust[m], flow * span)
            guard take > 0 else { continue }
            out.glow[i] += flow
            out.rich[i] = true
            if flow > bestDust { (bestDust, out.cometSample) = (flow, i) }
            hold.stow(take, grade: comet.grade)
            dust[m] -= take
        }
    }

    private mutating func comeHome(_ i: Int, _ step: Int, _ position: Vec2, span: Double) {
        guard let at = CyclerRules.haven(at: position, system: state.system, stations: state.stations, rings: state.rings, aura: aura, born: probe.born, step: step, config: config, dt: dt) else {
            endVisit()
            return
        }
        let left = max(0, hold.cargo - config.beamRate * span)
        hold.worth = hold.cargo > 0 ? (hold.worth * left) / hold.cargo : 0
        hold.cargo = left
        if at.distance < visit?.distance ?? .infinity { visit = (at.haven, at.distance, i) }
    }

    private mutating func endVisit() {
        if let visit { out.returns.append(.init(sample: visit.sample, place: visit.haven)) }
        visit = nil
    }

    mutating func finish() -> PathReading {
        endVisit()
        if let planet = path.converts, !path.steps.isEmpty { out.converts = .init(sample: path.steps.count - 1, place: planet) }
        for (k, pass) in threading.enumerated() {
            if let pass { out.gates.append(.init(sample: pass.sample, place: state.stations[k].id)) }
        }
        out.rocks = best.indices.filter { best[$0].sample >= 0 }.map { .init(rock: $0, sample: best[$0].sample, ore: taken[$0]) }
        return out
    }
}
