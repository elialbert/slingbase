import CyclerCore
import Foundation
import SlingCore
import SpriteKit

/// The pill at the bottom of the screen while a probe is in hand: where it is,
/// what a finger on it does, how far a held button has got. Points are scene
/// points (y up). `CyclerPillView` draws it.
struct CyclerPill {
    enum Button: CaseIterable {
        /// Lets go of the probe.
        case letGo
        /// Held, retires it.
        case retire

        /// How far right of the pill's middle.
        var offset: Double { self == .letGo ? -116 : 116 }
        /// It acts only when held this long, s.
        var hold: Double? { self == .retire ? CyclerTouch.retireHold : nil }
    }

    static let width = 292.0, height = 58.0
    /// A button's disc. A finger this near its middle is on it, and has slid off it this far away.
    static let disc = 20.0, reach = 32.0, slideOff = 46.0
    /// Fingers this far outside the pill are still on it.
    static let margin = 12.0

    /// The middle of the pill, all the way in.
    private(set) var middle = Vec2.zero
    /// The probe it is for (the last one, as it leaves).
    private(set) var probe: BodyID?
    /// How far in it is, 0...1.
    private(set) var shown = 0.0
    /// A finger on it: the button under it, if any, and since when.
    private(set) var press: (button: Button?, since: Double)?
    /// The button drawn as pressed, and how far its hold has got, 0...1.
    private(set) var down: Button?
    private(set) var held = 0.0

    /// Above the home indicator.
    mutating func layout(_ size: CGSize, safeBottom: Double) {
        middle = Vec2(0, -size.height / 2 + max(14, safeBottom) + 14 + Self.height / 2)
    }

    func place(of button: Button) -> Vec2 { middle + Vec2(button.offset, 0) }

    /// Can be touched: there, and for `picked`.
    func isUp(for picked: BodyID?) -> Bool { shown >= 0.5 && picked != nil && probe == picked }

    /// A finger down at `point`. False if that isn't on the pill.
    mutating func touch(_ point: Vec2, picked: BodyID?, time: Double) -> Bool {
        let d = point - middle
        guard isUp(for: picked), abs(d.y) <= Self.height / 2 + Self.margin, abs(d.x) <= Self.width / 2 + Self.margin else { return false }
        press = (Button.allCases.first { (point - place(of: $0)).length < Self.reach }, time)
        return true
    }

    /// Slid off its button, a finger presses nothing any more.
    mutating func slide(to point: Vec2) {
        if let button = press?.button, (point - place(of: button)).length > Self.slideOff { press?.button = nil }
    }

    /// The finger has lifted. Gives the button that was tapped, if it is one that a tap works.
    mutating func lift() -> Button? {
        defer { press = nil }
        return press?.button.flatMap { $0.hold == nil ? $0 : nil }
    }

    mutating func cancel() { press = nil }

    /// A frame, `seconds` long, ending at `time`. `picked`: the probe to show it for, if it should be up.
    /// Gives a button that has now been held for long enough, once.
    mutating func frame(_ seconds: Double, time: Double, picked: BodyID?) -> Button? {
        if let picked {
            // (not a press begun on another's pill)
            if probe != picked { press = nil }
            probe = picked
        } else {
            // (what was being held went away under the finger)
            press = nil
        }
        shown = CyclerEase.toward(picked == nil ? 0 : 1, from: shown, seconds)
        if let press, let button = press.button, let hold = button.hold {
            down = button
            held = min(1, (time - press.since) / hold)
            if held >= 1 {
                self.press = nil
                return button
            }
        } else {
            if press != nil || held <= 0 { down = press?.button }
            held = max(0, held - seconds * 4)
        }
        return nil
    }
}

/// Settling to a new value in about an eighth of a second, all the way.
enum CyclerEase {
    static func toward(_ want: Double, from now: Double, _ seconds: Double) -> Double {
        let next = now + (want - now) * (1 - exp(-seconds / 0.12))
        return abs(next - want) < 0.004 ? want : next
    }
}

