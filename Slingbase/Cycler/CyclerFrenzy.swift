import CyclerCore
import Foundation
import SlingCore
import SpriteKit

/// The light of closed rings (0034): the flare as one closes, what it goes on giving afterwards, and how wild
/// that makes everything else: a level, 0 to 1, that each closed ring raises, and home's as it grows.
/// Picture only: it reads the rules' rings and how they are drawn (`CyclerRingLight`), so a game that is
/// opened again comes up lit as it was, with no flare.
struct CyclerFrenzy {
    /// Every number of it.
    enum Tuning {
        /// A flare lasts this long, s: the first ring's about the one, the last's the other;
        static let flareSeconds = (first: 1.6, last: 2.5)
        /// and is this strong (1: as bright as a band can be, and wide).
        static let flarePower = (first: 0.7, last: 1.7)
        /// The part of it in which the wave runs round from the seam to the hub; then the shock leaves.
        static let waveShare = 0.4
        /// The shock crosses this many system extents from its ring before it is gone.
        static let shockReach = 1.7
        /// How long what the shock passes stays lit, as the shock's way since, world units.
        static let flashLength = 110.0
        // What the level does. Each pair is at a level of 0 and of 1.
        /// It follows what is built this closely, s.
        static let levelSeconds = 1.2
        /// The light of a closed ring, and how wide it is, world units.
        static let glow = (0.4, 1.3), width = (13.0, 36.0)
        /// It breathes by this part of its light, this often, times a second.
        static let breath = (0.12, 0.22), breathing = (0.16, 0.4)
        /// Beads of light run round each, this many,
        static let beads = 3.0
        /// a ring as far out as `runRadius` at this rate, radians a second; nearer ones faster, but none faster than the last.
        /// (`beads` × `fastest` / 2π is how often one passes a place: it has to stay well under 3 a second.)
        static let run = (0.5, 2.2), runRadius = 200.0, fastest = 4.2
        /// The star: how much bigger, all in; and how much of a flare's power it answers with.
        static let star = 0.75, kick = 0.5
        /// Light over the whole sky: the glow, the rays from the star, and the shimmer, which comes only from this level on.
        static let sky = 0.34, rays = 0.75, shimmer = 0.5, shimmerFrom = 0.45
        /// The shimmer's seams: they sweep over the screen, and the bends in them drift, this fast, radians a second. No more:
        /// three layers of them cross a place, and each bend moves the next (`seamsPassing`).
        static let sweep = (0.35, 0.8), drift = (0.02, 0.05)
        /// How they are bent, layer by layer (in x and in y), and how close together they are.
        static let layers = 3, bend = (1.7, 1.4), lean = (0.6, 0.7), leaning = 0.5, cut = (1.1, 0.9)
        /// Arcs begun a second, from the first ring on; each lives between these, s, and comes and goes softly.
        static let arcs = (0.4, 25.0), arcLife = (0.5, 1.0)
        /// Sparkles on the rings: how many at the top, and how long each takes to come and go, s (never under a third).
        static let sparkles = 26, sparkleSeconds = 0.9
        /// While a road may be on the screen (a probe in hand, or a pull) all of it but a flare draws back to these parts of
        /// its light, the rings' and the rest's, within about this long, s.
        static let hush = (rings: 0.6, rest: 0.4), hushSeconds = 0.25
        /// Home's ring gives light before it is closed: this part of a closed one's when it nearly is.
        static let growing = 0.75
        /// With Reduce Motion a closed ring only comes up to its light, in this long, s.
        static let calmSeconds = 1.2
    }

    struct Flare {
        /// Closed rings over all of them as it closed, this one too: 0...1.
        let size: Double
        /// The ring's radius, and how far the shock goes from it, world units.
        let radius: Double, reach: Double
        fileprivate(set) var time = 0.0

