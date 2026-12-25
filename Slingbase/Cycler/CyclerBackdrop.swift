import CyclerCore
import SlingCore
import SpriteKit

/// How the world lies on the screen this frame: the camera, and the frame of
/// reference it is in (`FrameCamera`). A point passed at some step is drawn
/// relative to where the frame's planet is at that step, so in Tide's frame a
/// path is the shape Tide sees; a probe's own frame just rides along with it.
struct CyclerProjection {
    private struct Part: Equatable {
        let weight: Double
        let place: Vec2
        /// Its place is a function of the step.
        let planet: CyclerSystem.Planet?
    }

    private(set) var camera = Camera(scale: 1)
    /// The middle of the frame now, world units.
    private(set) var origin = Vec2.zero
    /// The ending (0030) draws everything in: where things are drawn, as a part of how far from the star they are.
    var pull = 1.0
    /// The frame moves: a path's shape in it is new every frame.
    private(set) var isMoving = false
    /// (Don't keep a projection from one frame to the next: with this shared,
    /// `update` would have to allocate it anew. Keep its `look`.)
    private var parts: [Part] = []

    /// What decides how a path is drawn, but for the parts of a moving frame.
    struct Look: Equatable {
        fileprivate var camera = Camera(scale: 1)
        fileprivate var origin = Vec2.zero
        fileprivate var isMoving = false
    }
    var look: Look { Look(camera: camera, origin: origin, isMoving: isMoving) }

    var scale: Double { camera.scale }
    /// The world point in the middle of the screen.
    var middle: Vec2 { origin + camera.center }

    mutating func update(_ frame: FrameCamera, in system: CyclerSystem, place: (BodyID) -> Vec2?) {
        camera = frame.camera
        parts.removeAll(keepingCapacity: true)
        origin = .zero
        isMoving = false
        for share in frame.mix {
            guard let at = place(share.body) else { continue }
            let planet = system.planet(share.body)
            parts.append(Part(weight: share.weight, place: at, planet: planet))
            origin = origin + at * share.weight
            if planet != nil { isMoving = true }
        }
    }

    /// Where something that is at `p` now is on screen.
    func screen(_ p: Vec2) -> Vec2 { camera.worldToScreen(p * pull - origin) }

    /// Where a path that passes `p` at `step` is drawn.
    func screen(_ p: Vec2, atStep step: Double) -> Vec2 { camera.worldToScreen(inFrame(p, atStep: step)) }

    /// The same in the frame's own coordinates, the camera's.
    func inFrame(_ p: Vec2, atStep step: Double) -> Vec2 {
        let p = p * pull
        guard isMoving else { return p - origin }
        var o = Vec2.zero
        for part in parts { o = o + (part.planet?.position(atStep: step) ?? part.place) * part.weight }
        return p - o
    }

    /// Everything drawn when it looked like `old` would be drawn the same now.
    func looksLike(_ old: Look) -> Bool { !isMoving && look == old }

    #if DEBUG
    /// Tests: where its storage is, to see that it stays there.
    var storageForTesting: UnsafeRawPointer? { parts.withUnsafeBytes { $0.baseAddress } }
    #endif
}

/// What everything that draws is handed each frame.
@MainActor
struct CyclerFrame {
    let game: CyclerGame
    let view: CyclerProjection
    /// Points.
    let size: CGSize
    /// The moment drawn, in steps, between the last two.
    let now: Double
    /// Real seconds played: what turns, breathes and twinkles goes by this.
    let time: Double
    /// The probe in hand stands in the light.
    let spot: CyclerSpot
    let flashes: CyclerFlashes
    /// What Tide is taking in, as its light shows it.
    let flow: CyclerFlowLight
    /// The rings as they look: how far each is laid, open and lit.
    let rings: CyclerRingLight
    /// And the light of those that are closed.
    let frenzy: CyclerFrenzy
    /// A seed in hand or about to be flung.
    let build: CyclerBuild?
    /// Of the screen, in a point.
    let pixels: Double
    /// The game is ending (0030).
    var ending: CyclerEnding?

    /// How lit up ring `k` is by the ending, from the inside out, 0...1.
    func surge(_ k: Int) -> Double {
        guard let ending else { return 0 }
        let all = game.state.rings, radius = all[k].track.radius
        return ending.surge(rank: all.count { $0.track.radius < radius }, of: all.count)
    }

    /// Is it on screen, or within `margin` points of it?
    func shows(_ p: Vec2, margin: Double = 20) -> Bool {
        abs(p.x) < size.width / 2 + margin && abs(p.y) < size.height / 2 + margin
    }
}

/// Sky, star, dust and the planets' tracks: all there before anything moves.
@MainActor
final class CyclerBackdrop {
    let node = SKNode()

    private let sky = SKSpriteNode(texture: CyclerTextures.sky())
    private let nebula = SKSpriteNode(texture: CyclerTextures.nebula())
    /// Two layers of repeating stars, and how much of the camera's movement each follows.
    private var stars: [(drift: Double, node: SKNode)] = []
    private static let tile = 512.0
    private let starTextures = [CyclerTextures.stars(seed: 11, count: 130, biggest: 0.7, side: tile),
                                CyclerTextures.stars(seed: 29, count: 45, biggest: 1.2, side: tile)]
    private var belts: [(sprite: SKSpriteNode, reach: Double, rate: Double)] = []
    private let tracks: [CircleNode]
    private let core = SKSpriteNode(texture: CyclerTextures.starCore())
    private let rays: [SKSpriteNode]
    /// Over the core: white-hot, as the frenzy (0034) has it.
    private let heart = SKSpriteNode(texture: CyclerTextures.heart())
    /// The star's corona, world units.
    private static let corona = 92.0