/// The probe that stands in the light while the others are dimmed.
struct CyclerSpot {
    private(set) var probe: BodyID?
    private(set) var strength = 0.0

    mutating func frame(_ seconds: Double, on lit: BodyID?) {
        if let lit { probe = lit }
        strength = CyclerEase.toward(lit == nil ? 0 : 1, from: strength, seconds)
    }

    /// How bright to draw `id`, 0...1.
    func light(on id: BodyID) -> Double { id == probe ? 1 : 1 - 0.62 * strength }
}

/// Draws the pill, in its probe's colour: ✕; the probe's dart; its hold
/// (brighter the richer the ore, with an electric edge in overdrive) over its
/// nudge fuel; a pip for each untouched load on the way to attuning over the
/// worth it has brought home; retire.
@MainActor
final class CyclerPillView {
    let node = SKNode()
    private let back: SKSpriteNode, edge: SKSpriteNode
    private let dart: MarkPool, pips: [SKSpriteNode]
    private let cargo: SKSpriteNode, fuel: SKSpriteNode, overdrive: SKSpriteNode
    private let worth = SKLabelNode(fontNamed: "Menlo-Bold")
    private var worthShown = -1
    private let letGo: SKSpriteNode, retire: SKSpriteNode, retireDisc: SKSpriteNode
    private let ring: CircleNode, closing: CircleNode
    private let full: SKTexture, hollow: SKTexture

    private static let bar = (from: -62.0, width: 74.0, height: 7.0)
    /// The most pips there is room for.
    private static let mostPips = 5
    private let hues = Glow.allCases.map(\.color)
    /// Belt ore is a dull gold, the outer ring's brighter, trojan and comet dust white-hot.
    private let ores = (0...16).map { i in SKColor.rgb(255, 176 + 70 * Double(i) / 16, 70 + 170 * Double(i) / 16) }
    private let gold = SKColor.rgb(255, 210, 122), tuned = SKColor.rgb(255, 243, 208), faint = SKColor.rgb(255, 220, 150)
    private let low = CyclerReticle.lowFuel