        var seconds: Double { mix(Tuning.flareSeconds.first, Tuning.flareSeconds.last, size) }
        var power: Double { mix(Tuning.flarePower.first, Tuning.flarePower.last, size) }
        var isOver: Bool { time >= seconds }
        /// How far the wave has run, 0 at the seam, 1 at the hub. It gathers speed.
        var wave: Double { pow(min(1, time / (seconds * Tuning.waveShare)), 1.5) }
        /// How far the shock is through its life, 0...1. Nil: the wave is still running.
        var shock: Double? {
            let start = seconds * Tuning.waveShare
            return time > start ? min(1, (time - start) / (seconds - start)) : nil
        }
        /// How far from the ring the shock has got, both ways, world units.
        var way: Double { (shock ?? 0) * reach }
        /// The light of the whole band: it swells as the wave runs, and dies away to what a closed ring keeps.
        var bloom: Double { shock.map { pow(1 - $0, 2) } ?? 0.6 * wave + 0.4 * pow(wave, 6) }
        /// The star's answer, from when the shock gets to it: up fast, down slowly.
        var kick: Double {
            guard way > radius else { return 0 }
            let since = (way - radius) / reach, left = max(1e-6, 1 - radius / reach)
            return smooth(since / 0.1) * pow(1 - min(1, since / left), 1.5)
        }
    }

    struct Ring {
        /// 0...1: its light is on.
        fileprivate(set) var lit = 0.0
        fileprivate(set) var flare: Flare?
        /// The light it had before it closed, which stays on until the light of a closed ring has come: home's, as it grows.
        fileprivate(set) var before = 0.0
        /// How far round its beads have run, radians.
        fileprivate(set) var run = 0.0
        fileprivate var isWhole = false
    }

    /// Light that jumps from ring `from` to the next one in that is closed, or to the star (nil).
    struct Arc {
        fileprivate(set) var from = 0
        fileprivate(set) var to: Int?
        /// Where it leaves, radians from the ring's hub, and how much further round it lands.
        fileprivate(set) var angle = 0.0, twist = 0.0
        /// Tells its crooks from another's.
        fileprivate(set) var seed = 0.0
        fileprivate(set) var age = 1.0, life = 0.0
        var isAlive: Bool { age < life }
        /// It swells and fades: no arc is ever switched on or off.
        var light: Double { isAlive ? sin(.pi * age / life) : 0 }
    }

    private(set) var rings = [Ring](repeating: Ring(), count: CyclerSystem.mostPlanets)
    private(set) var reducesMotion = false
    /// How wild it is, 0...1, a little behind `level(of:planets:)`.
    private(set) var level: Double
    /// What breathes, drifts and shimmers goes by these, radians, each at its own rate.
    private(set) var phases = (breath: 0.0, slow: 0.0, fast: 0.0, sparkle: 0.0, sweep: 0.0, drift: 0.0)
    /// How far it has drawn back for the hand, 0...1.
    private(set) var hush = 0.0
    static let arcCount = 20
    private(set) var arcs = [Arc](repeating: Arc(), count: arcCount)
    private var nextArc = 0, begun = 0, due = 0.0

    /// Closed rings over all there are to be; and home's as it grows, which it does only when the rest are closed, the last of it.
    static func level(of rings: Rings, planets: Int) -> Double {
        let closed = rings.count { $0.isClosed }
        guard closed == planets - 1, let last = rings.first(where: { !$0.isClosed }) else { return Double(closed) / Double(planets) }
        return (Double(closed) + min(1, last.built / last.length)) / Double(planets)
    }

    init(_ light: CyclerRingLight, in state: CyclerState) {
        level = Self.level(of: state.rings, planets: state.system.planets.count)
        for (k, ring) in light.rings.enumerated() where ring.isWhole { rings[k] = Ring(lit: 1, isWhole: true) }
    }

    mutating func frame(_ seconds: Double, _ light: CyclerRingLight, in state: CyclerState, isInHand: Bool = false, reducesMotion: Bool) {
        self.reducesMotion = reducesMotion
        hush += ((isInHand ? 1 : 0) - hush) * (1 - exp(-seconds / Tuning.hushSeconds))
        let all = state.system.planets.count, target = Self.level(of: state.rings, planets: all)
        level = abs(target - level) < 1e-4 ? target : level + (target - level) * (1 - exp(-seconds / Tuning.levelSeconds))
        for k in 0..<min(light.rings.count, state.rings.count) {
            // (as it is drawn: it flares as its seam is seen to close, a moment after the rules closed it)
            let isWhole = light.rings[k].isWhole
            if isWhole, !rings[k].isWhole, !reducesMotion {
                rings[k].lit = 1
                rings[k].flare = Flare(size: Double(state.rings.count { $0.isClosed }) / Double(all), radius: state.rings[k].track.radius,
                                       reach: state.rings[k].track.radius + Tuning.shockReach * state.system.extent)
            } else if rings[k].flare != nil {
                rings[k].flare!.time += seconds
                if rings[k].flare!.isOver || reducesMotion { rings[k].flare = nil }
            }
            rings[k].isWhole = isWhole
            if !isWhole, state.rings[k].planet == Cycler.tide {
                // Brighter as it nears its end.
                rings[k].before = Tuning.growing * Tuning.glow.1 * (0.3 + 0.7 * min(1, state.rings[k].built / state.rings[k].length))
            }
            if isWhole { rings[k].lit = min(1, rings[k].lit + seconds / Tuning.calmSeconds) }
            if isWhole, !reducesMotion {
                rings[k].run = (rings[k].run + seconds * runRate(radius: state.rings[k].track.radius)).truncatingRemainder(dividingBy: 2 * .pi)
            }
        }
        move(seconds, state)
    }

