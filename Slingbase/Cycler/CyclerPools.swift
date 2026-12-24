import SlingCore
import SpriteKit

extension CGPoint {
    init(_ v: Vec2) { self.init(x: v.x, y: v.y) }
}

/// A fixed set of sprites, handed out afresh each frame: the way to draw
/// "however many there are now" with nothing allocated. More than there are
/// sprites for, and the last ones aren't drawn.
///
/// `begin`, then stamp, then `end`. A pool left alone keeps its picture.
@MainActor
class SpritePool {
    let node = SKNode()
    fileprivate let sprites: [SKSpriteNode]
    fileprivate var used = 0
    private var shown = 0

    init(_ capacity: Int, texture: SKTexture, blend: SKBlendMode, z: Double) {
        sprites = (0..<capacity).map { _ in
            let s = SKSpriteNode(texture: texture)
            s.blendMode = blend
            s.isHidden = true
            return s
        }
        sprites.forEach(node.addChild)
        node.zPosition = z
    }

    func begin() { used = 0 }

    func end() {
        if used < shown { for k in used..<shown { sprites[k].isHidden = true } }
        shown = used
    }

    func clear() {
        begin()
        end()
    }

    /// How many are showing.
    var count: Int { shown }

    fileprivate func next() -> SKSpriteNode? {
        guard used < sprites.count else { return nil }
        let s = sprites[used]
        if used >= shown { s.isHidden = false }
        used += 1
        return s
    }
}

/// Soft lights, added to what is under them.
final class GlowPool: SpritePool {
    private let textures: CyclerTextures
    private var kinds: [Int]

    init(_ capacity: Int, _ textures: CyclerTextures, z: Double) {
        self.textures = textures
        kinds = Array(repeating: 0, count: capacity)
        super.init(capacity, texture: textures.glows[0], blend: .add, z: z)
    }

    /// A light of `radius` points.
    func glow(_ glow: Glow, _ at: Vec2, _ radius: Double, _ alpha: Double) { stamp(glow.rawValue, at, radius, alpha) }
    /// A four-point glint.
    func glint(_ at: Vec2, _ radius: Double, _ alpha: Double) { stamp(Glow.allCases.count, at, radius, alpha) }

    private func stamp(_ kind: Int, _ at: Vec2, _ radius: Double, _ alpha: Double) {
        guard alpha > 0.004, radius > 0 else { return }
        let k = used
        guard let s = next() else { return }
        if kinds[k] != kind {
            kinds[k] = kind
            s.texture = textures.glows[kind]
        }
        s.position = CGPoint(at)
        s.size = CGSize(width: 2 * radius, height: 2 * radius)
        s.alpha = min(1, alpha)
    }
}

/// Straight pieces of line. Colours are made once by whoever draws: a new one
/// each frame would be an allocation.
final class LinePool: SpritePool {
    private let spread: Double, overlap: Double
    private var colors: [SKColor]

    /// `skirt`: with a faint glow either side; else plain.
    init(_ capacity: Int, _ textures: CyclerTextures, skirt: Bool = true, z: Double) {
        spread = skirt ? CyclerTextures.ribbonSpread : CyclerTextures.solidSpread
        overlap = skirt ? CyclerTextures.ribbonFade : 0
        colors = Array(repeating: .white, count: capacity)
        super.init(capacity, texture: skirt ? textures.ribbon : textures.solid, blend: skirt ? .add : .alpha, z: z)
        for s in sprites {
            s.color = .white
            s.colorBlendFactor = 1
            if skirt { s.centerRect = CyclerTextures.ribbonMiddle }
        }
    }

    func line(_ a: Vec2, _ b: Vec2, _ width: Double, _ color: SKColor, _ alpha: Double) {
        let k = used
        guard let s = next() else { return }
        put(s, k, a, b, width, color, alpha)
    }

    /// Moves the first line and leaves the rest as they were.
    func moveFirst(_ a: Vec2, _ b: Vec2, _ width: Double, _ color: SKColor, _ alpha: Double) {
        guard count > 0 else { return }
        put(sprites[0], 0, a, b, width, color, alpha)
    }

    private func put(_ s: SKSpriteNode, _ k: Int, _ a: Vec2, _ b: Vec2, _ width: Double, _ color: SKColor, _ alpha: Double) {
        let d = b - a
        s.position = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        // (the ends fade into the next piece's: see `ribbonFade`)
        s.size = CGSize(width: d.length + overlap, height: width * spread)
        s.zRotation = atan2(d.y, d.x)
        s.alpha = min(1, max(0, alpha))
        if colors[k] !== color {
            colors[k] = color
            s.color = color
        }
    }
}

/// Things with edges: darts, beads, arrowheads.
final class MarkPool: SpritePool {
    private let textures: CyclerTextures
    private var marks: [CyclerTextures.Mark?]

    init(_ capacity: Int, _ textures: CyclerTextures, z: Double) {
        self.textures = textures
        marks = Array(repeating: nil, count: capacity)
        super.init(capacity, texture: textures.marks[0], blend: .alpha, z: z)
        for s in sprites { s.colorBlendFactor = 1 }
    }

