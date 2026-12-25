import CyclerCore
import Foundation
import SlingCore
import SpriteKit

/// The light of closed rings (0034): the flare as one closes, and what it goes on giving afterwards.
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
        static let run = 0.4
        /// The shock crosses this many system extents from its ring before it is gone.
        static let shockReach = 1.7
        /// How long what the shock passes stays lit, as the shock's way since, world units.
        static let flashLength = 110.0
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
        var wave: Double { pow(min(1, time / (seconds * Tuning.run)), 1.5) }
        /// How far the shock is through its life, 0...1. Nil: the wave is still running.
        var shock: Double? {
            let start = seconds * Tuning.run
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
        fileprivate var isWhole = false
    }

    private(set) var rings = [Ring](repeating: Ring(), count: CyclerSystem.mostPlanets)
    private(set) var reducesMotion = false
    /// The newest flare: its shock is the one that is drawn.
    private(set) var newest = 0

    init(_ light: CyclerRingLight) {
        for (k, ring) in light.rings.enumerated() where ring.isWhole { rings[k] = Ring(lit: 1, isWhole: true) }
    }

    mutating func frame(_ seconds: Double, _ light: CyclerRingLight, in state: CyclerState, reducesMotion: Bool) {
        self.reducesMotion = reducesMotion
        let all = state.system.planets.count
        for k in 0..<min(light.rings.count, state.rings.count) {
            // (as it is drawn: it flares as its seam is seen to close, a moment after the rules closed it)
            let isWhole = light.rings[k].isWhole
            if isWhole, !rings[k].isWhole, !reducesMotion {
                rings[k].lit = 1
                rings[k].flare = Flare(size: Double(state.rings.count { $0.isClosed }) / Double(all), radius: state.rings[k].track.radius,
                                       reach: state.rings[k].track.radius + Tuning.shockReach * state.system.extent)
                newest = k
            } else if rings[k].flare != nil {
                rings[k].flare!.time += seconds
                if rings[k].flare!.isOver || reducesMotion { rings[k].flare = nil }
            }
            rings[k].isWhole = isWhole
            if isWhole { rings[k].lit = min(1, rings[k].lit + seconds / Tuning.calmSeconds) }
        }
    }

    /// The star's answer to a flare, 0 and up.
    var kick: Double { rings.reduce(0) { max($0, ($1.flare?.kick ?? 0) * ($1.flare?.power ?? 0)) } }

    /// How lit something `far` from the star is by the shock that has just passed it, 0...1.
    func flash(at far: Double) -> Double {
        guard let flare = rings[newest].flare, let shock = flare.shock else { return 0 }
        // (what goes inward goes no further than the star, which takes it)
        let since = flare.way - abs(far - flare.radius)
        guard since > 0, since < Tuning.flashLength else { return 0 }
        return pow(1 - since / Tuning.flashLength, 2) * min(1, 1.3 * (1 - shock) * flare.power)
    }

    #if DEBUG
    /// For a picture: the last ring that closed closes again.
    mutating func flareAgain() { if let k = rings.lastIndex(where: \.isWhole) { rings[k] = Ring() } }
    /// And its flare gets no further than this many seconds in.
    mutating func hold(at time: Double) { if let now = rings[newest].flare?.time { rings[newest].flare!.time = min(now, time) } }
    #endif
}