    /// How fast the beads of a ring this big run, radians a second.
    func runRate(radius: Double) -> Double {
        min(Tuning.fastest, mix(Tuning.run, level) * pow(Tuning.runRadius / max(1, radius), 1.5))
    }

    /// The most seams of the shimmer that can pass a place in a second, on average, at the worst there is.
    static func seamsPassing(level: Double) -> Double {
        let gain = max(Tuning.bend.0 + Tuning.leaning * Tuning.lean.0, Tuning.bend.1 + Tuning.leaning * Tuning.lean.1)
        var speed = 0.0, all = 0.0
        for _ in 0..<Tuning.layers {
            // (what the drift moves a bend by, and what the bend before it does)
            speed = (1 + Tuning.leaning) * mix(Tuning.drift, level) + gain * speed
            // A seam is where two waves cancel, which is on two sets of lines.
            all += 2 * (mix(Tuning.sweep, level) + (Tuning.cut.0 + Tuning.cut.1) * speed) / (2 * .pi)
        }
        return all
    }

    /// Everything that moves by itself. With Reduce Motion nothing does.
    private mutating func move(_ seconds: Double, _ state: CyclerState) {
        guard level > 0, !reducesMotion else {
            for i in arcs.indices where arcs[i].isAlive { arcs[i].age = arcs[i].life }
            return
        }
        func on(_ phase: Double, _ rate: Double) -> Double { (phase + seconds * rate).truncatingRemainder(dividingBy: 2 * .pi) }
        phases.breath = on(phases.breath, 2 * .pi * mix(Tuning.breathing, level))
        phases.slow = on(phases.slow, 0.12 + 0.3 * level)
        phases.fast = on(phases.fast, 0.7 + 1.6 * level)
        phases.sweep = on(phases.sweep, mix(Tuning.sweep, level))
        phases.drift = on(phases.drift, mix(Tuning.drift, level))
        phases.sparkle += seconds / Tuning.sparkleSeconds
        for i in arcs.indices where arcs[i].isAlive { arcs[i].age += seconds }
        guard rings.contains(where: \.isWhole) else { return }
        // (few at first: the square of the level)
        due = min(3, due + seconds * mix(Tuning.arcs, level * level))
        while due >= 1 {
            due -= 1
            // (all of them alight: none is cut short for another)
            if !arcs[nextArc].isAlive { begin(state) }
        }
    }

    private mutating func begin(_ state: CyclerState) {
        // (no random numbers: the picture is the same each time, and nobody could tell)
        begun += 1
        let n = Double(begun), closed = rings.count(where: \.isWhole)
        var skip = Int(Self.chance(n, 1) * Double(closed)), from = 0
        for k in rings.indices where rings[k].isWhole {
            from = k
            if skip == 0 { break }
            skip -= 1
        }
        let radius = state.rings[from].track.radius
        var to: Int?
        for k in rings.indices where rings[k].isWhole {
            let r = state.rings[k].track.radius
            if r < radius, r > to.map({ state.rings[$0].track.radius }) ?? 0 { to = k }
        }
        arcs[nextArc] = Arc(from: from, to: to, angle: 2 * .pi * Self.chance(n, 2), twist: 0.7 * (Self.chance(n, 3) - 0.5), seed: n, age: 0,
                            life: mix(Tuning.arcLife, Self.chance(n, 4)))
        nextArc = (nextArc + 1) % Self.arcCount
    }

