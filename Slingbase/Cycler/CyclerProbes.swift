import CyclerCore
import SlingCore
import SpriteKit

/// The colours of a wake by how full the hold was: the probe's own hue, deep
/// when empty, through white-hot to molten gold when full.
struct WakeColors {
    private let colors: [SKColor]

    init(_ hue: Glow) {
        typealias RGB = (Double, Double, Double)
        let cool = hue.rgb, deep: RGB = (cool.0 * 0.4 + 16, cool.1 * 0.45 + 30, cool.2 * 0.6 + 80)
        let stops: [(at: Double, rgb: RGB)] = [(0, deep), (0.3, cool), (0.58, (255, 236, 190)), (1, (255, 176, 48))]
        colors = (0..<16).map { i in
            let k = min(1, Double(i) / 15 * 1.1), n = stops.dropFirst().dropLast().firstIndex { $0.at >= k } ?? stops.count - 1
            let a = stops[n - 1], b = stops[n], e = (k - a.at) / (b.at - a.at)
            return .rgb(a.rgb.0 + (b.rgb.0 - a.rgb.0) * e, a.rgb.1 + (b.rgb.1 - a.rgb.1) * e, a.rgb.2 + (b.rgb.2 - a.rgb.2) * e)
        }
    }

    subscript(load: Double) -> SKColor { colors[max(0, min(15, Int((load * 15).rounded())))] }
}

/// Probes: a wake, threads to whatever they are trading with, a halo that warms as the hold fills, a dart.
@MainActor
final class CyclerProbes {
    let node = SKNode()
    /// One for each of the game's wakes.
    private let wakes: [LinePool]
    /// What each was last drawn from: it is left alone while nothing in it would change.
    private var drawn: [(version: Int, look: CyclerProjection.Look)]
    private let colors = Glow.allCases.map(WakeColors.init)
    private let threadColors = Glow.allCases.map(\.color)

    init(_ textures: CyclerTextures, wakes count: Int, z: Double) {
        wakes = (0..<count).map { _ in LinePool(WakeLog.capacity, textures, z: z) }
        drawn = Array(repeating: (-1, CyclerProjection.Look()), count: count)
        wakes.forEach { node.addChild($0.node) }
    }

    func draw(_ f: CyclerFrame, rocks: [Vec2], glows: GlowPool, lines: LinePool, marks: MarkPool) {
        let s = f.game.state
        for (k, log) in f.game.wakes.enumerated() {
            guard let id = log.owner, let probe = s.probe(id), let place = f.game.place(id) else {
                if wakes[k].count > 0 { wakes[k].clear() }
                drawn[k].version = -1
                continue
            }
            drawWake(k, log, probe, f.view.screen(place), f)
        }
        for probe in s.probes {
            guard let place = f.game.place(probe.id), let body = f.game.session.world.body(probe.id) else { continue }
            let at = f.view.screen(place)
            guard f.shows(at, margin: 80) else { continue }
            let big = probe.heavy ? 1.45 : 1, load = probe.cargo / probe.hold(s.config)
            drawThreads(probe, place, at, rocks, f, glows, lines)
            glows.glow(.accent(of: probe), at, 13 * big, 0.55)
            glows.glow(.gold, at, (9 + 17 * load) * big, 0.95 * load)
            // Nose to where it is going.
            marks.mark(.dart(probe), at, angle: atan2(body.velocity.y, body.velocity.x), 1)
        }
    }

    /// A tapering ribbon, brightest at its head and where the probe was fast.
    private func drawWake(_ k: Int, _ log: WakeLog, _ probe: Probe, _ head: Vec2, _ f: CyclerFrame) {
        let pool = wakes[k], width = probe.heavy ? 4.35 : 3.0, hues = colors[Glow.accent(of: probe).rawValue]
        func piece(_ i: Int) -> (width: Double, color: SKColor, alpha: Double) {
            let q = 1 - Double(i) / Double(WakeLog.capacity), sample = log[i]
            let fast = 0.62 + 0.38 * max(0, min(1, (sample.speed - 14) / 46))
            return (max(0.6, width * q), hues[sample.load], 0.85 * q * q * fast)
        }
        func point(_ i: Int) -> Vec2 { f.view.screen(log[i].place, atStep: Double(log[i].step)) }
        guard log.count > 0 else { return pool.clear() }
        if drawn[k].version == log.version, f.view.looksLike(drawn[k].look) {
            let p = piece(0)
            return pool.moveFirst(head, point(0), p.width, p.color, p.alpha)
        }
        drawn[k] = (log.version, f.view.look)
        pool.begin()
        var from = head
        for i in 0..<log.count {
            let to = point(i), p = piece(i)
            pool.line(from, to, p.width, p.color, p.alpha)
            from = to
        }
        pool.end()
    }

    /// Threads of light from a probe to every rock and mote it is skimming, and to Tide while it hands over.
    private func drawThreads(_ probe: Probe, _ place: Vec2, _ at: Vec2, _ rocks: [Vec2], _ f: CyclerFrame, _ glows: GlowPool, _ lines: LinePool) {
        let s = f.game.state, c = s.config, dt = Cycler.engine.dt
        guard probe.seed == nil else { return }
        let reach = probe.reach(c), far = place.length
        for k in s.rocks.indices {
            guard abs(s.rocks[k].track.radius - far) < reach, s.rocks[k].ore > 0 else { continue }
            let d = (rocks[k] - place).length
            guard d < reach, probe.takes(grade: s.rocks[k].grade, c) else { continue }
            thread(from: f.view.screen(rocks[k]), to: at, .grade(s.rocks[k].grade), min(1, 0.3 + 1.3 * (1 - d / reach)),
                   phase: Double(k) * 1.7, weight: 1, f.time, glows, lines)
        }
        if let comet = Comet.present(at: f.now * dt, config: c), probe.takes(grade: comet.grade, c) {
            let wide = reach * Cycler.cometReach
            for j in 0..<Cycler.cometMotes where s.comet.number != comet.number || s.comet.ore[j] > 0 {
                let mote = comet.position(at: f.now * dt - Double(j) * Cycler.cometLag), d = (mote - place).length
                guard d < wide else { continue }
                thread(from: f.view.screen(mote), to: at, j % 2 == 1 ? .violet : .white, min(1, 0.4 + 1.3 * (1 - d / wide)),
                       phase: Double(j) * 2.3, weight: 1.3, f.time, glows, lines)
            }
        }
        // Handing over: a thicker gold thread, running the other way.
        let tide = Cycler.planets[0].position(atStep: f.now)
        if probe.cargo > 0, (tide - place).length < s.aura, (f.now - Double(probe.born)) * dt > Cycler.launchGrace {
            thread(from: at, to: f.view.screen(tide), .gold, 1, phase: Double(probe.id.rawValue), weight: 1.8, f.time, glows, lines)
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