private func mix(_ a: Double, _ b: Double, _ k: Double) -> Double { a + (b - a) * k }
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
    /// How the world lies on the sheet: its size, and the middle of the screen from the star, world units.
    private let view = SKUniform(name: "u_view", vectorFloat4: .zero)
    /// The shock: how far from the star it is on its way out, and in; strength; how thick, world units.
    private let shock = SKUniform(name: "u_shock", vectorFloat4: .zero)
    /// Each ring: radius; light; how far round its beads are; how wide its light is, world units.
    private let bands: [SKUniform]
    /// And: its hub's angle; from there, where its light begins and ends; its flare.
    private let parts: [SKUniform]
    /// Frames for which the sheet is drawn with nothing to show: a shader's first use takes a while.
    private var warming = 4

    static let lightCount = 40

    /// `z`: over the bands of the rings and under everything else but the sky.
    init(_ textures: CyclerTextures, z: Double) {
        let every = 0..<CyclerSystem.mostPlanets
        bands = every.map { SKUniform(name: "u_band\($0)", vectorFloat4: .zero) }
        parts = every.map { SKUniform(name: "u_part\($0)", vectorFloat4: .zero) }
        sheet = SKSpriteNode(texture: textures.blank)
        sheet.shader = SKShader(source: Self.source, uniforms: [view, shock] + bands + parts)
        sheet.zPosition = z
        lights = GlowPool(Self.lightCount, textures, z: z + 0.1)
        for child in [sheet, lights.node] { node.addChild(child) }
    }

    /// (tests)
    var isSheetShowing: Bool { !sheet.isHidden && sheet.size.width > 1 }
    var lightsShown: Int { lights.count }

    func draw(_ f: CyclerFrame) {
        let frenzy = f.frenzy, scale = f.view.scale, middle = f.view.screen(.zero), state = f.game.state
        lights.begin()
        defer { lights.end() }
        guard frenzy.rings.contains(where: { $0.lit > 0 }) else {
            // (all of its numbers are nothing, and so is what it paints)
            if warming > 0 { warming -= 1 }
            sheet.size = CGSize(width: 1, height: 1)
            sheet.isHidden = warming == 0
            return
        }
        sheet.isHidden = false
        sheet.size = f.size
        view.vectorFloat4Value = vector_float4(Float(f.size.width / scale), Float(f.size.height / scale), Float(middle.x / scale), Float(middle.y / scale))

        // Home's is the last of them, whichever it is: the shader paints that one in Tide's colour.
        let last = bands.count - 1
        for k in bands.indices { bands[k].vectorFloat4Value = .zero }
        for k in 0..<min(state.rings.count, frenzy.rings.count) where frenzy.rings[k].lit > 0 {
            let ring = state.rings[k], look = frenzy.rings[k], at = ring.planet == Cycler.tide ? last : k
            let hub = ring.hubAngle(atStep: f.now, dt: Cycler.engine.dt), bloom = (look.flare?.bloom ?? 0) * (look.flare?.power ?? 0)
            bands[at].vectorFloat4Value = vector_float4(Float(ring.track.radius), Float(0.45 * look.lit), 0, Float(max(14, 6 / scale)))
            let from = look.flare.map { .pi * (1 - $0.wave) } ?? -1
            parts[at].vectorFloat4Value = vector_float4(Float(hub.truncatingRemainder(dividingBy: 2 * .pi)), Float(from > 0.001 ? from : -1), 4, Float(bloom))
            if let flare = look.flare { draw(flare, ring, hub, from, f) }
        }
        drawShock(f)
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
        guard let flare = frenzy.rings[frenzy.newest].flare, let through = flare.shock else {
            shock.vectorFloat4Value = .zero
            return
        }
        shock.vectorFloat4Value = vector_float4(Float(flare.radius + flare.way), Float(max(-1, flare.radius - flare.way)),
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
    private static let source = """
    vec3 ringLight(float d, float a, vec4 band, vec4 part, vec3 tint) {
        float off = d - band.x, far = abs(off), w = band.w * (1.0 + 1.6 * part.w);
        if (band.y + part.w <= 0.001 || far > 6.0 * w) { return vec3(0.0); }
        float from = abs(fract((a - part.x) / 6.2831853 + 0.5) - 0.5) * 6.2831853;
        float there = smoothstep(part.y - 0.02, part.y + 0.02, from) * (1.0 - smoothstep(part.z - 0.02, part.z + 0.02, from));
        float near = exp(-far / (0.25 * w)), wide = exp(-far / w);
        // The wave: hottest at its head, and what is behind it stays lit.
        float head = part.y > 0.0 ? exp(-max(from - part.y, 0.0) / 0.35) : 0.0;
        float hot = part.w * (1.0 + 1.5 * head) + head * 0.8;
        vec3 light = tint * (band.y * (0.7 * near + 0.35 * wide) + hot * (0.9 * near + 0.6 * wide)) + vec3(1.0) * hot * 0.8 * near;
        return light * there;
    }
    void main() {
        vec2 p = (v_tex_coord - vec2(0.5)) * u_view.xy - u_view.zw;
        float d = length(p), a = atan(p.y, p.x);
        vec3 sun = vec3(1.0, 0.66, 0.28), tide = vec3(0.35, 0.68, 1.0);
        vec3 light = ringLight(d, a, u_band0, u_part0, sun) + ringLight(d, a, u_band1, u_part1, sun)
            + ringLight(d, a, u_band2, u_part2, sun) + ringLight(d, a, u_band3, u_part3, sun) + ringLight(d, a, u_band4, u_part4, tide);
        if (u_shock.z > 0.001) {
            // A sharp front with its colours a little apart, and a long glow behind it.
            vec3 at = vec3(d) + vec3(-5.0, 0.0, 5.0);
            vec3 out_ = u_shock.x - at, in_ = at - u_shock.y;
            vec3 one = smoothstep(vec3(0.0), vec3(6.0), out_) * exp(-max(out_, vec3(0.0)) / u_shock.w);
            vec3 two = smoothstep(vec3(0.0), vec3(6.0), in_) * exp(-max(in_, vec3(0.0)) / u_shock.w) * step(0.0, u_shock.y);
            light += (one + two) * vec3(1.0, 0.86, 0.7) * u_shock.z * 0.8;
        }
        // Softly to full, and no steps in the faint of it.
        light = vec3(1.0) - exp(-light);
        light += (fract(sin(dot(v_tex_coord, vec2(12.9898, 78.233)) * 100.0) * 43758.5453) - 0.5) / 255.0 * step(0.002, light.r + light.b);
        gl_FragColor = vec4(max(light, vec3(0.0)), 0.0) * v_color_mix.a;
    }
    """
}