    /// 0..<1, always the same for the same two numbers.
    static func chance(_ n: Double, _ salt: Double) -> Double {
        let x = sin(n * 12.9898 + salt * 78.233) * 43758.5453
        return x - x.rounded(.down)
    }

    /// The light of ring `k`, before any flare: closed, or home's as it grows. Steady with Reduce Motion.
    func glow(_ k: Int) -> Double {
        let closed = mix(Tuning.glow, level) * mix(1, Tuning.hush.rings, hush)
        return mix(rings[k].before, closed, rings[k].lit) * breath(k)
    }

    /// The light ring `k` has where the wave of its flare has not come yet.
    func ahead(_ k: Int) -> Double { rings[k].before * breath(k) }

    private func breath(_ k: Int) -> Double { reducesMotion ? 1 : 1 + mix(Tuning.breath, level) * sin(phases.breath + Double(k) * 1.3) }

    /// The star's size against what it is in an ordinary game: it only grows with the level.
    var star: Double { 1 + Tuning.star * level + Tuning.kick * kick }
    /// Of the light of everything but the rings and a flare, how much there is for the hand.
    var rest: Double { mix(1, Tuning.hush.rest, hush) }
    /// The shimmer over everything, 0...1.
    var shimmer: Double { reducesMotion ? 0 : smooth((level - Tuning.shimmerFrom) / (1 - Tuning.shimmerFrom)) }

    /// The star's answer to a flare, 0 and up.
    var kick: Double { rings.reduce(0) { max($0, ($1.flare?.kick ?? 0) * ($1.flare?.power ?? 0)) } }

    /// The flare whose shock is drawn: of those that have one, the newest. (One whose wave still runs takes nothing from it.)
    var shocking: Flare? {
        var out: Flare?
        for ring in rings {
            guard let flare = ring.flare, flare.shock != nil else { continue }
            if flare.time < out?.time ?? .infinity { out = flare }
        }
        return out
    }

    /// How lit something `far` from the star is by the shock that has just passed it, 0...1.
    func flash(at far: Double) -> Double {
        guard let flare = shocking, let shock = flare.shock else { return 0 }
        // (what goes inward goes no further than the star, which takes it)
        let since = flare.way - abs(far - flare.radius)
        guard since > 0, since < Tuning.flashLength else { return 0 }
        return pow(1 - since / Tuning.flashLength, 2) * min(1, 1.3 * (1 - shock) * flare.power)
    }

    #if DEBUG
    /// For a picture: the last ring that closed closes again.
    mutating func flareAgain() { if let k = rings.lastIndex(where: \.isWhole) { rings[k] = Ring() } }
    /// And its flare gets no further than this many seconds in.
    mutating func hold(at time: Double) { for k in rings.indices { if let now = rings[k].flare?.time { rings[k].flare!.time = min(now, time) } } }
    #endif
}

private func mix(_ a: Double, _ b: Double, _ k: Double) -> Double { a + (b - a) * k }
private func mix(_ ends: (Double, Double), _ k: Double) -> Double { mix(ends.0, ends.1, k) }
private func smooth(_ x: Double) -> Double {
    let t = max(0, min(1, x))
    return t * t * (3 - 2 * t)
}

/// Draws it: one sheet of light over the whole screen, whose shader paints every ring's light and the
/// shock, and small lights from a fixed pool. All of it is under the roads, the probes and whatever else
/// a hand needs, and only ever adds light.
@MainActor
final class CyclerFrenzyView {
    let node = SKNode()
    private let sheet: SKSpriteNode
    private let lights: GlowPool
    /// Arcs, each this many pieces.
    private let lines: LinePool
    private static let pieces = 9
    private let warm = SKColor.rgb(255, 214, 150), hot = SKColor.rgb(214, 232, 255)
    /// How the world lies on the sheet: its size, and the middle of the screen from the star, world units.
    private let view = SKUniform(name: "u_view", vectorFloat4: .zero)
    /// The shock: how far from the star it is on its way out, and in; strength; how thick, world units.
    private let shock = SKUniform(name: "u_shock", vectorFloat4: .zero)
    /// The sky's: its glow, rays and shimmer; and how far out the system reaches, world units.
    private let sky = SKUniform(name: "u_sky", vectorFloat4: .zero)
    /// What moves, radians: slow, fast; how much home's colour there is in the light; and home's own where its flare has not come yet.
    private let moves = SKUniform(name: "u_moves", vectorFloat4: .zero)
    /// The shimmer's: how far its seams have swept, and their bends drifted, radians.
    private let seams = SKUniform(name: "u_seams", vectorFloat4: .zero)
    /// Each ring: radius; light; how far round its beads are; how wide its light is, world units.
    private let bands: [SKUniform]
    /// And: its hub's angle; from there, where its light begins and ends; its flare.
    private let parts: [SKUniform]
    /// Frames for which the sheet is drawn with nothing to show: a shader's first use takes a while.
    private var warming = 4