    init(_ textures: CyclerTextures, z: Double) {
        let w = CyclerPill.width, h = CyclerPill.height, bar = Self.bar
        func sprite(_ width: Double, _ height: Double, z dz: Double, _ paint: @escaping (CGContext) -> Void) -> SKSpriteNode {
            let s = SKSpriteNode(texture: Self.paint(width, height, paint))
            s.size = CGSize(width: width, height: height)
            s.zPosition = z + dz
            s.colorBlendFactor = 1
            s.color = .white
            return s
        }
        func capsule(_ g: CGContext, _ width: Double, _ height: Double) {
            g.addPath(CGPath(roundedRect: CGRect(x: -width / 2, y: -height / 2, width: width, height: height),
                             cornerWidth: height / 2, cornerHeight: height / 2, transform: nil))
        }
        back = sprite(w + 4, h + 4, z: 0) { g in
            g.setFillColor(SKColor.rgb(10, 15, 32, 0.86).cgColor)
            capsule(g, w, h)
            g.fillPath()
            // What the bars fill, too.
            g.setFillColor(SKColor(white: 1, alpha: 0.09).cgColor)
            for y in [-8.0, 8] {
                g.saveGState()
                g.translateBy(x: bar.from + bar.width / 2, y: y)
                capsule(g, bar.width, bar.height)
                g.fillPath()
                g.restoreGState()
            }
        }
        edge = sprite(w + 4, h + 4, z: 0.1) { g in
            g.setStrokeColor(SKColor.white.cgColor)
            g.setLineWidth(1.2)
            capsule(g, w, h)
            g.strokePath()
        }
        func filling() -> SKSpriteNode {
            let s = sprite(bar.height * 3, bar.height, z: 0.2) { g in
                g.setFillColor(SKColor.white.cgColor)
                capsule(g, bar.height * 3, bar.height)
                g.fillPath()
            }
            // Its round ends stay round.
            s.centerRect = CGRect(x: 0.4, y: 0, width: 0.2, height: 1)
            s.anchorPoint = CGPoint(x: 0, y: 0.5)
            return s
        }
        cargo = filling()
        fuel = filling()
        cargo.position = CGPoint(x: bar.from, y: 8)
        fuel.position = CGPoint(x: bar.from, y: -8)
        overdrive = sprite(bar.width + 8, 15, z: 0.3) { g in
            g.setStrokeColor(SKColor.rgb(125, 243, 255).cgColor)
            g.setLineWidth(1.2)
            capsule(g, bar.width + 4, 11)
            g.strokePath()
        }
        overdrive.position = CGPoint(x: bar.from + bar.width / 2, y: 8)

        func diamond(_ g: CGContext) {
            g.addLines(between: [CGPoint(x: 4, y: 0), CGPoint(x: 0, y: 4), CGPoint(x: -4, y: 0), CGPoint(x: 0, y: -4)])
            g.closePath()
        }
        full = Self.paint(12, 12) { g in
            g.setFillColor(SKColor.white.cgColor)
            diamond(g)
            g.fillPath()
        }
        hollow = Self.paint(12, 12) { g in
            g.setStrokeColor(SKColor.white.cgColor)
            g.setLineWidth(1)
            diamond(g)
            g.strokePath()
        }
        pips = (0..<Self.mostPips).map { [hollow] i in
            let s = SKSpriteNode(texture: hollow)
            s.size = CGSize(width: 12, height: 12)
            s.position = CGPoint(x: bar.from + bar.width + 14 + 11 * Double(i), y: 8)
            s.zPosition = z + 0.2
            s.colorBlendFactor = 1
            return s
        }
        worth.fontSize = 12
        worth.fontColor = gold
        worth.horizontalAlignmentMode = .left
        worth.verticalAlignmentMode = .center
        worth.position = CGPoint(x: bar.from + bar.width + 10, y: -9)
        worth.zPosition = z + 0.2
        dart = MarkPool(1, textures, z: z + 0.2)

        let disc = CGRect(x: -CyclerPill.disc, y: -CyclerPill.disc, width: 2 * CyclerPill.disc, height: 2 * CyclerPill.disc)
        letGo = sprite(44, 44, z: 0.2) { g in
            g.setFillColor(SKColor.rgb(216, 251, 255, 0.07).cgColor)
            g.fillEllipse(in: disc)
            g.setStrokeColor(SKColor.rgb(230, 246, 255).cgColor)
            g.setLineWidth(2.2)
            g.setLineCap(.round)
            for y in [-6.5, 6.5] {
                g.move(to: CGPoint(x: -6.5, y: y))
                g.addLine(to: CGPoint(x: 6.5, y: -y))
            }
            g.strokePath()
        }
        // A dart coming apart (painted y down).
        retire = sprite(44, 44, z: 0.3) { g in
            g.setFillColor(SKColor.rgb(255, 138, 120).cgColor)
            g.saveGState()
            g.translateBy(x: 3, y: -3)
            g.rotate(by: -.pi / 4)
            g.addLines(between: [CGPoint(x: 6.5, y: 0), CGPoint(x: -6.5 * 0.75, y: 4), CGPoint(x: -6.5 * 0.3, y: 0), CGPoint(x: -6.5 * 0.75, y: -4)])
            g.fillPath()
            g.restoreGState()
            for i in 0..<3 {
                let n = Double(i), r = 1.7 - 0.3 * n
                g.setFillColor(SKColor.rgb(255, 138, 120, 0.85 - 0.25 * n).cgColor)
                g.fillEllipse(in: CGRect(x: -3.5 - 3.6 * n - r, y: 3.5 + 3.6 * n - r, width: 2 * r, height: 2 * r))
            }
        }
        retireDisc = sprite(44, 44, z: 0.2) { g in
            g.setFillColor(SKColor.rgb(255, 96, 80).cgColor)
            g.fillEllipse(in: disc)
        }
        ring = CircleNode(.rgb(255, 106, 88), width: 2.4, z: z + 0.4)
        closing = CircleNode(.rgb(255, 106, 88), width: 3, z: z + 0.5)
        for c in [ring, closing] { c.node.blendMode = .alpha }
        letGo.position = CGPoint(x: CyclerPill.Button.letGo.offset, y: 0)
        for s in [retire, retireDisc] { s.position = CGPoint(x: CyclerPill.Button.retire.offset, y: 0) }
        for child in [back, edge, cargo, fuel, overdrive, worth, dart.node, letGo, retireDisc, retire, ring.node, closing.node] + pips { node.addChild(child) }
        node.isHidden = true
    }

