import CyclerCore
import Foundation
import SlingCore
import SpriteKit

/// How the rings look as they grow (0029): each a little behind what the rules say is built, so
/// that ore handed over in bursts lays tile steadily; how far one just begun has
/// folded open; and the light that runs round one as it closes. It only reads the
/// rules' rings, so a game that is opened again looks as it did.
struct CyclerRingLight {
    /// How long a planet takes to fold open into its first arc, s, and the light to run round a ring that has closed.
    static let openSeconds = 1.5, pulseSeconds = 1.8
    /// What is built shows this soon, s; and what closes a ring, sooner.
    static let laySeconds = 1.2, closeSeconds = 0.25

    struct Ring {
        let planet: BodyID
        let length: Double
        /// How much of it is drawn, once it is open.
        fileprivate(set) var laid: Double
        /// 0...1: how far it has folded open.
        fileprivate(set) var open = 1.0
        /// The light of its ends as they lay tile, 0...1.
        fileprivate(set) var glint = 0.0
        /// How far the light of its closing has got, 0 at the seam and 1 at the hub. Nil: there is none.
        fileprivate(set) var pulse: Double?
        /// Where the builder was as it touched, from the planet's middle.
        fileprivate(set) var touch = Vec2.zero

        var isWhole: Bool { laid >= length }
        /// Fast, then settling.
        var opened: Double { 1 - pow(1 - open, 3) }
        /// As `CyclerCore.Ring.halfAngle`, of what is drawn.
        var halfAngle: Double { isWhole ? .pi : .pi * laid * opened / length }
    }

    private(set) var rings: [Ring] = []
    /// Where the builder touched a planet whose ring hasn't been seen yet.
    private var touched: (planet: BodyID, at: Vec2)?

    init(_ rings: Rings) {
        self.rings.reserveCapacity(CyclerSystem.mostPlanets)
        for ring in rings { self.rings.append(Ring(planet: ring.planet, length: ring.length, laid: ring.built)) }
    }

    /// The builder has just converted `planet`, from `at` off its middle.
    mutating func touch(_ planet: BodyID, at: Vec2) { touched = (planet, at) }

    mutating func frame(_ seconds: Double, _ now: Rings) {
        for k in 0..<now.count {
            let ring = now[k]
            if k >= rings.count {
                rings.append(Ring(planet: ring.planet, length: ring.length, laid: ring.built, open: 0))
                if let touched, touched.planet == ring.planet { rings[k].touch = touched.at }
                touched = nil
            }
            rings[k].open = min(1, rings[k].open + seconds / Self.openSeconds)
            let was = rings[k].laid, wasWhole = rings[k].isWhole
            var laid = was + (ring.built - was) * (1 - exp(-seconds / (ring.isClosed ? Self.closeSeconds : Self.laySeconds)))
            // (the last of it at once: a seam as narrow as a thread is no seam)
            if ring.built - laid < (ring.isClosed ? 0.3 : 0.01) { laid = ring.built }
            rings[k].laid = laid
            // All of its light at a few units a second, and it stays a moment.
            let pace = seconds > 0 ? min(1, (laid - was) / seconds / 4) : 0
            rings[k].glint = max(pace, max(0, rings[k].glint - seconds / 0.8))
            if let pulse = rings[k].pulse { rings[k].pulse = pulse < 1 ? min(1, pulse + seconds / Self.pulseSeconds) : nil }
            if rings[k].isWhole, !wasWhole { rings[k].pulse = 0 }
        }
    }

    /// How far `planet` has become the hub of its panel, 0...1.
    func hub(_ planet: BodyID) -> Double {
        for ring in rings where ring.planet == planet { return ring.opened }
        return 0
    }
}

/// The rings: each one sprite, a square round the star with a shader that paints
/// the band of panel on the planet's track. So it is sharp at any zoom, and
/// nothing is made or laid out again as it grows, turns or is zoomed: a frame
/// sets a place, a size, a rotation and a few numbers. The hub of each is a plate behind its planet.
@MainActor
final class CyclerRingsView {
    let node = SKNode()

    private struct Look {
        let band: SKSpriteNode
        /// Radius of the track, half the square's side, half angle, units a pixel; half the band's width, pulse, glint, time.
        let shape: SKUniform, light: SKUniform
        /// How many tiles go round; the light its sun side catches; the cells' own colour.
        let tiles: SKUniform, lit: SKUniform, cell: SKUniform
        /// How lit up it is by the ending (0030), 0...1.
        let surge: SKUniform
        var painted: BodyID?
    }
    private var looks: [Look]
    private let plates: [SKSpriteNode]
    private let fold: SKSpriteNode
    /// Frames for which each shader is drawn with nothing to show: the first use of one takes a while, and the first arc is no time for it.
    private var warming = 4

