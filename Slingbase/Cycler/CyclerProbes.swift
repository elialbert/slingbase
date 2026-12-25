import CyclerCore
import SlingCore
import SpriteKit

/// The colours of a wake by how full the hold was: the probe's own hue, deep
/// when empty, through white-hot to molten gold when full.
struct WakeColors {
    private let colors: [SKColor]

    typealias RGB = (Double, Double, Double)

    /// An attuned probe's: gold-white all the way.
    static let attuned = WakeColors((255, 214, 140), full: (255, 244, 210))

    init(_ cool: RGB, full: RGB = (255, 176, 48)) {
        let deep: RGB = (cool.0 * 0.4 + 16, cool.1 * 0.45 + 30, cool.2 * 0.6 + 80)
        let stops: [(at: Double, rgb: RGB)] = [(0, deep), (0.3, cool), (0.58, (255, 236, 190)), (1, full)]
        colors = (0..<16).map { i in
            let k = min(1, Double(i) / 15 * 1.1), n = stops.dropFirst().dropLast().firstIndex { $0.at >= k } ?? stops.count - 1
            let a = stops[n - 1], b = stops[n], e = (k - a.at) / (b.at - a.at)
            return .rgb(a.rgb.0 + (b.rgb.0 - a.rgb.0) * e, a.rgb.1 + (b.rgb.1 - a.rgb.1) * e, a.rgb.2 + (b.rgb.2 - a.rgb.2) * e)
        }
    }

    subscript(load: Double) -> SKColor { colors[Int(showing: load * 15, in: 0...15)] }
}

/// Probes: a wake, threads to whatever they are trading with, a halo that warms
/// as the hold fills, a dart. Gold-white once attuned; in overdrive its reach is
/// an electric, turning ring. All but the one in hand are dimmed.
@MainActor
final class CyclerProbes {
    let node = SKNode()
    /// One for each of the game's wakes.
    private let wakes: [LinePool]
    /// What each was last drawn from: it is left alone while nothing in it would change.
    private var drawn: [(version: Int, attuned: Bool, look: CyclerProjection.Look)]
    /// The reach of each while it is in overdrive, and of those attuned.
    private let electric: [CircleNode]
    private let calm: RingPool
    private let calmColor = SKColor.rgb(255, 233, 184)
    private let colors = Glow.allCases.map { WakeColors($0.rgb) }
    private let threadColors = Glow.allCases.map(\.color)

    init(_ textures: CyclerTextures, wakes count: Int, z: Double) {
        wakes = (0..<count).map { _ in LinePool(WakeLog.capacity, textures, z: z) }
        drawn = Array(repeating: (-1, false, CyclerProjection.Look()), count: count)
        electric = (0..<count).map { _ in CircleNode(.rgb(125, 243, 255), width: 1.6, z: z + 0.5) }
        calm = RingPool(count, textures, z: z + 0.5)
        wakes.forEach { node.addChild($0.node) }
        electric.forEach { node.addChild($0.node) }
        node.addChild(calm.node)
    }

