import SpriteKit

/// The end of a finished game (0030): the rings power up, fall into the star,
/// it winks into a black hole, and the hole grows until there is nothing else.
/// Picture and sound only: it reads the clock and nothing changes a game.
struct CyclerEnding {
    enum Phase: Int, Comparable {
        case power, fall, wink, grow, done
        static func < (a: Phase, b: Phase) -> Bool { a.rawValue < b.rawValue }
    }

    /// Seconds. (The scene's curtain adds its own fall after `done`, under the black.)
    static let power = 3.0, fall = 2.5, wink = 0.6, grow = 2.0
    /// Reduce Motion: the rings brighten, then the plain fade to black.
    static let reducedPower = 2.5
    /// The hole as it is before it grows, points.
    static let holeRadius = 14.0

    let reducesMotion: Bool
    private(set) var time = 0.0

    var phase: Phase {
        if reducesMotion { return time < Self.reducedPower ? .power : .done }
        if time < Self.power { return .power }
        if time < Self.power + Self.fall { return .fall }
        if time < Self.power + Self.fall + Self.wink { return .wink }
        if time < Self.power + Self.fall + Self.wink + Self.grow { return .grow }
        return .done
    }

    /// True as `phase` changes.
    mutating func frame(_ seconds: Double) -> Bool {
        let before = phase
        time += seconds
        return phase != before
    }

    private var powered: Double { min(1, time / (reducesMotion ? Self.reducedPower : Self.power)) }
    private var fallen: Double { reducesMotion ? 0 : max(0, min(1, (time - Self.power) / Self.fall)) }

    private static func smooth(_ x: Double) -> Double {
        let t = max(0, min(1, x))
        return t * t * (3 - 2 * t)
    }

    /// How lit the ring `rank`th from the star is, of `count`, 0...1: inside out,
    /// one after another to most of the way, then all together the rest.
    func surge(rank: Int, of count: Int) -> Double {
        let p = powered, start = 0.5 * Double(rank) / Double(max(1, count))
        return 0.55 * Self.smooth((p - start) / 0.2) + 0.45 * Self.smooth((p - 0.7) / 0.3)
    }

    /// Where everything in the system is, as a part of its distance from the
    /// star: every ring by the same part, so the outer ones are faster and all arrive together.
    var pull: Double { 1 - pow(fallen, 2.2) }
    /// Probes, stations, rocks and planets against the rings.
    var dim: Double { (1 - 0.65 * Self.smooth(powered)) * (1 - Self.smooth((fallen - 0.6) / 0.4)) }
    /// The light over the whole sky (0034), which goes only as the last of the rings reaches the star.
    var light: Double { 1 - Self.smooth((fallen - 0.6) / 0.4) }
    /// The star's size as the light reaches it.
    var swell: Double { 1 + 2.2 * Self.smooth(fallen) * fallen }
    var isStarOut: Bool { phase >= .wink && !reducesMotion }

    /// The black disc's radius, points; `far` reaches the screen's furthest corner from it. Nil: none yet.
    func hole(covering far: Double) -> Double? {
        guard isStarOut else { return nil }
        let since = time - Self.power - Self.fall
        // (it opens at once, holds a beat, then grows, easing in)
        if since < Self.wink { return Self.holeRadius * Self.smooth(since / 0.12) }
        let g = min(1, (since - Self.wink) / Self.grow)
        return Self.holeRadius + (far + 4 - Self.holeRadius) * g * g * g
    }
}

/// The black disc with a thin bright rim, over everything but the pill.
@MainActor
final class CyclerHole {
    let node: SKSpriteNode
    private let shape = SKUniform(name: "u_hole", vectorFloat4: .zero)

    #if DEBUG
    /// Tests: how big the disc on screen is; nil: none.
    var radiusForTesting: Double? {
        !node.isHidden && node.size.width > 1 ? node.size.width / 2 - Self.glow : nil
    }
    #endif

    /// Points of glow outside the rim.
    private static let glow = 14.0

    init(_ textures: CyclerTextures, z: CGFloat) {
        // (a clear sprite would give the shader no alpha, and nothing would be seen)
        node = SKSpriteNode(texture: textures.blank, size: CGSize(width: 1, height: 1))
        node.zPosition = z
        node.isHidden = true
        let shader = SKShader(source: Self.source)
        shader.uniforms = [shape]
        node.shader = shader
    }

    /// `radius` nil: not there. (`warm`: a dot nobody sees, so the shader is built before it is needed.)
    func show(_ radius: Double?, at middle: CGPoint, warm: Bool) {
        guard let radius else {
            node.isHidden = !warm
            node.size = CGSize(width: 1, height: 1)
            shape.vectorFloat4Value = .zero
            return
        }
        let half = radius + Self.glow
        node.isHidden = false
        node.position = middle
        node.size = CGSize(width: 2 * half, height: 2 * half)
        shape.vectorFloat4Value = vector_float4(Float(half), Float(radius), 1.4, Float(min(1, radius / 6)))
    }

    private static let source = """
    void main() {
        float d = length(v_tex_coord - vec2(0.5)) * 2.0 * u_hole.x - u_hole.y;
        float inside = (1.0 - smoothstep(-0.7, 0.7, d)) * u_hole.w;
        float out_ = max(d, 0.0);
        float rim = (exp(-d * d / (u_hole.z * u_hole.z)) + 0.35 * exp(-out_ / 4.0) * step(0.0, d)) * u_hole.w;
        rim = min(rim, 1.0);
        vec3 light = vec3(1.0, 0.93, 0.8) * rim;
        gl_FragColor = vec4(light, max(inside, rim)) * v_color_mix.a;
    }
    """
}