    /// `size`: 1 as painted.
    func mark(_ mark: CyclerTextures.Mark, _ at: Vec2, angle: Double = 0, size: Double = 1, color: SKColor = .white, _ alpha: Double) {
        let k = used
        guard let s = next() else { return }
        if marks[k] != mark {
            marks[k] = mark
            s.texture = textures.marks[mark.rawValue]
        }
        s.color = color
        s.position = CGPoint(at)
        s.zRotation = angle
        s.size = CGSize(width: size * CyclerTextures.markSize, height: size * CyclerTextures.markSize)
        s.alpha = min(1, max(0, alpha))
    }
}

/// Rings of light, any size, at about the line width asked for.
final class RingPool: SpritePool {
    private let textures: CyclerTextures
    private var kinds: [Int]

    init(_ capacity: Int, _ textures: CyclerTextures, z: Double) {
        self.textures = textures
        kinds = Array(repeating: 0, count: capacity)
        super.init(capacity, texture: textures.rings[0].texture, blend: .add, z: z)
        for s in sprites { s.colorBlendFactor = 1 }
    }

    func ring(_ at: Vec2, _ radius: Double, width: Double, _ color: SKColor, _ alpha: Double) {
        guard radius > 0.5, alpha > 0.004 else { return }
        let k = used
        guard let s = next() else { return }
        // (each is √2 finer than the one before)
        let last = textures.rings.count - 1
        let kind = Int(showing: 2 * log2(textures.rings[0].thickness * radius / width), in: 0...last)
        if kinds[k] != kind {
            kinds[k] = kind
            s.texture = textures.rings[kind].texture
        }
        let side = 2 * radius * textures.rings[kind].spread
        s.color = color
        s.position = CGPoint(at)
        s.size = CGSize(width: side, height: side)
        s.alpha = min(1, alpha)
    }
}

/// A circle, or part of one, drawn crisply at any zoom. For the few that are
/// always there: its path is remade only when its size or part changes.
@MainActor
final class CircleNode {
    enum Shape: Equatable {
        case whole
        /// This much of it, 0...1, clockwise from the top.
        case part(Double)
        /// Evenly spaced arcs of `arc` radians.
        case arcs(count: Int, arc: Double)
        /// Dashes of these lengths, points: on, off, and maybe another on and off.
        case dashes(Double, Double, Double = 0, Double = 0)
    }

    let node = SKShapeNode()
    private var radius = -1.0
    private var shape = Shape.whole
    private var tinted: SKColor?

    init(_ color: SKColor, width: Double, z: Double) {
        node.strokeColor = color
        node.fillColor = .clear
        node.lineWidth = width
        node.lineCap = .round
        node.isAntialiased = true
        node.blendMode = .add
        node.zPosition = z
        node.isHidden = true
    }

    func show(_ at: Vec2, radius r: Double, _ shape: Shape = .whole, alpha: Double = 1, turn: Double = 0) {
        guard r.isFinite, r > 0 else { return hide() }
        node.isHidden = false
        node.position = CGPoint(at)
        node.alpha = min(1, max(0, alpha))
        node.zRotation = turn
        if abs(r - radius) > 0.2 || !Self.same(shape, self.shape) {
            radius = r
            self.shape = shape
            node.path = Self.path(r, shape)
        }
    }

    func hide() { if !node.isHidden { node.isHidden = true } }

    /// Its colour from now on (one that is kept, not made for this).
    func tint(_ color: SKColor) {
        guard color !== tinted else { return }
        tinted = color
        node.strokeColor = color
    }

    /// (a part is redrawn when it has changed by enough to see)
    private static func same(_ a: Shape, _ b: Shape) -> Bool {
        if case let .part(x) = a, case let .part(y) = b { return abs(x - y) < 0.004 }
        return a == b
    }

    private static func path(_ r: Double, _ shape: Shape) -> CGPath {
        let path = CGMutablePath()
        switch shape {
        case .whole:
            path.addEllipse(in: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r))
        case let .part(k):
            path.addArc(center: .zero, radius: r, startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi * min(1, k), clockwise: true)
        case let .arcs(count, arc):
            for q in 0..<count {
                let a = Double(q) * 2 * .pi / Double(count)
                path.move(to: CGPoint(x: r * cos(a), y: r * sin(a)))
                path.addArc(center: .zero, radius: r, startAngle: a, endAngle: a + arc, clockwise: false)
            }
        case let .dashes(on, off, on2, off2):
            path.addEllipse(in: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r))
            // A whole number of them, so there is no seam.
            // (And no more than anyone could tell from a line: a circle that big is nearly all off screen.)
            let all = on + off + on2 + off2
            guard 2 * .pi * r / all < 20_000 else { return path }
            let fit = 2 * .pi * r / (all * max(1, (2 * .pi * r / all).rounded()))
            return path.copy(dashingWithPhase: 0, lengths: (on2 > 0 ? [on, off, on2, off2] : [on, off]).map { $0 * fit })
        }
        return path
    }
}
