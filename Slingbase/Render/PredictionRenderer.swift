import Foundation
import SlingCore
import SpriteKit

/// Draws the live impulse preview: the predicted path as evenly spaced dots
/// (clearly unlike the solid past trails), fading with time ahead; quiet ring
/// markers where the path makes a close approach or hits something; and a
/// thin tether from the ship along the drag. Stretches where the ship is
/// thrusting (a finite burn, 0013) are drawn as brighter, warmer, larger dots.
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
        /// Thrusting arc: a hot amber, a larger dot, and full opacity at the
        /// ship, so the burn reads apart from the coast that follows.
        static let burnColor = SKColor(red: 1.0, green: 0.74, blue: 0.42, alpha: 1)
        static let burnDotSize = 6.0
        static let burnPeakAlpha = 1.0
        /// Opacity falls as (1 − t)^fadeExponent over the horizon (t = 0…1).
        static let fadeExponent = 1.4
        /// Most dots drawn (the rest of a very long on-screen path is left off).
        static let maxDots = 900
        /// Most dot positions visited per frame, drawn or faded out. Segments
        /// are clipped to the view first, so only on-screen spans are walked;
        /// this bounds the rest (e.g. a path doubling back over the screen).
        static let maxDotAttempts = 2 * maxDots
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

    /// The per-renderer look: the burn preview uses `.preview` (the `Look`
    /// values); a body's coasting future (0010) uses `.future`, quieter and
    /// sparser, with no encounter rings.
    struct Appearance {
        var dotSpacing = Look.dotSpacing
        var dotSize = Look.dotSize
        var peakAlpha = Look.peakAlpha
        var maxDots = Look.maxDots
        var showsMarkers = true
        /// Whether thrusting stretches get the brighter burn look.
        var showsBurns = true

        static let preview = Appearance()
        static let future = Appearance(dotSpacing: 10, dotSize: 3, peakAlpha: 0.34, maxDots: 260,
                                       showsMarkers: false, showsBurns: false)
    }

    let appearance: Appearance
    let node = SKNode()
    private var dots: [SKSpriteNode] = []
    private var approachMarkers: [SKShapeNode] = []
    private let collisionMarker: SKShapeNode
    private let tether: SKSpriteNode
    private let tetherEnd: SKSpriteNode

    #if DEBUG
    /// Dots placed in the last `update` (for tests and the debug overlay).
    private(set) var visibleDotCount = 0
    /// How many of those are on a thrusting stretch (tests).
    private(set) var burnDotCount = 0
    /// Screen position of each placed dot, oldest first (tests).
    private(set) var dotPositions: [Vec2] = []
    /// Screen positions of the shown approach rings and collision ring (tests).
    private(set) var approachMarkerPositions: [Vec2] = []
    private(set) var collisionMarkerPosition: Vec2?
    #endif

    init(appearance: Appearance = .preview) {
        self.appearance = appearance
        let dotTexture = Textures.dot()
        dots.reserveCapacity(appearance.maxDots)
        for _ in 0..<appearance.maxDots {
            let s = SKSpriteNode(texture: dotTexture)
            s.size = CGSize(width: appearance.dotSize, height: appearance.dotSize)
            s.color = Look.pathColor
            s.colorBlendFactor = 1
            s.blendMode = .add
            s.isHidden = true
            dots.append(s)
            node.addChild(s)
        }
        #if DEBUG
        dotPositions.reserveCapacity(appearance.maxDots)
        approachMarkerPositions.reserveCapacity(Look.maxApproachMarkers)
        #endif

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
        for _ in 0..<(appearance.showsMarkers ? Look.maxApproachMarkers : 0) {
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

    /// Pooled dots switch between the coast and burn looks; only a change is written.
    private func style(_ s: SKSpriteNode, burning: Bool) {
        let size = burning ? Look.burnDotSize : appearance.dotSize
        guard Double(s.size.width) != size else { return }
        s.size = CGSize(width: size, height: size)
        s.color = burning ? Look.burnColor : Look.pathColor
    }

    /// Hides everything.
    func hide() {
        update(path: nil, tether: nil, viewSize: .zero) { _, _ in nil }
    }

    /// What to draw for the path.
    struct Path {
        let result: PreviewResult
        /// The step the ship is drawn at (samples before it are behind the ship).
        let currentStep: Int
        /// The ship's display position on screen (points): the path starts here.
        let head: Vec2
        /// Overall opacity (1 while dragging; fades after release).
        var opacity = 1.0
    }

    /// Liang–Barsky: the parameter range [t0, t1] ⊆ [0, 1] of the segment
    /// `a + d·t` inside the rectangle |x| ≤ halfW, |y| ≤ halfH, or nil.
    static func clip(_ a: Vec2, _ d: Vec2, halfW: Double, halfH: Double) -> (Double, Double)? {
        var t0 = 0.0, t1 = 1.0
        // One boundary: inside where p·t ≤ q. False if the segment misses it.
        func edge(_ p: Double, _ q: Double) -> Bool {
            if p == 0 { return q >= 0 }
            let t = q / p
            if p < 0 { t0 = max(t0, t) } else { t1 = min(t1, t) }
            return t0 <= t1
        }
        guard edge(-d.x, a.x + halfW), edge(d.x, halfW - a.x),
              edge(-d.y, a.y + halfH), edge(d.y, halfH - a.y) else { return nil }
        return (t0, t1)
    }

    /// Lays out the preview for this frame. `tether` is the ship's screen
    /// position and the drag offset (points), or nil for none.
    /// `project(p, step)` maps a predicted world position at `step` to the
    /// screen, in the current reference frame (0006); nil where the frame's
    /// origin isn't known that far ahead, which ends the path there.
    func update(path: Path?, tether t: (from: Vec2, offset: Vec2, strength: Double)?,
                viewSize: CGSize, project: (Vec2, Int) -> Vec2?) {
        var used = 0
        var markersUsed = 0
        var collisionShown = false
        #if DEBUG
        var burnDots = 0
        dotPositions.removeAll(keepingCapacity: true)
        approachMarkerPositions.removeAll(keepingCapacity: true)
        collisionMarkerPosition = nil
        #endif

        if let path, path.opacity > 0.004 {
            let r = path.result
            let halfW = Double(viewSize.width) / 2 + Look.cullMargin
            let halfH = Double(viewSize.height) / 2 + Look.cullMargin
            let horizon = Double(max(1, r.horizonEnd - r.startStep))
            let base = Double(path.currentStep)

            // First sample strictly ahead of the drawn ship.
            var k = 0
            while k < r.steps.count, r.steps[k] <= path.currentStep { k += 1 }

            var a = path.head
            var aStep = base
            // Distance along the path from `a` to the next dot: the dot rhythm
            // runs along the whole path, on screen or not.
            var untilDot = appearance.dotSpacing * 0.5
            var attempts = 0
            let maxAttempts = 2 * appearance.maxDots
            while k < r.steps.count, used < dots.count, attempts < maxAttempts {
                guard let b = project(r.positions[k], r.steps[k]) else { break }
                let bStep = Double(r.steps[k])
                let d = b - a
                let len = d.length
                guard len.isFinite else { break }
                if len > 0, let (t0, t1) = Self.clip(a, d, halfW: halfW, halfH: halfH) {
                    // Only dots inside the clipped span [t0, t1] are visited:
                    // the first one at or after t0 on the rhythm.
                    let from = t0 * len, to = t1 * len
                    var at = untilDot
                    if at < from { at += ((from - at) / appearance.dotSpacing).rounded(.up) * appearance.dotSpacing }
                    while at <= to, used < dots.count, attempts < maxAttempts {
                        attempts += 1
                        let f = at / len
                        let p = a + d * f
                        let dotStep = aStep + (bStep - aStep) * f
                        let ahead = (dotStep - base) / horizon
                        let burning = appearance.showsBurns && !r.burns.isEmpty && r.isBurning(at: dotStep)
                        let peak = burning ? Look.burnPeakAlpha : appearance.peakAlpha
                        let alpha = peak * path.opacity * Foundation.pow(max(0, 1 - ahead), Look.fadeExponent)
                        if alpha >= 0.01 {
                            let s = dots[used]
                            used += 1
                            s.isHidden = false
                            s.position = CGPoint(x: p.x, y: p.y)
                            s.alpha = CGFloat(alpha)
                            style(s, burning: burning)
                            #if DEBUG
                            if burning { burnDots += 1 }
                            #endif
                            #if DEBUG
                            dotPositions.append(p)
                            #endif
                        }
                        at += appearance.dotSpacing
                    }
                }
                // Advance the rhythm past this segment arithmetically.
                if len > untilDot {
                    untilDot = appearance.dotSpacing - (len - untilDot).truncatingRemainder(dividingBy: appearance.dotSpacing)
                } else {
                    untilDot -= len
                }
                a = b
                aStep = bStep
                k += 1
            }

            for m in r.markers where appearance.showsMarkers && m.step > path.currentStep {
                // Projected at the step its position was sampled at, so in a
                // moving frame the ring stays on the drawn path.
                guard let p = project(m.position, m.sampleStep) else { continue }
                let ahead = (Double(m.step) - base) / horizon
                let alpha = CGFloat(path.opacity * max(0.35, 1 - ahead))
                switch m.kind {
                case .collision:
                    collisionMarker.isHidden = false
                    collisionMarker.position = CGPoint(x: p.x, y: p.y)
                    collisionMarker.alpha = alpha
                    collisionShown = true
                    #if DEBUG
                    collisionMarkerPosition = p
                    #endif
                case .closestApproach:
                    guard markersUsed < approachMarkers.count else { continue }
                    let ring = approachMarkers[markersUsed]
                    markersUsed += 1
                    ring.isHidden = false
                    ring.position = CGPoint(x: p.x, y: p.y)
                    ring.alpha = alpha * 0.7
                    #if DEBUG
                    approachMarkerPositions.append(p)
                    #endif
                }
            }
        }

        #if DEBUG
        visibleDotCount = used
        burnDotCount = burnDots
        #endif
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
