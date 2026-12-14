import SlingCore
import SpriteKit

/// Draws one body's past trail as a chain of thin additive sprites, one per
/// segment between consecutive samples, plus a head segment to the body's
/// current (interpolated) position. The sprite pool is created once; each
/// frame only moves, stretches and fades existing sprites (no allocation).
///
/// Past trails are solid and luminous, fading towards the oldest sample;
/// predicted paths (0004) should be drawn differently (dashed / thinner).
@MainActor
final class TrailRenderer {
    let node = SKNode()
    private var segments: [SKSpriteNode] = []

    /// Opacity of the newest segment.
    var peakAlpha: Double
    /// Visible line width in points (screen space, independent of zoom).
    var width: Double

    init(capacity: Int, color: SKColor, texture: SKTexture, peakAlpha: Double, width: Double) {
        self.peakAlpha = peakAlpha
        self.width = width
        for _ in 0..<capacity {
            let s = SKSpriteNode(texture: texture)
            s.color = color
            s.colorBlendFactor = 1
            s.blendMode = .add
            s.isHidden = true
            segments.append(s)
            node.addChild(s)
        }
    }

    /// Lays the trail out in screen space. `point(i)` maps sample `i`
    /// (oldest first) to the screen; `head` is the body's display position.
    func update(sampleCount: Int, point: (Int) -> Vec2, head: Vec2, emphasis: Double = 1) {
        let n = min(sampleCount, segments.count) // segments used: n - 1 between samples, + 1 head
        // The texture's gaussian is ~2.5× wider than its visible core.
        let height = CGFloat(width * 2.5)
        var used = 0
        if n > 0 {
            let first = sampleCount - n
            var a = point(first)
            for i in 0..<n {
                let b = i + 1 < n ? point(first + i + 1) : head
                let s = segments[used]
                used += 1
                let d = b - a
                let len = d.length
                // Fade: newest bright, oldest gone. Quadratic for a soft tail.
                let t = Double(i + 1) / Double(n)
                let alpha = peakAlpha * emphasis * t * t
                if len < 0.05 || alpha < 0.004 {
                    s.isHidden = true
                } else {
                    s.isHidden = false
                    s.position = CGPoint(x: (a.x + b.x) * 0.5, y: (a.y + b.y) * 0.5)
                    s.size = CGSize(width: len, height: height)
                    s.zRotation = CGFloat(atan2(d.y, d.x))
                    s.alpha = CGFloat(min(alpha, 1))
                }
                a = b
            }
        }
        for i in used..<segments.count where !segments[i].isHidden { segments[i].isHidden = true }
    }
}