    /// (two for each arc, the sparkles, two for each thing a shock passes, and the heads of a wave)
    static let lightCount = 120, lineCount = CyclerFrenzy.arcCount * pieces

    /// `z`: over the bands of the rings and under everything else but the sky.
    init(_ textures: CyclerTextures, z: Double) {
        let every = 0..<CyclerSystem.mostPlanets
        bands = every.map { SKUniform(name: "u_band\($0)", vectorFloat4: .zero) }
        parts = every.map { SKUniform(name: "u_part\($0)", vectorFloat4: .zero) }
        sheet = SKSpriteNode(texture: textures.blank)
        sheet.shader = SKShader(source: Self.source, uniforms: [view, shock, sky, moves, seams] + bands + parts)
        sheet.zPosition = z
        lights = GlowPool(Self.lightCount, textures, z: z + 0.1)
        lines = LinePool(Self.lineCount, textures, z: z + 0.05)
        for child in [sheet, lines.node, lights.node] { node.addChild(child) }
    }

    /// (tests)
    var isSheetShowing: Bool { !sheet.isHidden && sheet.size.width > 1 }
    var isSheetHidden: Bool { sheet.isHidden }
    /// How far from the star the shock is on its way in, and how strong, as the shader has it.
    var shockShown: (inward: Double, strength: Double) { (Double(shock.vectorFloat4Value.y), Double(shock.vectorFloat4Value.z)) }
    /// The least light there is anywhere on home's ring, as the shader has it.
    var homeShown: Double { Double(parts[parts.count - 1].vectorFloat4Value.y > 0 ? moves.vectorFloat4Value.w : bands[bands.count - 1].vectorFloat4Value.y) }
    var lightsShown: Int { lights.count }
    var linesShown: Int { lines.count }

