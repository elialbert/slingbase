import Foundation
import SlingCore
import SpriteKit

/// Draws the live impulse preview: the predicted path as evenly spaced dots
/// (clearly unlike the solid past trails), fading with time ahead; quiet ring
/// markers where the path makes a close approach or hits something; and a
/// thin tether from the ship along the drag.
///
/// Every node is created once; a frame only moves, fades and hides existing
/// sprites. Dots are spaced in screen points, and segments entirely off
/// screen are skipped arithmetically, so the per-frame work is bounded by the
/// sample count plus the dot pool, whatever the zoom.
@MainActor
final class PredictionRenderer {
    enum Look {
        /// Path tint: a pale warm white, distinct from the cyan ship trails.
        static let pathColor = SKColor(red: 1.0, green: 0.93, blue: 0.80, alpha: 1)
        /// Dots: spacing and sprite size in points; opacity at the ship.
        static let dotSpacing = 7.0
        static let dotSize = 4.5
        static let peakAlpha = 0.9
        /// Opacity falls as (1 − t)^fadeExponent over the horizon (t = 0…1).
        static let fadeExponent = 1.4
        /// Most dots drawn (the rest of a very long on-screen path is left off).
        static let maxDots = 900
        /// Encounter rings: radius in points; collision rings are a muted red.
        static let approachRadius = 4.0
        static let collisionRadius = 6.5
        static let collisionColor = SKColor(red: 0.98, green: 0.45, blue: 0.40, alpha: 1)
        static let maxApproachMarkers = 12
        /// Tether along the drag: width and opacity.
        static let tetherWidth = 1.0
        static let tetherAlpha = 0.45
        /// Points beyond the view's edge where dots still count as on screen.
        static let cullMargin = 12.0
    }

    let node = SKNode()
    private var dots: [SKSpriteNode] = []
    private var approachMarkers: [SKShapeNode] = []
    private let collisionMarker: SKShapeNode
    private let tether: SKSpriteNode
    private let tetherEnd: SKSpriteNode

    /// Dots placed in the last `update` (for tests and the debug overlay).
    private(set) var visibleDotCount = 0
    /// Screen position of each placed dot, oldest first (tests).
    private(set) var dotPositions: [Vec2] = []

    init() {
        let dotTexture = Textures.dot()
        dots.reserveCapacity(Look.maxDots)
        for _ in 0..<Look.maxDots {
            let s = SKSpriteNode(texture: dotTexture)
            s.size = CGSize(width: Look.dotSize, height: Look.dotSize)
            s.color = Look.pathColor
            s.colorBlendFactor = 1
            s.blendMode = .add
            s.isHidden = true
            dots.append(s)
            node.addChild(s)
        }
        dotPositions.reserveCapacity(Look.maxDots)

        func ring(_ radius: Double, _ color: SKColor) -> SKShapeNode {
            let r = CGFloat(radius)
            let n = SKShapeNode(circleOfRadius: r)
            n.strokeColor = color
            n.fillColor = .clear
            n.lineWidth = 1
            n.isAntialiased = true
            n.isHidden = true
            n.zPosition = 1
            return n
        }
        for _ in 0..<Look.maxApproachMarkers {
            let m = ring(Look.approachRadius, Look.pathColor)
            approachMarkers.append(m)
            node.addChild(m)
        }
        collisionMarker = ring(Look.collisionRadius, Look.collisionColor)
        node.addChild(collisionMarker)

        tether = SKSpriteNode(texture: Textures.trailSegment())
        tether.color = .white
        tether.colorBlendFactor = 1
        tether.blendMode = .add
        tether.isHidden = true
        tetherEnd = SKSpriteNode(texture: dotTexture)
        tetherEnd.size = CGSize(width: 7, height: 7)
        tetherEnd.blendMode = .add
        tetherEnd.isHidden = true
        node.addChild(tether)
        node.addChild(tetherEnd)
    }

    /// Hides everything.
    func hide() {
        update(path: nil, tether: nil, camera: Camera(scale: 1), viewSize: .zero)
    }

    /// What to draw for the path.
    struct Path {
        let result: PreviewResult
        /// The step the ship is drawn at (samples before it are behind the ship).
        let currentStep: Int
        /// The ship's display position, in world units: the path starts here.
        let head: Vec2
        /// Overall opacity (1 while dragging; fades after release).
        var opacity = 1.0
    }