    /// Half as wide as a band is, world units, and at least this, points.
    static let halfWidth = 3.0, leastHalfWidth = 1.5
    /// About as long as a tile is.
    static let tile = 8.0
    /// Light round the band is drawn this far out.
    private static let spill = 9.0
    /// The panel's colour: the star's own light, off its sun side. (Home's is Tide's blue-white.)
    static let color = SKColor.rgb(255, 222, 150)
    private static let sun = vector_float3(1, 0.85, 0.56), tide = vector_float3(0.68, 0.88, 1)
    private static let cells = vector_float3(0.16, 0.17, 0.34), tideCells = vector_float3(0.12, 0.24, 0.46)

    init(_ textures: CyclerTextures, z: Double, plateZ: Double) {
        looks = (0..<CyclerSystem.mostPlanets).map { _ in
            let shape = SKUniform(name: "u_shape", vectorFloat4: .zero), light = SKUniform(name: "u_light", vectorFloat4: .zero)
            let tiles = SKUniform(name: "u_tiles", float: 1)
            let lit = SKUniform(name: "u_lit", vectorFloat3: Self.sun), cell = SKUniform(name: "u_cell", vectorFloat3: Self.cells)
            let band = SKSpriteNode(texture: textures.blank)
            let surge = SKUniform(name: "u_surge", float: 0)
            band.shader = SKShader(source: Self.source, uniforms: [shape, light, tiles, lit, cell, surge])
            band.zPosition = z
            band.isHidden = true
            return Look(band: band, shape: shape, light: light, tiles: tiles, lit: lit, cell: cell, surge: surge)
        }
        plates = (0..<CyclerSystem.mostPlanets - 1).map { _ in
            let plate = SKSpriteNode(texture: textures.plate)
            plate.zPosition = plateZ
            plate.isHidden = true
            return plate
        }
        fold = SKSpriteNode(texture: textures.builder)
        fold.zPosition = plateZ + 0.05
        fold.isHidden = true
        for child in looks.map(\.band) + plates + [fold] { node.addChild(child) }
    }

    /// (tests)
    var shown: Int { looks.count { !$0.band.isHidden } }
    var nodeCount: Int { node.children.count }

    func draw(_ f: CyclerFrame, glows: GlowPool) {
        let rings = f.game.state.rings, middle = f.view.screen(.zero), scale = f.view.scale
        // The star to the nearest and the furthest corner of the screen: a ring wholly within or beyond isn't drawn.
        let w = f.size.width / 2, h = f.size.height / 2, x = abs(middle.x), y = abs(middle.y)
        let nearest = Vec2(max(0, x - w), max(0, y - h)).length, furthest = Vec2(x + w, y + h).length
        var isFolding = false
        for k in looks.indices {
            guard k < f.rings.rings.count, k < rings.count else {
                hide(k)
                continue
            }
            let ring = rings[k], drawn = f.rings.rings[k], pull = f.ending?.pull ?? 1, R = ring.track.radius * pull, isHome = ring.planet == f.game.system.home.id
            // (in the ending: brighter than anything in play, and thinner as it falls)
            let surge = f.ending.map { end in end.surge(rank: rings.count { $0.track.radius < ring.track.radius }, of: rings.count) } ?? 0
            let half = max(Self.halfWidth, Self.leastHalfWidth / scale) * (0.3 + 0.7 * pull), out = half + Self.spill * (1 + 2 * surge)
            let hub = ring.hubAngle(atStep: f.now, dt: Cycler.engine.dt).truncatingRemainder(dividingBy: 2 * .pi)
            if (R + out) * scale < nearest || (R - out) * scale > furthest { hideBand(k) } else {
                if looks[k].painted != ring.planet { paint(k, ring.planet, length: ring.length, isHome: isHome) }
                let band = looks[k].band, side = 2 * (R + out) * scale
                band.isHidden = false
                // (gone only as they reach the star)
                band.alpha = min(1, pull * 12)
                looks[k].surge.floatValue = Float(surge)
                band.position = CGPoint(middle)
                band.size = CGSize(width: side, height: side)
                band.zRotation = hub
                looks[k].shape.vectorFloat4Value = vector_float4(Float(R), Float(R + out), Float(drawn.halfAngle), Float(1 / (scale * f.pixels)))
                looks[k].light.vectorFloat4Value = vector_float4(Float(half), Float(drawn.pulse ?? -1), Float(drawn.isWhole ? 0 : max(drawn.glint, 1 - drawn.open)),
                                                                 Float((f.time * 0.5).truncatingRemainder(dividingBy: 2 * .pi)))
            }
            // Its ends flash as they lay tile.
            if !drawn.isWhole, drawn.glint > 0.02 {
                for way in [-1.0, 1.0] {
                    let a = hub + way * drawn.halfAngle, at = f.view.screen(Vec2(R * cos(a), R * sin(a)))
                    guard f.shows(at) else { continue }
                    glows.glow(isHome ? .sky : .gold, at, 11, 0.5 * drawn.glint)
                    glows.glint(at, 13, drawn.glint * (0.7 + 0.3 * sin(f.time * 21 + way)))
                }
            }
            if !isHome, k < plates.count { isFolding = drawHub(k, ring, drawn, hub, f, glows) || isFolding }
        }
        if !isFolding, !fold.isHidden { fold.isHidden = true }
        if warming > 0 { warming -= 1 }
    }