    func draw(_ f: CyclerFrame) {
        let frenzy = f.frenzy, scale = f.view.scale, middle = f.view.screen(.zero), state = f.game.state
        lights.begin()
        lines.begin()
        defer {
            lights.end()
            lines.end()
        }
        // (once the star is out, so is all of this)
        guard frenzy.level > 0, f.ending?.isStarOut != true else {
            // (all of its numbers are nothing, and so is what it paints)
            if warming > 0 { warming -= 1 }
            sheet.size = CGSize(width: 1, height: 1)
            sheet.isHidden = warming == 0
            return
        }
        sheet.isHidden = false
        sheet.size = f.size
        warming = 0
        view.vectorFloat4Value = vector_float4(Float(f.size.width / scale), Float(f.size.height / scale), Float(middle.x / scale), Float(middle.y / scale))

        // Home's is the last of them, whichever it is: the shader paints that one in Tide's colour.
        let last = bands.count - 1
        for k in bands.indices { bands[k].vectorFloat4Value = .zero }
        let pull = f.ending?.pull ?? 1, level = frenzy.level, width = mix(CyclerFrenzy.Tuning.width, level)
        var homeShare = 0.0, ahead = 0.0
        for k in 0..<min(state.rings.count, frenzy.rings.count) {
            let ring = state.rings[k], look = frenzy.rings[k], isHome = ring.planet == Cycler.tide, at = isHome ? last : k
            let hub = ring.hubAngle(atStep: f.now, dt: Cycler.engine.dt), bloom = (look.flare?.bloom ?? 0) * (look.flare?.power ?? 0)
            let surge = f.surge(k)
            if look.lit > 0 {
                if isHome { ahead = frenzy.ahead(k) * (1 + 1.6 * surge) }
                let from = look.flare.map { .pi * (1 - $0.wave) } ?? -1
                bands[at].vectorFloat4Value = vector_float4(Float(ring.track.radius * pull), Float(frenzy.glow(k) * (1 + 1.6 * surge)), Float(frenzy.reducesMotion ? -1 : look.run),
                                                            Float(max(width, 6 / scale) * (1 + 0.8 * surge) * (0.25 + 0.75 * pull)))
                parts[at].vectorFloat4Value = vector_float4(Float(hub.truncatingRemainder(dividingBy: 2 * .pi)), Float(from > 0.001 ? from : -1), 4, Float(bloom))
                if isHome { homeShare = 1 }
                if let flare = look.flare { draw(flare, ring, hub, from, f) }
            } else if isHome {
                // What there is of home's. (Its end is soft, and gone when there is none.)
                let part = min(1, ring.built / ring.length), drawn = f.rings.rings[k]
                homeShare = part
                bands[at].vectorFloat4Value = vector_float4(Float(ring.track.radius), Float(frenzy.glow(k)), -1, Float(max(width, 6 / scale)))
                parts[at].vectorFloat4Value = vector_float4(Float(hub.truncatingRemainder(dividingBy: 2 * .pi)), -1, Float(drawn.halfAngle * (1 + 0.3 / .pi)), 0)
            }
        }
        // (it goes with what is left of the system as that falls into the star)
        let left = (f.ending?.light ?? 1) * frenzy.rest, T = CyclerFrenzy.Tuning.self
        sky.vectorFloat4Value = vector_float4(Float(T.sky * level * left), Float((frenzy.reducesMotion ? 0 : T.rays * level * level) * left), Float(T.shimmer * frenzy.shimmer * left),
                                              Float(state.system.extent))
        moves.vectorFloat4Value = vector_float4(Float(frenzy.phases.slow), Float(frenzy.phases.fast), Float(0.6 * homeShare), Float(ahead))
        seams.vectorFloat4Value = vector_float4(Float(frenzy.phases.sweep), Float(frenzy.phases.drift), 0, 0)
        drawShock(f)
        guard !frenzy.reducesMotion else { return }
        drawArcs(f, left)
        drawSparkles(f, left)
    }

    private func drawArcs(_ f: CyclerFrame, _ left: Double) {
        let state = f.game.state, frenzy = f.frenzy
        for arc in frenzy.arcs where arc.isAlive && arc.from < state.rings.count {
            let ring = state.rings[arc.from], light = arc.light * left * (0.55 + 0.45 * frenzy.level)
            let a = ring.hubAngle(atStep: f.now, dt: Cycler.engine.dt) + arc.angle, R = ring.track.radius
            let r = arc.to.map { state.rings[$0].track.radius } ?? state.system.starRadius * 0.8
            // Crooked, each crook wandering a little while it lives; straight at its ends.
            func point(_ i: Int) -> Vec2 {
                let q = Double(i) / Double(Self.pieces), n = Double(i) + arc.seed * 17, away = sin(.pi * q)
                let crook = (CyclerFrenzy.chance(n, 5) - 0.5) * 2 + 0.5 * sin(arc.age * 7 + n * 2.1)
                let far = R + (r - R) * q, along = a + arc.twist * q + away * crook * 13 / max(30, far)
                return Vec2(far * cos(along), far * sin(along))
            }
            var from = f.view.screen(point(0))
            let start = from, color = arc.to == nil ? warm : hot, width = 1.3 + 1.7 * frenzy.level
            for i in 1...Self.pieces {
                let to = f.view.screen(point(i))
                lines.line(from, to, width, color, light)
                from = to
            }
            lights.glow(.white, start, 9 + 9 * frenzy.level, light)
            lights.glow(arc.to == nil ? .gold : .sky, from, 14 + 14 * frenzy.level, light)
        }
    }

    /// Glints that come and go along the closed rings, each somewhere else the next time.
    private func drawSparkles(_ f: CyclerFrame, _ left: Double) {
        let state = f.game.state, frenzy = f.frenzy, count = Int(Double(CyclerFrenzy.Tuning.sparkles) * frenzy.level)
        for i in 0..<count {
            let k = i % state.rings.count
            guard frenzy.rings[k].lit > 0 else { continue }
            let t = frenzy.phases.sparkle + CyclerFrenzy.chance(Double(i), 6), turn = t.rounded(.down), light = pow(sin(.pi * (t - turn)), 2)
            let a = 2 * .pi * CyclerFrenzy.chance(Double(i) + 31 * turn.truncatingRemainder(dividingBy: 1024), 7), R = state.rings[k].track.radius
            let at = f.view.screen(Vec2(R * cos(a), R * sin(a)))
            guard f.shows(at) else { continue }
            lights.glint(at, 12 + 16 * frenzy.level, light * left)
        }
    }