    func draw(_ f: CyclerFrame, rocks: [Vec2], glows: GlowPool, lines: LinePool, marks: MarkPool) {
        let s = f.game.state, c = s.config
        calm.begin()
        defer { calm.end() }
        for (k, log) in f.game.wakes.enumerated() {
            guard let id = log.owner, let probe = s.probe(id), let place = f.game.place(id) else {
                if wakes[k].count > 0 { wakes[k].clear() }
                drawn[k].version = -1
                electric[k].hide()
                continue
            }
            let at = f.view.screen(place), lit = f.spot.light(on: id)
            // (dimmed as a whole, so that it needn't be drawn again for it)
            wakes[k].node.alpha = lit
            drawWake(k, log, probe, at, f)
            // How far it skims, where that is more than usual.
            let reach = probe.reach(c) * f.view.scale, left = Double(probe.overdriveEnd) - f.now
            if probe.isProbe, left > 0, f.shows(at, margin: 80) {
                let over = min(1, left * Cycler.engine.dt / 2)
                glows.glow(.cyan, at, reach * 1.25, 0.3 * over * lit)
                electric[k].show(at, radius: reach, .dashes(5, 6), alpha: 0.75 * over * lit, turn: -(f.time * 34 / reach).truncatingRemainder(dividingBy: 2 * .pi))
            } else {
                electric[k].hide()
                if probe.isProbe, probe.isAttuned(c) { calm.ring(at, reach, width: 1, calmColor, 0.3 * lit) }
            }
        }
        // (the builder is drawn by `CyclerBuilder`)
        for probe in s.probes where !probe.isBuilder {
            guard let place = f.game.place(probe.id), let body = f.game.session.world.body(probe.id) else { continue }
            let at = f.view.screen(place)
            guard f.shows(at, margin: 80) else { continue }
            if let seed = probe.seed {
                drawSeed(probe, seed, at, f.spot.light(on: probe.id), f.time, glows, marks)
                continue
            }
            let big = probe.heavy ? 1.45 : 1, load = probe.cargo / probe.hold(c), lit = f.spot.light(on: probe.id)
            drawThreads(probe, place, at, lit, rocks, f, glows, lines)
            glows.glow(.accent(of: probe), at, 13 * big, 0.55 * lit)
            glows.glow(.gold, at, (9 + 17 * load) * big, 0.95 * load * lit)
            if probe.isAttuned(c) {
                let n = Double(probe.id.rawValue)
                glows.glow(.white, at, 17 * big, (0.36 + 0.1 * sin(f.time * 2.4 + n)) * lit)
                glows.glint(at, 15 * big, (0.5 + 0.3 * sin(f.time * 1.7 + n)) * lit)
            }
            // Nose to where it is going.
            marks.mark(.dart(probe), at, angle: atan2(body.velocity.y, body.velocity.x), lit)
        }
    }

    /// A seed: a folded diamond, turning slowly, with a slow pulse. It takes nothing on the way.
    private func drawSeed(_ probe: Probe, _ kind: SeedKind, _ at: Vec2, _ lit: Double, _ time: Double, _ glows: GlowPool, _ marks: MarkPool) {
        let n = Double(probe.id.rawValue), spin = time * 0.9 + n, size = (8.5 + 0.8 * sin(time * 3 + n)) / CyclerTextures.diamondRadius
        glows.glow(.accent(of: probe), at, 20, (0.6 + 0.15 * sin(time * 3 + n)) * lit)
        glows.glow(.white, at, 7, 0.9 * lit)
        marks.mark(.seed(kind), at, angle: -spin, size: size, lit)
        marks.mark(.diamond, at, angle: spin, size: size * 0.45, color: threadColors[Glow.accent(of: probe).rawValue], lit)
    }

    /// A tapering ribbon, brightest at its head and where the probe was fast.
    private func drawWake(_ k: Int, _ log: WakeLog, _ probe: Probe, _ head: Vec2, _ f: CyclerFrame) {
        let pool = wakes[k], width = probe.isBuilder ? 7 : probe.heavy ? 4.35 : 3.0, attuned = probe.isAttuned(f.game.state.config)
        let hues = attuned ? WakeColors.attuned : colors[Glow.accent(of: probe).rawValue]
        func piece(_ i: Int) -> (width: Double, color: SKColor, alpha: Double) {
            let q = 1 - Double(i) / Double(WakeLog.capacity), sample = log[i]
            let fast = 0.62 + 0.38 * max(0, min(1, (sample.speed - 14) / 46))
            return (max(0.6, width * q), hues[sample.load], 0.85 * q * q * fast)
        }
        func point(_ i: Int) -> Vec2 { f.view.screen(log[i].place, atStep: Double(log[i].step)) }
        guard log.count > 0 else { return pool.clear() }
        if drawn[k].version == log.version, drawn[k].attuned == attuned, f.view.looksLike(drawn[k].look) {
            let p = piece(0)
            return pool.moveFirst(head, point(0), p.width, p.color, p.alpha)
        }
        drawn[k] = (log.version, attuned, f.view.look)
        pool.begin()
        var from = head
        for i in 0..<log.count {
            let to = point(i), p = piece(i)
            pool.line(from, to, p.width, p.color, p.alpha)
            from = to
        }
        pool.end()
    }

