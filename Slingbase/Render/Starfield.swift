import SlingCore
import SpriteKit

/// A subtle background starfield in three depth layers. Layers drift a small
/// fraction of the camera's pan (deeper = slower) and scale a little with
/// zoom, wrapping around so the field never runs out. Decorative only: the
/// pseudo-random layout is seeded, so it looks the same on every launch.
@MainActor
final class Starfield {
    let node = SKNode()

    private struct Layer {
        /// Fraction of the camera's screen-space pan this layer follows.
        let depth: Double
        /// How strongly the layer scales with zoom (exponent on the zoom ratio).
        let zoomResponse: Double
        var offset = Vec2.zero
        var stars: [(sprite: SKSpriteNode, base: Vec2)] = []
    }

    private enum Look {
        static let counts = [120, 60, 26]
        static let depths = [0.015, 0.04, 0.09]
        static let zoomResponses = [0.02, 0.05, 0.09]
        static let sizes: [ClosedRange<Double>] = [0.8...1.3, 1.0...1.8, 1.4...2.4]
        static let alphas: [ClosedRange<Double>] = [0.12...0.35, 0.2...0.5, 0.35...0.7]
        /// The wrapping box is the view plus this margin on each side, so
        /// stars scaled by zoom never leave an empty edge.
        static let marginFraction = 0.25
    }

    private var layers: [Layer] = []
    private var box = (w: 1.0, h: 1.0)
    private let texture = Textures.dot()
    private var lastCamera: Camera?

    init() {
        for i in Look.depths.indices {
            layers.append(Layer(depth: Look.depths[i], zoomResponse: Look.zoomResponses[i]))
        }
    }

    /// Lays the stars out for a view of `size` points.
    func layout(viewSize: CGSize) {
        node.removeAllChildren()
        box = (Double(viewSize.width) * (1 + 2 * Look.marginFraction),
               Double(viewSize.height) * (1 + 2 * Look.marginFraction))
        var rng = SplitMix64(seed: 0x5EED_0F_57A25)
        for li in layers.indices {
            layers[li].stars = []
            layers[li].offset = .zero
            for _ in 0..<Look.counts[li] {
                let sprite = SKSpriteNode(texture: texture)
                let s = rng.next(in: Look.sizes[li])
                sprite.size = CGSize(width: s * 2, height: s * 2)
                sprite.alpha = rng.next(in: Look.alphas[li])
                // A hint of colour: most stars white, some warm, some cool.
                let tint = rng.next(in: 0...1)
                sprite.color = tint < 0.2 ? SKColor(red: 1, green: 0.85, blue: 0.7, alpha: 1)
                    : tint > 0.85 ? SKColor(red: 0.75, green: 0.85, blue: 1, alpha: 1) : .white
                sprite.colorBlendFactor = 1
                sprite.blendMode = .add
                sprite.zPosition = CGFloat(li) * 0.01
                node.addChild(sprite)
                layers[li].stars.append((sprite, Vec2(rng.next(in: 0...box.w), rng.next(in: 0...box.h))))
            }
        }
        lastCamera = nil
    }

    /// Repositions the stars for `camera`. Cheap when the camera hasn't moved.
    func update(camera: Camera, referenceScale: Double) {
        if let last = lastCamera {
            if last == camera { return }
            // How far the world moved on screen at the screen centre.
            let pan = (last.center - camera.center) * camera.scale
            for li in layers.indices {
                var o = layers[li].offset + pan * layers[li].depth
                o.x = o.x.truncatingRemainder(dividingBy: box.w)
                o.y = o.y.truncatingRemainder(dividingBy: box.h)
                layers[li].offset = o
            }
        }
        lastCamera = camera
        let ratio = camera.scale / referenceScale
        for layer in layers {
            let z = min(max(pow(ratio, layer.zoomResponse), 0.8), 1.25)
            for star in layer.stars {
                var x = (star.base.x + layer.offset.x).truncatingRemainder(dividingBy: box.w)
                var y = (star.base.y + layer.offset.y).truncatingRemainder(dividingBy: box.h)
                if x < 0 { x += box.w }
                if y < 0 { y += box.h }
                star.sprite.position = CGPoint(x: (x - box.w / 2) * z, y: (y - box.h / 2) * z)
            }
        }
    }
}

/// A tiny seeded generator for decorative layout (never used by the sim).
struct SplitMix64 {
    private var state: UInt64
    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func next(in range: ClosedRange<Double>) -> Double {
        let unit = Double(next() >> 11) / Double(1 << 53)
        return range.lowerBound + (range.upperBound - range.lowerBound) * unit
    }
}