    init(_ system: CyclerSystem) {
        tracks = system.planets.map { p in
            CircleNode(.rgb(Double(p.color.x), Double(p.color.y), Double(p.color.z)), width: 1, z: 4)
        }
        let ray = CyclerTextures.rays()
        rays = (0..<2).map { _ in SKSpriteNode(texture: ray) }
        sky.zPosition = 0
        nebula.zPosition = 1
        nebula.alpha = 0.36
        node.addChild(sky)
        node.addChild(nebula)
        for drift in [0.05, 0.12] {
            let layer = SKNode()
            layer.zPosition = 2
            node.addChild(layer)
            stars.append((drift, layer))
        }
        for (k, belt) in system.belts.enumerated() {
            // The colour of its ore, warmer nearer the star.
            let tint = belt.grade >= 5 ? (190.0, 150.0, 255.0) : belt.grade >= 3 ? (110, 220, 255) : belt.outer < system.home.orbitRadius ? (255, 186, 120) : (255, 205, 128)
            let dust = CyclerTextures.dust(seed: [3, 5, 8][k % 3], inner: belt.inner, outer: belt.outer, tint)
            let sprite = SKSpriteNode(texture: dust.texture)
            sprite.blendMode = .add
            sprite.alpha = 0.9
            sprite.zPosition = 3
            node.addChild(sprite)
            belts.append((sprite, dust.reach, system.orbitRate(radius: (belt.inner + belt.outer) / 2)))
        }
        tracks.forEach { node.addChild($0.node) }
        for ray in rays {
            ray.blendMode = .add
            ray.alpha = 0.6
            ray.zPosition = 5
            node.addChild(ray)
        }
        core.zPosition = 5.5
        node.addChild(core)
        heart.blendMode = .add
        heart.zPosition = 5.51
        node.addChild(heart)
    }

    func layout(_ size: CGSize) {
        sky.size = size
        let side = max(size.width, size.height) * 1.3
        nebula.size = CGSize(width: side, height: side)
        let columns = Int((size.width / Self.tile).rounded(.up)) + 1, rows = Int((size.height / Self.tile).rounded(.up)) + 1
        for (k, layer) in stars.enumerated() {
            layer.node.removeAllChildren()
            for x in 0..<columns {
                for y in 0..<rows {
                    let sprite = SKSpriteNode(texture: starTextures[k])
                    sprite.size = CGSize(width: Self.tile, height: Self.tile)
                    sprite.anchorPoint = .zero
                    sprite.position = CGPoint(x: (Double(x) - 1) * Self.tile - size.width / 2, y: (Double(y) - 1) * Self.tile - size.height / 2)
                    layer.node.addChild(sprite)
                }
            }
        }
    }

    func draw(_ f: CyclerFrame, glows: GlowPool) {
        let moved = f.view.middle * -f.view.scale
        // One picture, a little bigger than the screen, sliding a touch as the view does.
        let side = nebula.size.width
        func slide(_ a: Double) -> Double { max(-0.1, min(0.1, a * 0.03 / side)) * side }
        nebula.alpha = 0.36 + 0.4 * f.frenzy.level * (f.ending?.light ?? 1)
        nebula.position = CGPoint(x: slide(moved.x), y: slide(moved.y))
        for layer in stars {
            func wrap(_ a: Double) -> Double { a - (a / Self.tile).rounded(.down) * Self.tile }
            layer.node.position = CGPoint(x: wrap(moved.x * layer.drift), y: wrap(moved.y * layer.drift))
        }

        let middle = f.view.screen(.zero), at = CGPoint(middle), scale = f.view.scale
        let dim = f.ending?.dim ?? 1, swell = (f.ending?.swell ?? 1) * f.frenzy.star, isOut = f.ending?.isStarOut ?? false
        for belt in belts {
            belt.sprite.alpha = 0.9 * dim
            belt.sprite.position = at
            belt.sprite.size = CGSize(width: 2 * belt.reach * scale, height: 2 * belt.reach * scale)
            belt.sprite.zRotation = (belt.rate * f.now * Cycler.engine.dt).truncatingRemainder(dividingBy: 2 * .pi)
        }
        for (track, planet) in zip(tracks, f.game.system.planets) { track.show(middle, radius: planet.orbitRadius * scale * (f.ending?.pull ?? 1), alpha: 0.13 * dim) }

        // A white-hot core in a corona that breathes, with long faint rays turning slowly through each other.
        let r = max(5, f.game.system.starRadius * scale) * swell, wide = Self.corona * scale * swell
        let breath = 1 + 0.03 * sin(f.time * 0.9) + 0.02 * sin(f.time * 2.3)
        if !isOut {
            glows.glow(.amber, middle, wide * 1.25 * breath, 0.5)
            glows.glow(.gold, middle, r * 4.2 * (2 - breath), 0.75)
            if swell > 1 { glows.glow(.white, middle, r * 3, min(1, (swell - 1) / 2)) }
        }
        core.isHidden = isOut
        for (k, ray) in rays.enumerated() {
            let way = k == 0 ? -1.0 : 1.0
            ray.isHidden = isOut
            ray.position = at
            ray.size = CGSize(width: 2 * wide, height: 2 * wide)
            ray.zRotation = way * (f.time * 0.025 + 1)
        }
        heart.isHidden = isOut || f.frenzy.level <= 0
        heart.alpha = min(1, f.frenzy.level + 0.5 * f.frenzy.kick)
        heart.position = at
        heart.size = CGSize(width: 5 * r, height: 5 * r)
        core.position = at
        core.size = CGSize(width: 2 * r * 64 / 62, height: 2 * r * 64 / 62)
    }
}
