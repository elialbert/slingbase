import SpriteKit

/// The fuel gauge (ticket 0014): a thin arc just outside the selected ship's
/// ring. A faint track is the whole budget; a bright arc is what is left; while
/// aiming, the part this burn will spend is drawn in amber at the end of the
/// bright arc. When the drag asks for more than is left the spend turns red
/// (the preview shows the clamp), and a ship with nothing left shows a red
/// "no Δv" mark. Pure drawing from a `FuelReadout`; it owns no state.
@MainActor
final class FuelGaugeNode: SKNode {
    enum Look {
        /// Gap between the selection ring and the gauge, and its line width, in points.
        static let gap = 5.0, width = 2.5
        /// The arc sweeps this much of a circle, clockwise from `startAngle`
        /// (radians, counter-clockwise from +x); the gap sits at lower left.
        static let sweep = 1.5 * Double.pi
        static let startAngle = 0.75 * Double.pi
        static let trackColor = SKColor(white: 1, alpha: 0.16)
        static let remainingColor = SKColor(white: 1, alpha: 0.8)
        static let spendColor = SKColor(red: 1, green: 0.74, blue: 0.28, alpha: 0.95)
        static let clampColor = SKColor(red: 1, green: 0.36, blue: 0.3, alpha: 0.95)
    }

    private let track = SKShapeNode()
    private let remaining = SKShapeNode()
    private let spend = SKShapeNode()
    private let label = SKLabelNode(fontNamed: "Menlo")
    private var radius = 0.0
    private var shown: FuelReadout?
    private(set) var labelText: String?

    override init() {
        super.init()
        for (node, color) in [(track, Look.trackColor), (remaining, Look.remainingColor), (spend, Look.spendColor)] {
            node.strokeColor = color
            node.fillColor = .clear
            node.lineWidth = Look.width
            node.lineCap = .butt
            node.isAntialiased = true
            addChild(node)
        }
        label.fontSize = 10
        label.horizontalAlignmentMode = .center
        label.verticalAlignmentMode = .top
        addChild(label)
        zPosition = 19
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Draws `readout` around `center` at `ringRadius` (the selection ring's
    /// radius). `readout` nil hides the gauge. `aiming` shows the numbers.
    func update(_ readout: FuelReadout?, center: CGPoint, ringRadius: Double, aiming: Bool) {
        guard let readout else {
            isHidden = true
            shown = nil
            return
        }
        isHidden = false
        position = center
        let r = ringRadius + Look.gap
        var drawn = readout
        if !aiming { drawn.spend = 0; drawn.wanted = 0 }
        if r != radius || drawn.budget != shown?.budget { track.path = Self.arc(r, 0, 1) }
        if r != radius || drawn.remainingFraction != shown?.remainingFraction
            || drawn.afterFraction != shown?.afterFraction {
            remaining.path = Self.arc(r, 0, drawn.afterFraction)
            spend.path = Self.arc(r, drawn.afterFraction, drawn.remainingFraction)
        }
        radius = r
        shown = drawn
        let spending = aiming && drawn.spend > 0
        spend.isHidden = !spending
        spend.strokeColor = drawn.isClamped ? Look.clampColor : Look.spendColor
        remaining.isHidden = drawn.afterFraction <= 0
        label.position = CGPoint(x: 0, y: -(r + 6))
        if aiming {
            let text: String
            if drawn.isEmpty { text = "no Δv" }
            else if drawn.isClamped { text = String(format: "Δv %.1f of %.1f (all)", drawn.spend, drawn.remaining) }
            else { text = String(format: "Δv %.1f of %.1f", drawn.spend, drawn.remaining) }
            label.text = text
            label.fontColor = drawn.isClamped || drawn.isEmpty ? Look.clampColor : SKColor(white: 1, alpha: 0.75)
            label.isHidden = false
            labelText = text
        } else {
            label.isHidden = true
            labelText = nil
        }
    }

    /// The arc from `from` to `to` (fractions of the sweep), clockwise.
    private static func arc(_ r: Double, _ from: Double, _ to: Double) -> CGPath {
        let path = CGMutablePath()
        guard to > from else { return path }
        path.addArc(center: .zero, radius: r, startAngle: Look.startAngle - from * Look.sweep,
                    endAngle: Look.startAngle - to * Look.sweep, clockwise: true)
        return path
    }
}