    /// The heads of the wave as it runs, and the burst where they meet.
    private func draw(_ flare: CyclerFrenzy.Flare, _ ring: CyclerCore.Ring, _ hub: Double, _ from: Double, _ f: CyclerFrame) {
        let R = ring.track.radius, size = 60 + 60 * flare.power
        func place(_ a: Double) -> Vec2 { f.view.screen(Vec2(R * cos(a), R * sin(a))) }
        if let shock = flare.shock {
            let left = pow(1 - shock, 3), at = place(hub)
            lights.glow(.white, at, size * (1.2 + 1.6 * shock), left)
            lights.glint(at, size * (1.5 + shock), left)
        } else {
            let strength = 0.4 + 0.6 * flare.wave
            for way in [-1.0, 1.0] {
                let at = place(hub + way * from)
                lights.glow(ring.planet == Cycler.tide ? .sky : .gold, at, size, strength)
                lights.glow(.white, at, size * 0.4, strength)
                lights.glint(at, size * 0.8, strength)
            }
        }
    }

    /// The shock rolling out across the system, and what it has just passed.
    private func drawShock(_ f: CyclerFrame) {
        let frenzy = f.frenzy
        guard let flare = frenzy.shocking, let through = flare.shock else {
            shock.vectorFloat4Value = .zero
            return
        }
        shock.vectorFloat4Value = vector_float4(Float(flare.radius + flare.way), Float(flare.radius - flare.way),
                                                Float(flare.power * pow(1 - through, 1.2)), Float(26 + 30 * flare.power))
        func flash(_ place: Vec2, _ size: Double) {
            let light = frenzy.flash(at: place.length), at = f.view.screen(place)
            guard light > 0, f.shows(at, margin: 60) else { return }
            lights.glow(.white, at, size * (1 + light), light)
            lights.glint(at, size * 1.3, light)
        }
        for probe in f.game.state.probes { if let place = f.game.place(probe.id) { flash(place, 30) } }
        for station in f.game.state.stations { if let place = f.game.place(station.id) { flash(place, 38) } }
        if let place = f.game.place(Cycler.tide) { flash(place, 60) }
    }