    private func hideBand(_ k: Int) { if !looks[k].band.isHidden { looks[k].band.isHidden = true } }

    private func hide(_ k: Int) {
        if k < plates.count, !plates[k].isHidden { plates[k].isHidden = true }
        guard warming > 0 else { return hideBand(k) }
        // (all of its numbers are nothing, and so is what it paints)
        looks[k].band.isHidden = false
        looks[k].band.size = CGSize(width: 1, height: 1)
    }

    /// What of a ring never changes.
    private func paint(_ k: Int, _ planet: BodyID, length: Double, isHome: Bool) {
        looks[k].painted = planet
        // (an even number of them: there is a seam at the hub and one across from it)
        looks[k].tiles.floatValue = Float(2 * (length / Self.tile / 2).rounded())
        looks[k].lit.vectorFloat3Value = isHome ? Self.tide : Self.sun
        looks[k].cell.vectorFloat3Value = isHome ? Self.tideCells : Self.cells
    }

    /// The plate the planet sits in; and for as long as it is folding open, what is left of the builder. True: it is.
    private func drawHub(_ k: Int, _ ring: Ring, _ drawn: CyclerRingLight.Ring, _ hub: Double, _ f: CyclerFrame, _ glows: GlowPool) -> Bool {
        guard let planet = f.game.system.planet(ring.planet) else { return false }
        let place = planet.position(atStep: f.now), at = f.view.screen(place), plate = plates[k]
        guard f.shows(at, margin: 90) else {
            if !plate.isHidden { plate.isHidden = true }
            return false
        }
        let r = CyclerSlingers.radius(of: planet, scale: f.view.scale)
        plate.isHidden = false
        plate.position = CGPoint(at)
        plate.zRotation = hub + .pi
        let side = 2 * r * CyclerTextures.plateSpread * (0.3 + 0.7 * drawn.opened)
        plate.size = CGSize(width: side, height: side)
        plate.alpha = drawn.opened * (f.ending?.dim ?? 1)
        guard drawn.open < 1 else { return false }

        // It comes to the middle, then opens out along the track, thinner and thinner, until it is the panel.
        let to = min(1, drawn.open / 0.25), q = max(0, (drawn.open - 0.15) / 0.85), flat = q * q * (3 - 2 * q), left = 1 - drawn.open
        let size = 2 * CyclerBuilder.radius(scale: f.view.scale) * CyclerTextures.builderSpread
        fold.isHidden = false
        fold.position = CGPoint(f.view.screen(place + drawn.touch * ((1 - to) * (1 - to))))
        fold.zRotation = hub + .pi / 2
        fold.size = CGSize(width: size * (1 + 2.4 * flat), height: size * (1 - 0.86 * flat))
        fold.alpha = 1 - flat * flat
        glows.glow(.gold, at, (50 + 70 * drawn.opened) * max(0.7, f.view.scale), 0.5 * left)
        glows.glow(.white, at, r * (2 + 2.5 * drawn.opened), 0.6 * left * left)
        glows.glint(at, 60 * max(0.7, f.view.scale) * (0.5 + drawn.opened), 0.7 * left * left)
        return true
    }

