import SpriteKit

/// Placeholder scene: black space with one softly glowing star in the centre.
/// Rendering only; later tickets drive it from SlingCore snapshots.
final class StarScene: SKScene {
    /// Star core radius in points, and how far the glow reaches beyond it.
    private enum Look {
        static let coreRadius: CGFloat = 14
        static let glowScale: CGFloat = 7
    }

    private let star = SKNode()

    override init(size: CGSize = CGSize(width: 390, height: 844)) {
        super.init(size: size)
        scaleMode = .resizeFill
        anchorPoint = CGPoint(x: 0.5, y: 0.5)
        backgroundColor = SKColor(red: 0.01, green: 0.01, blue: 0.03, alpha: 1)
        buildStar()
    }

    required init?(coder aDecoder: NSCoder) { fatalError("init(coder:) is not used") }

    private func buildStar() {
        let core = SKShapeNode(circleOfRadius: Look.coreRadius)
        core.fillColor = SKColor(red: 1, green: 0.95, blue: 0.8, alpha: 1)
        core.strokeColor = .clear
        core.zPosition = 2

        // Glow: a radial-gradient texture, pulsing very slightly.
        let glow = SKSpriteNode(texture: Self.glowTexture())
        glow.size = CGSize(width: Look.coreRadius * 2 * Look.glowScale,
                           height: Look.coreRadius * 2 * Look.glowScale)
        glow.blendMode = .add
        glow.zPosition = 1
        let pulse = SKAction.sequence([
            .fadeAlpha(to: 0.75, duration: 2.5),
            .fadeAlpha(to: 1.0, duration: 2.5),
        ])
        glow.run(.repeatForever(pulse))

        star.addChild(glow)
        star.addChild(core)
        addChild(star)
    }

    private static func glowTexture() -> SKTexture {
        let side = 256
        let space = CGColorSpaceCreateDeviceRGB()
        let colors = [
            CGColor(red: 1, green: 0.85, blue: 0.5, alpha: 0.9),
            CGColor(red: 1, green: 0.6, blue: 0.25, alpha: 0.25),
            CGColor(red: 1, green: 0.5, blue: 0.2, alpha: 0),
        ] as CFArray
        let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0, 0.3, 1])!
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { ctx in
            let c = CGPoint(x: side / 2, y: side / 2)
            ctx.cgContext.drawRadialGradient(gradient, startCenter: c, startRadius: 0,
                                             endCenter: c, endRadius: CGFloat(side) / 2, options: [])
        }
        return SKTexture(image: image)
    }

    #if DEBUG
    /// The star node, for tests.
    var starNode: SKNode { star }
    #endif
}