    /// Places are world units from the star. What it gives has no alpha, so it is added to what is under it.
    private static let source = {
        let T = CyclerFrenzy.Tuning.self
        return """
        #define BEADS \(T.beads)
        #define LAYERS \(T.layers)
        #define BEND vec2(\(T.bend.0), \(T.bend.1))
        #define LEAN vec2(\(T.lean.0), \(T.lean.1))
        #define LEANING \(T.leaning)
        #define CUT vec2(\(T.cut.0), \(T.cut.1))

        """ + painting
    }()
    private static let painting = """
    vec3 ringLight(float d, float a, vec4 band, vec4 part, vec4 moves, float ahead, vec3 tint) {
        float off = d - band.x, far = abs(off), w = band.w * (1.0 + 1.6 * part.w);
        if (band.y + part.w <= 0.001 || far > 6.0 * w) { return vec3(0.0); }
        float from = abs(fract((a - part.x) / 6.2831853 + 0.5) - 0.5) * 6.2831853;
        float there = smoothstep(part.y - 0.02, part.y + 0.02, from) * (1.0 - smoothstep(part.z - 0.3, part.z, from));
        float near = exp(-far / (0.25 * w));
        // The wave: hottest at its head, and what is behind it stays lit.
        float head = part.y > 0.0 ? exp(-max(from - part.y, 0.0) / 0.35) : 0.0;
        float hot = part.w * (1.0 + 1.5 * head) + head * 0.8;
        // Tongues of it lick outward; beads run round it, each with a long tail.
        float lick = 0.75 + 0.45 * sin(7.0 * a + 2.0 * moves.x + band.x) * sin(11.0 * a - moves.y);
        float wide = exp(-far / (w * (off > 0.0 ? lick : 0.8)));
        float bead = 0.0;
        if (band.z >= 0.0) {
            float behind = fract((band.z - a) * BEADS / 6.2831853);
            bead = there * band.y * exp(-behind * 4.0) * smoothstep(0.0, 0.02, behind) * exp(-far / (0.16 * w));
        }
        vec3 light = (tint + vec3(0.5)) * bead * 1.6 + tint * (mix(ahead, band.y, there) * (0.7 * near + 0.35 * wide) + there * hot * (0.9 * near + 0.6 * wide)) + vec3(1.0) * there * hot * 0.8 * near;
        return light;
    }
    void main() {
        vec2 p = (v_tex_coord - vec2(0.5)) * u_view.xy - u_view.zw;
        float d = length(p), a = atan(p.y, p.x);
        vec3 sun = vec3(1.0, 0.66, 0.28), tide = vec3(0.35, 0.68, 1.0);
        vec3 light = ringLight(d, a, u_band0, u_part0, u_moves, 0.0, sun) + ringLight(d, a, u_band1, u_part1, u_moves, 0.0, sun)
            + ringLight(d, a, u_band2, u_part2, u_moves, 0.0, sun) + ringLight(d, a, u_band3, u_part3, u_moves, 0.0, sun) + ringLight(d, a, u_band4, u_part4, u_moves, u_moves.w, tide);
        // The sky in the rings' light, brightest inside the system.
        float out0 = d / u_sky.w;
        vec3 hue = mix(vec3(1.0, 0.54, 0.18), vec3(0.4, 0.55, 1.0), u_moves.z);
        light += hue * u_sky.x * (0.35 + exp(-out0 * out0 * 1.6));
        if (u_sky.y > 0.0) {
            float ray = sin(5.0 * a + 2.0 * u_moves.x) * sin(8.0 * a - 3.0 * u_moves.x) + 0.6 * sin(13.0 * a + u_moves.y) * sin(3.0 * a - u_moves.x);
            light += mix(hue, vec3(1.0, 0.85, 0.6), 0.5) * u_sky.y * max(ray, 0.0) * exp(-out0 * 1.7);
        }
        if (u_sky.z > 0.0) {
            // Bright seams that wander, as on the floor of a pool: bent by themselves, and turned each time, so that they never repeat.
            vec2 q = p * 0.021, bent = q;
            float seams = 0.0;
            float way = 1.0;
            for (int i = 0; i < LAYERS; i++) {
                bent = q + vec2(sin(bent.y * BEND.x + u_seams.y), cos(bent.x * BEND.y - u_seams.y)) + LEANING * vec2(cos(bent.y * LEAN.x - u_seams.y), sin(bent.x * LEAN.y + u_seams.y));
                seams += 0.05 / (0.05 + abs(sin(bent.x * CUT.x + way * u_seams.x) + cos(bent.y * CUT.y)));
                way = -way;
                q = vec2(0.8 * q.x - 0.6 * q.y, 0.6 * q.x + 0.8 * q.y) * 1.23;
            }
            float seam = min(1.2, seams * 0.55);
            light += (hue + vec3(0.25)) * u_sky.z * seam * (0.1 + exp(-out0 * out0 * 1.3));
        }
        if (u_shock.z > 0.001) {
            // A sharp front with its colours a little apart, and a long glow behind it.
            vec3 at = vec3(d) + vec3(3.0, 0.0, -3.0);
            vec3 out_ = u_shock.x - at, in_ = at - u_shock.y;
            vec3 one = smoothstep(vec3(-4.0), vec3(12.0), out_) * exp(-max(out_, vec3(0.0)) / u_shock.w);
            vec3 two = smoothstep(vec3(-4.0), vec3(12.0), in_) * exp(-max(in_, vec3(0.0)) / u_shock.w);
            light += (one + two) * vec3(1.0, 0.86, 0.7) * u_shock.z * 0.8;
        }
        // Softly to full, and no steps in the faint of it.
        light = vec3(1.0) - exp(-light);
        light += (fract(sin(dot(v_tex_coord, vec2(12.9898, 78.233)) * 100.0) * 43758.5453) - 0.5) / 255.0 * step(0.002, light.r + light.b);
        gl_FragColor = vec4(max(light, vec3(0.0)), 0.0) * v_color_mix.a;
    }
    """
}