    /// Threads of light from a probe to every rock and mote it is skimming, and to Tide, a relay or a panel while it hands over.
    private func drawThreads(_ probe: Probe, _ place: Vec2, _ at: Vec2, _ lit: Double, _ rocks: [Vec2], _ f: CyclerFrame, _ glows: GlowPool, _ lines: LinePool) {
        let s = f.game.state, c = s.config, dt = Cycler.engine.dt
        guard probe.isProbe else { return }
        let reach = probe.reach(c), far = place.length
        for k in s.rocks.indices {
            guard abs(s.rocks[k].track.radius - far) < reach, s.rocks[k].ore > 0 else { continue }
            let d = (rocks[k] - place).length
            guard d < reach, probe.takes(grade: s.rocks[k].grade, c) else { continue }
            thread(from: f.view.screen(rocks[k]), to: at, .grade(s.rocks[k].grade), min(1, 0.3 + 1.3 * (1 - d / reach)) * lit,
                   phase: Double(k) * 1.7, weight: 1, f.time, glows, lines)
        }
        if let comet = Comet.present(at: f.now * dt, config: c, system: s.system), probe.takes(grade: comet.grade, c) {
            let wide = reach * Cycler.cometReach
            for j in 0..<Cycler.cometMotes where s.comet.number != comet.number || s.comet.ore[j] > 0 {
                let mote = comet.position(at: f.now * dt - Double(j) * Cycler.cometLag), d = (mote - place).length
                guard d < wide else { continue }
                thread(from: f.view.screen(mote), to: at, j % 2 == 1 ? .violet : .white, min(1, 0.4 + 1.3 * (1 - d / wide)) * lit,
                       phase: Double(j) * 2.3, weight: 1.3, f.time, glows, lines)
            }
        }
        // Handing over: a thicker gold thread, running the other way.
        guard probe.cargo > 0 else { return }
        let tide = f.game.system.home.position(atStep: f.now)
        var haven: Vec2?
        if (tide - place).length < s.aura {
            if (f.now - Double(probe.born)) * dt > Cycler.launchGrace { haven = tide }
        } else {
            for station in s.stations where station.kind == .relay {
                let relay = station.orbit.position(atStep: f.now, dt: dt)
                if (relay - place).length < c.relayRadius { haven = relay }
            }
            // (straight across to the panel it is beside; with a relay in reach it is that which takes it)
            if haven == nil, let ring = s.rings.first(where: { $0.distance(to: place, atStep: f.now, dt: dt) != nil }) {
                haven = place * (ring.track.radius / max(1, place.length))
            }
        }
        if let haven {
            thread(from: at, to: f.view.screen(haven), .gold, lit, phase: Double(probe.id.rawValue), weight: 1.8, f.time, glows, lines)
        }
    }

    /// A bowed thread with beads of light running along it.
    private func thread(from a: Vec2, to b: Vec2, _ hue: Glow, _ alpha: Double, phase: Double, weight: Double, _ time: Double, _ glows: GlowPool, _ lines: LinePool) {
        let d = a - b, bow = 0.24 * sin(time * 2.6 + phase)
        let bend = Vec2((a.x + b.x) / 2 - d.y * bow, (a.y + b.y) / 2 + d.x * bow)
        func point(_ t: Double) -> Vec2 { let u = 1 - t; return a * (u * u) + bend * (2 * u * t) + b * (t * t) }
        let pieces = 8
        var from = a
        for i in 1...pieces {
            let to = point(Double(i) / Double(pieces))
            lines.line(from, to, 1.2 * weight, threadColors[hue.rawValue], 0.9 * alpha)
            from = to
        }
        for n in 0..<2 {
            let t = (time * 1.9 + phase * 0.37 + Double(n) * 0.5).truncatingRemainder(dividingBy: 1)
            glows.glow(n == 0 ? .white : hue, point(t), 4.2 * weight, alpha)
        }
        glows.glow(hue, a, 7 * weight, 0.7 * alpha)
    }
}
