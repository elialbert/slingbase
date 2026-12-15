import Foundation
import SlingCore
import SpriteKit

/// Draws a path's closest approaches (0015): a small tick across the path at
/// each periapsis, and one short label ("Tide · 2.3 radii") at the targeted
/// body's encounter, else the first. The label fades out as the zoom makes
/// the encounter too small to read.
///
/// Nodes are created once; a frame moves and fades existing ones, and the
/// label text is only rewritten when it changes (rebuilding a label texture
/// every frame of a drag would hitch).
@MainActor
final class ApproachMarks {
    enum Look {
        /// Tick: length across the path and thickness, points.
        static let tickLength = 9.0
        static let tickWidth = 1.5
        static let tickAlpha = 0.85
        static let fontSize = 11.0
        static let labelAlpha = 0.8
        /// Gap from the tick to the label, points.
        static let labelOffset = 8.0
        /// The label is fully faded when the body's zone is this many points
        /// across on screen, and fully shown from `labelFullZone`.
        static let labelHiddenZone = 14.0
        static let labelFullZone = 40.0
    }

    let node = SKNode()
    private var ticks: [SKSpriteNode] = []
    private let label = SKLabelNode(fontNamed: "HelveticaNeue-Light")
    private var labelText = ""
    /// The labelled encounter as a sentence for VoiceOver ("Closest approach:
    /// Tide, 2.3 radii"), set whenever one is chosen, even while the drawn
    /// label is faded out by zoom; nil when there is none.
    private(set) var readout: String?

    #if DEBUG
    /// Screen positions of the shown ticks and the label's text and anchor (tests).
    private(set) var tickPositions: [Vec2] = []
    private(set) var shownLabel: String?
    private(set) var labelAlphaShown = 0.0
    #endif

    init() {
        for _ in 0..<ApproachTuning.maxPerPath {
            let t = SKSpriteNode(color: PredictionRenderer.Look.pathColor,
                                 size: CGSize(width: Look.tickWidth, height: Look.tickLength))
            t.isHidden = true
            ticks.append(t)
            node.addChild(t)
        }
        label.fontSize = CGFloat(Look.fontSize)
        label.fontColor = PredictionRenderer.Look.pathColor
        label.horizontalAlignmentMode = .left
        label.verticalAlignmentMode = .center
        label.isHidden = true
        node.addChild(label)
    }

    func hide() {
        update(result: nil, currentStep: 0, opacity: 0, target: nil, viewSize: .zero, pointsPerUnit: 1,
               name: { _ in nil }, zone: { _ in nil }, project: { _, _ in nil })
    }

    /// `name(body)` and `radius(body)` describe a body for the label;
    /// `zone(body)` is its zone radius in world units (the label fades with it).
    /// `project` is the same world-to-screen map the path was drawn with.
    func update(result: PreviewResult?, currentStep: Int, opacity: Double, target: BodyID?, viewSize: CGSize,
                pointsPerUnit: Double, name: (BodyID) -> String?, zone: (BodyID) -> Double?,
                radius: (BodyID) -> Double? = { _ in nil }, project: (Vec2, Int) -> Vec2?) {
        var used = 0
        var labelShown = false
        var newReadout: String?
        #if DEBUG
        tickPositions.removeAll(keepingCapacity: true)
        shownLabel = nil
        labelAlphaShown = 0
        #endif
        if let result, opacity > 0.004 {
            let horizon = Double(max(1, result.horizonEnd - result.startStep))
            let chosen = ClosestApproach.labelled(result.approaches, after: currentStep, target: target)
            for a in result.approaches where a.step > Double(currentStep) && used < ticks.count {
                let i = a.index
                guard i + 1 < result.steps.count,
                      let p0 = project(result.positions[i], result.steps[i]),
                      let p1 = project(result.positions[i + 1], result.steps[i + 1]) else { continue }
                // On the drawn segment, turned across it.
                let p = p0 + (p1 - p0) * a.fraction
                let along = p1 - p0
                let tick = ticks[used]
                used += 1
                tick.isHidden = false
                tick.position = CGPoint(x: p.x, y: p.y)
                tick.zRotation = along.length > 0 ? CGFloat(atan2(along.y, along.x)) : 0
                let ahead = (a.step - Double(currentStep)) / horizon
                tick.alpha = CGFloat(Look.tickAlpha * opacity * max(0.4, 1 - ahead))
                #if DEBUG
                tickPositions.append(p)
                #endif

                if a == chosen, let bodyName = name(a.body) {
                    let rad = radius(a.body) ?? 0
                    let text = Self.text(name: bodyName, distance: a.distance, radius: rad)
                    newReadout = "Closest approach: " + text.replacingOccurrences(of: " · ", with: ", ")
                    let zonePoints = (zone(a.body) ?? 0) * pointsPerUnit
                    let fade = min(max((zonePoints - Look.labelHiddenZone) / (Look.labelFullZone - Look.labelHiddenZone), 0), 1)
                    let alpha = Look.labelAlpha * opacity * fade
                    if alpha > 0.01 {
                        if text != labelText { label.text = text; labelText = text }
                        // Beside the tick, on the side facing the view's centre
                        // so it stays on screen.
                        let right = p.x < Double(viewSize.width) / 2 - 80
                        label.horizontalAlignmentMode = right ? .left : .right
                        let dx = right ? Look.labelOffset : -Look.labelOffset
                        label.position = CGPoint(x: p.x + dx, y: p.y + Look.labelOffset)
                        label.alpha = CGFloat(alpha)
                        label.isHidden = false
                        labelShown = true
                        #if DEBUG
                        shownLabel = text
                        labelAlphaShown = alpha
                        #endif
                    }
                }
            }
        }
        if newReadout != readout { readout = newReadout }
        for k in used..<ticks.count where !ticks[k].isHidden { ticks[k].isHidden = true }
        if !labelShown, !label.isHidden { label.isHidden = true }
    }

    /// "Tide · 2.3 radii": one decimal under 10 radii, whole numbers beyond.
    static func text(name: String, distance: Double, radius: Double) -> String {
        guard radius > 0 else { return name }
        let r = distance / radius
        let number = r < 9.95 ? String(format: "%.1f", r) : String(format: "%.0f", r)
        return "\(name) · \(number) radii"
    }
}