    /// A picture `width` × `height` points, painted round its middle, y down, fine enough for any phone.
    private static func paint(_ width: Double, _ height: Double, _ paint: (CGContext) -> Void) -> SKTexture {
        // (its size is in points: what `centerRect` leaves alone is that size, not a part of the sprite's)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.opaque = false
        format.preferredRange = .standard
        return SKTexture(image: UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image {
            $0.cgContext.translateBy(x: width / 2, y: height / 2)
            paint($0.cgContext)
        })
    }

    func draw(_ pill: CyclerPill, _ f: CyclerFrame) {
        guard pill.shown > 0.01 else {
            if !node.isHidden { node.isHidden = true }
            return
        }
        node.isHidden = false
        node.alpha = pill.shown
        // It rises into its place.
        node.position = CGPoint(x: pill.middle.x, y: pill.middle.y - (1 - pill.shown) * 26)
        letGo.alpha = pill.down == .letGo ? 1 : 0.85
        retireDisc.alpha = 0.1 + 0.25 * pill.held
        let place = Vec2(CyclerPill.Button.retire.offset, 0)
        ring.show(place, radius: CyclerPill.disc, alpha: 0.3)
        if pill.held > 0.004 { closing.show(place, radius: CyclerPill.disc, .part(pill.held)) } else { closing.hide() }

        // (one that has just gone leaves its last picture on the way out)
        guard let probe = pill.probe.flatMap(f.game.state.probe) else { return }
        let c = f.game.state.config, hue = hues[Glow.accent(of: probe).rawValue]
        edge.color = hue
        edge.alpha = 0.6
        dart.begin()
        dart.mark(.dart(probe), Vec2(Self.bar.from - 14, -1), angle: .pi / 2, size: probe.heavy ? 0.92 : 1.07, 1)
        dart.end()

        let grade = probe.cargo > 0.01 ? probe.worth / probe.cargo : 0, rich = max(0, min(1, (grade - 1) / 5))
        fill(cargo, probe.cargo / probe.hold(c), ores[Int((rich * 16).rounded())])
        let left = probe.fuel / probe.tank(c)
        fill(fuel, left, left < CyclerReticle.low ? low : hue)
        overdrive.isHidden = Double(probe.overdriveEnd) <= f.now
        overdrive.alpha = 0.65 + 0.3 * sin(f.time * 8)

        let need = max(1, c.attuneAfter), attuned = probe.isAttuned(c)
        for (i, pip) in pips.enumerated() {
            let lit = i < probe.streak
            pip.isHidden = i >= need
            pip.texture = lit ? full : hollow
            pip.color = lit ? (attuned ? tuned : gold) : faint
            pip.alpha = lit ? 1 : 0.4
        }
        let brought = Int(probe.brought.rounded())
        if brought != worthShown {
            worthShown = brought
            worth.text = String(brought)
        }
    }

    private func fill(_ bar: SKSpriteNode, _ part: Double, _ color: SKColor) {
        bar.isHidden = part <= 0.01
        bar.color = color
        bar.size = CGSize(width: max(Self.bar.height, Self.bar.width * min(1, part)), height: Self.bar.height)
    }
}