    /// Lays out the preview for this frame. `tether` is the ship's screen
    /// position and the drag offset (points), or nil for none.
    func update(path: Path?, tether t: (from: Vec2, offset: Vec2, strength: Double)?,
                camera: Camera, viewSize: CGSize) {
        var used = 0
        var markersUsed = 0
        var collisionShown = false
        dotPositions.removeAll(keepingCapacity: true)

        if let path, path.opacity > 0.004 {
            let r = path.result
            let halfW = Double(viewSize.width) / 2 + Look.cullMargin
            let halfH = Double(viewSize.height) / 2 + Look.cullMargin
            let horizon = Double(max(1, r.horizonEnd - r.startStep))
            let base = Double(path.currentStep)

            // First sample strictly ahead of the drawn ship.
            var k = 0
            while k < r.steps.count, r.steps[k] <= path.currentStep { k += 1 }

            var a = camera.worldToScreen(path.head)
            var aStep = base
            var untilDot = Look.dotSpacing * 0.5
            while k < r.steps.count, used < dots.count {
                let b = camera.worldToScreen(r.positions[k])
                let bStep = Double(r.steps[k])
                let d = b - a
                let len = d.length
                let offscreen = max(a.x, b.x) < -halfW || min(a.x, b.x) > halfW
                    || max(a.y, b.y) < -halfH || min(a.y, b.y) > halfH
                if !len.isFinite {
                    break
                } else if offscreen || len == 0 {
                    // Keep the dot rhythm without visiting every dot.
                    if len > untilDot {
                        untilDot = Look.dotSpacing - (len - untilDot).truncatingRemainder(dividingBy: Look.dotSpacing)
                    } else {
                        untilDot -= len
                    }
                } else {
                    var at = untilDot
                    while at <= len, used < dots.count {
                        let f = at / len
                        let p = a + d * f
                        let ahead = (aStep + (bStep - aStep) * f - base) / horizon
                        let alpha = Look.peakAlpha * path.opacity * Foundation.pow(max(0, 1 - ahead), Look.fadeExponent)
                        if alpha >= 0.01, abs(p.x) <= halfW, abs(p.y) <= halfH {
                            let s = dots[used]
                            used += 1
                            s.isHidden = false
                            s.position = CGPoint(x: p.x, y: p.y)
                            s.alpha = CGFloat(alpha)
                            dotPositions.append(p)
                        }
                        at += Look.dotSpacing
                    }
                    untilDot = at - len
                }
                a = b
                aStep = bStep
                k += 1
            }

            for m in r.markers where m.step > path.currentStep {
                let p = camera.worldToScreen(m.position)
                let ahead = (Double(m.step) - base) / horizon
                let alpha = CGFloat(path.opacity * max(0.35, 1 - ahead))
                switch m.kind {
                case .collision:
                    collisionMarker.isHidden = false
                    collisionMarker.position = CGPoint(x: p.x, y: p.y)
                    collisionMarker.alpha = alpha
                    collisionShown = true
                case .closestApproach:
                    guard markersUsed < approachMarkers.count else { continue }
                    let ring = approachMarkers[markersUsed]
                    markersUsed += 1
                    ring.isHidden = false
                    ring.position = CGPoint(x: p.x, y: p.y)
                    ring.alpha = alpha * 0.7
                }
            }
        }

        visibleDotCount = used
        for i in used..<dots.count where !dots[i].isHidden { dots[i].isHidden = true }
        for i in markersUsed..<approachMarkers.count where !approachMarkers[i].isHidden {
            approachMarkers[i].isHidden = true
        }
        if !collisionShown { collisionMarker.isHidden = true }

        if let t, t.offset.length > 0.5 {
            let end = t.from + t.offset
            let len = t.offset.length
            tether.isHidden = false
            tether.position = CGPoint(x: (t.from.x + end.x) / 2, y: (t.from.y + end.y) / 2)
            tether.size = CGSize(width: len, height: Look.tetherWidth * 2.5)
            tether.zRotation = CGFloat(atan2(t.offset.y, t.offset.x))
            let alpha = Look.tetherAlpha * (0.35 + 0.65 * t.strength)
            tether.alpha = CGFloat(alpha)
            tetherEnd.isHidden = false
            tetherEnd.position = CGPoint(x: end.x, y: end.y)
            tetherEnd.alpha = CGFloat(min(1, alpha * 1.6))
        } else {
            tether.isHidden = true
            tetherEnd.isHidden = true
        }
    }
}