    /// Places are world units, the hub along +x. What it gives is premultiplied; light with no alpha is added to what is under it.
    private static let source = """
    float cover(float d, float width, float pixel) {
        float w = max(width, pixel);
        return (1.0 - smoothstep(0.0, w, d)) * min(1.0, width / pixel);
    }
    void main() {
        float R = u_shape.x, angle = u_shape.z, pixel = max(u_shape.w, 1e-4), w = u_light.x;
        vec2 p = (v_tex_coord - vec2(0.5)) * 2.0 * u_shape.y;
        float d = length(p) - R, off = abs(d);
        vec4 color = vec4(0.0);
        if (angle > 0.0 && off < u_shape.y - R) {
            float a = atan(p.y, p.x), from = abs(a), left = (angle - from) * R;
            float isWhole = step(3.14159, angle);
            float there = max(isWhole, smoothstep(-pixel, pixel, left));
            float band = 1.0 - smoothstep(w - pixel, w + pixel, off);
            float across = clamp((d + w) / (2.0 * w), 0.0, 1.0);
            // Tiles, a dark seam between each two and one along the middle; no two quite alike.
            float turn = a / 6.2831853 * u_tiles, tile = floor(turn), near = min(turn - tile, 1.0 - turn + tile) * 6.2831853 * R / u_tiles;
            // (from so far that a tile is a few pixels, they would only shimmer)
            float fine = clamp(6.2831853 * R / u_tiles / pixel / 12.0 - 0.4, 0.15, 1.0);
            float seam = fine * max(cover(near, 0.55, pixel), 0.6 * cover(off, 0.35, pixel));
            float one = fract(sin(tile * 12.9898) * 43758.5453);
            float sunny = 1.0 - across;
            vec3 face = u_cell * (0.75 + 0.5 * one) * (0.6 + 0.9 * sunny) + u_lit * 0.5 * sunny * sunny;
            face = mix(face, vec3(0.012, 0.018, 0.045), 0.8 * seam);
            // The edge that faces the star; a facet that catches it now and then.
            face += u_lit * 0.85 * cover(d + w, max(0.8, 1.2 * pixel), pixel) * step(0.0, d + w);
            face += u_lit * 0.55 * pow(max(0.0, sin(u_light.w + one * 40.0)), 24.0) * sunny;
            // Its ends, as they lay tile; the light that runs from the seam to the hub.
            float edge = u_light.z * exp(-max(left, 0.0) / 5.0) * (1.0 - isWhole);
            float pulse = 0.0;
            if (u_light.y >= 0.0) {
                float at = 3.14159 * (1.0 - u_light.y), gap = from - at;
                pulse = exp(-gap * gap / 0.02) + 0.35 * smoothstep(0.0, 0.1, gap) * (1.0 - u_light.y);
            }
            face += vec3(1.0, 0.97, 0.9) * 0.9 * edge + mix(u_lit, vec3(1.0), 0.5) * pulse;
            float halo = exp(-max(off - w, 0.0) / 2.2) * (1.0 - smoothstep(0.6, 1.0, off / (u_shape.y - R)));
            float spill = halo * (0.05 + (d < 0.0 ? 0.07 : 0.0) + 0.5 * edge + 0.55 * pulse);
            color = vec4(min(face, vec3(1.0)) * band * 0.94 + u_lit * spill * (1.0 - band), band * 0.94) * there;
            // The end of the game: white-hot, in a wide light.
            float bloom = u_surge * exp(-max(off - w, 0.0) / (2.0 + 5.0 * u_surge)) * (1.0 - smoothstep(0.55, 1.0, off / (u_shape.y - R)));
            color.rgb = mix(color.rgb, vec3(color.a), 0.6 * u_surge * band) + (u_lit * 0.6 + vec3(0.35 * u_surge)) * bloom * there;
            color.a = max(color.a, 0.75 * bloom * there);
        }
        gl_FragColor = color * v_color_mix.a;
    }
    """
}

/// The builder in flight: as big as Tide, a dark body of many facets with panels
/// folded against it, turning very slowly. Only the side to the star is lit.
@MainActor
final class CyclerBuilder {
    let node = SKNode()
    private let body: SKSpriteNode, light: SKSpriteNode

    /// How big it is drawn, points: like Tide, never too small to find.
    static func radius(scale: Double) -> Double { max(7, Cycler.builderRadius * scale) }

    init(_ textures: CyclerTextures, z: Double) {
        body = SKSpriteNode(texture: textures.builder)
        light = SKSpriteNode(texture: textures.builderLight)
        light.blendMode = .add
        body.zPosition = z
        light.zPosition = z + 0.05
        node.addChild(body)
        node.addChild(light)
        node.isHidden = true
    }

    /// (tests)
    var isShowing: Bool { !node.isHidden }

    func draw(_ f: CyclerFrame, glows: GlowPool) {
        guard let probe = f.game.state.probes.first(where: \.isBuilder), let place = f.game.place(probe.id) else { return hide() }
        let at = f.view.screen(place), r = Self.radius(scale: f.view.scale), lit = f.spot.light(on: probe.id)
        guard f.shows(at, margin: 2 * r) else { return hide() }
        node.isHidden = false
        node.position = CGPoint(at)
        node.alpha = lit
        let side = 2 * r * CyclerTextures.builderSpread, star = atan2(-place.y, -place.x)
        body.size = CGSize(width: side, height: side)
        body.zRotation = (f.time * 0.11).truncatingRemainder(dividingBy: 2 * .pi)
        light.size = body.size
        light.zRotation = star
        glows.glow(.gold, at, r * 2.3, 0.26 * lit)
        glows.glow(.white, at + Vec2(cos(star), sin(star)) * (r * 0.9), r * 0.7, 0.3 * lit)
    }

    private func hide() { if !node.isHidden { node.isHidden = true } }
}
