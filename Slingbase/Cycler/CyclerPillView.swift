import CyclerCore
import SlingCore
import SpriteKit
import UIKit

/// Draws the pill, in the colour of what is in hand. ✕ at the left; then
///
/// - a probe's: its dart; its hold (brighter the richer the ore, with an
///   electric edge in overdrive) over its nudge fuel; a pip for each untouched
///   load on the way to attuning over its rank, chevrons for what it has
///   brought home; retire.
/// - a seed's: itself, its fuel; unfold (dim where it can't settle); call home.
/// - the builder's: the same without unfolding.
/// - a station's: what a relay has sent home, or which way a gate pushes; fold up.
/// - Tide's: what it takes in a minute, over how near that is to all its
///   light; a chip for each thing it can fling, the chosen one lit while there
///   is one to fling; start over.
@MainActor
final class CyclerPillView {
    let node = SKNode()
    /// The pill itself, and the longer one Tide's is with the builder on it.
    private let short: (back: SKSpriteNode, edge: SKSpriteNode), long: (back: SKSpriteNode, edge: SKSpriteNode)
    private let probe: ProbeFace, seed: SeedFace, relay: RelayFace, gate: GateFace, tide: TideFace
    private let letGo: SKSpriteNode
    private let retire: HoldButton, foldUp: HoldButton, startOver: HoldButton, unfold: UnfoldButton
    private let dart: CyclerChip, relaySeed: CyclerChip, gateSeed: CyclerChip, builder: CyclerChip
    private var chips: [CyclerChip] { [dart, relaySeed, gateSeed, builder] }
    private let hues = Glow.allCases.map(\.color)

    init(_ textures: CyclerTextures, z: Double) {
        func body(_ w: Double) -> (SKSpriteNode, SKSpriteNode) {
            let h = CyclerPill.height
            let back = PillPaint.sprite(w + 4, h + 4, z: 0) { g in
                g.setFillColor(SKColor.rgb(10, 15, 32, 0.86).cgColor)
                PillPaint.capsule(g, w, h)
                g.fillPath()
            }
            let edge = PillPaint.sprite(w + 4, h + 4, z: 0.1) { g in
                g.setStrokeColor(SKColor.white.cgColor)
                g.setLineWidth(1.2)
                PillPaint.capsule(g, w, h)
                g.strokePath()
            }
            return (back, edge)
        }
        short = body(CyclerPill.width)
        long = body(CyclerPill.width + 2 * CyclerPill.stretch)
        probe = ProbeFace(textures)
        seed = SeedFace(textures)
        relay = RelayFace(textures)
        gate = GateFace()
        tide = TideFace()
        letGo = PillPaint.sprite(44, 44, z: 0.2) { g in
            let r = CyclerPill.disc
            g.setFillColor(SKColor.rgb(216, 251, 255, 0.07).cgColor)
            g.fillEllipse(in: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r))
            g.setStrokeColor(SKColor.rgb(230, 246, 255).cgColor)
            g.setLineWidth(2.2)
            g.setLineCap(.round)
            for y in [-6.5, 6.5] {
                g.move(to: CGPoint(x: -6.5, y: y))
                g.addLine(to: CGPoint(x: 6.5, y: -y))
            }
            g.strokePath()
        }
        // A dart coming apart.
        retire = HoldButton(disc: .rgb(255, 96, 80), ring: .rgb(255, 106, 88)) { g in
            g.setFillColor(SKColor.rgb(255, 138, 120).cgColor)
            g.saveGState()
            g.translateBy(x: 3, y: -3)
            g.rotate(by: -.pi / 4)
            PillPaint.dart(g, long: 6.5, wide: 4)
            g.fillPath()
            g.restoreGState()
            for i in 0..<3 {
                let n = Double(i), r = 1.7 - 0.3 * n
                g.setFillColor(SKColor.rgb(255, 138, 120, 0.85 - 0.25 * n).cgColor)
                g.fillEllipse(in: CGRect(x: -3.5 - 3.6 * n - r, y: 3.5 + 3.6 * n - r, width: 2 * r, height: 2 * r))
            }
        }
        // The station drawn back into a seed, an arrow curling home. Amber: it comes back, nothing is lost.
        foldUp = HoldButton(disc: .rgb(255, 170, 90), ring: .rgb(255, 170, 90)) { g in
            g.setStrokeColor(SKColor.rgb(255, 190, 122).cgColor)
            g.setLineWidth(1.8)
            g.setLineCap(.round)
            g.setLineJoin(.round)
            PillPaint.diamond(g, 5)
            g.strokePath()
            g.addArc(center: .zero, radius: 11, startAngle: -2.4, endAngle: 1.3, clockwise: false)
            g.strokePath()
            let x = 11 * cos(-2.4), y = 11 * sin(-2.4)
            g.addLines(between: [CGPoint(x: x + 5, y: y + 1.5), CGPoint(x: x, y: y), CGPoint(x: x + 1, y: y + 5.5)])
            g.strokePath()
        }
        // A star, and a way round it back to the beginning. The quietest there is: nobody is to be drawn to it.
        startOver = HoldButton(disc: .rgb(150, 176, 214), ring: .rgb(170, 194, 230)) { g in
            let pale = SKColor.rgb(170, 194, 230, 0.8).cgColor
            g.setFillColor(pale)
            g.fillEllipse(in: CGRect(x: -2.4, y: -2.4, width: 4.8, height: 4.8))
            g.setStrokeColor(pale)
            g.setLineWidth(1.6)
            g.setLineCap(.round)
            g.setLineJoin(.round)
            g.addArc(center: .zero, radius: 9, startAngle: -1.1, endAngle: -2.2, clockwise: false)
            g.strokePath()
            let x = 9 * cos(-2.2), y = 9 * sin(-2.2)
            g.addLines(between: [CGPoint(x: x - 4.6, y: y + 0.6), CGPoint(x: x + 0.4, y: y - 0.2), CGPoint(x: x + 0.2, y: y + 5)])
            g.strokePath()
        }
        unfold = UnfoldButton()
        let pale = SKColor.rgb(190, 236, 255), gold = SKColor.rgb(255, 208, 120), cyan = SKColor.rgb(125, 243, 255)
        dart = CyclerChip([(pale, { PillPaint.chipDart($0, heavy: false, pale) }), (gold, { PillPaint.chipDart($0, heavy: true, gold) })])
        relaySeed = CyclerChip([(gold, { g in
            g.setFillColor(SKColor.rgb(255, 241, 207).cgColor)
            g.setStrokeColor(gold.cgColor)
            g.setLineWidth(1.5)
            PillPaint.diamond(g, 8.5)
            g.drawPath(using: .fillStroke)
        })])
        gateSeed = CyclerChip([(cyan, { g in
            g.setStrokeColor(cyan.cgColor)
            g.setLineWidth(1.5)
            g.strokeEllipse(in: CGRect(x: -8, y: -8, width: 16, height: 16))
            g.addLines(between: [CGPoint(x: -3.5, y: -4), CGPoint(x: 1.5, y: 0), CGPoint(x: -3.5, y: 4)])
            g.strokePath()
        })])
        let warm = CyclerRingsView.color
        builder = CyclerChip([(warm, { g in
            g.setStrokeColor(warm.cgColor)
            CyclerTextures.paintBuilderGlyph(g, 12)
        })])
        for child in [short.back, short.edge, long.back, long.edge, letGo, probe.node, seed.node, relay.node, gate.node, tide.node,
                      retire.node, foldUp.node, startOver.node, unfold.node, dart.node, relaySeed.node, gateSeed.node, builder.node] { node.addChild(child) }
        node.zPosition = z
        node.isHidden = true
    }

    /// Tests: the chip of one of Tide's buttons.
    func chip(_ button: CyclerPill.Button) -> CyclerChip? {
        switch button {
        case .dart: dart
        case .seed(.relay): relaySeed
        case .seed(.gate): gateSeed
        case .builder: builder
        default: nil
        }
    }

    /// Tests: how many chevrons the probe's pill shows, and how far the newest is in.
    var chevrons: (count: Int, newest: Double) { probe.shownChevrons }
    /// Tests: the numbers on the probe's, relay's and Tide's faces.
    var numbers: (probe: Int, relay: Int, tide: Int) { (PillNumber.count(in: probe.node), PillNumber.count(in: relay.node), PillNumber.count(in: tide.node)) }

    /// `calling`: how hard the builder's chip is calling for notice, 0...1.
    func draw(_ pill: CyclerPill, _ f: CyclerFrame, calling: Double, isLast: Bool, reducesMotion isReduced: Bool) {
        guard pill.shown > 0.01 else {
            if !node.isHidden {
                node.isHidden = true
                // (when it is next up, what is ready is so at once)
                for chip in chips { chip.hide() }
                probe.forget()
            }
            return
        }
        node.isHidden = false
        node.alpha = pill.shown
        // It rises into its place.
        node.position = CGPoint(x: pill.middle.x, y: pill.middle.y - (1 - pill.shown) * 26)
        for (body, isUp) in [(short, !pill.isLong), (long, pill.isLong)] where body.back.isHidden == isUp {
            body.back.isHidden = !isUp
            body.edge.isHidden = !isUp
        }
        drawFace(pill, f, reducesMotion: isReduced)

        let sway = pill.shake * 4 * sin(f.time * 55)
        func x(_ button: CyclerPill.Button) -> Double? { pill.offset(of: button).map { $0 + (pill.refused == button ? sway : 0) } }
        letGo.position.x = x(.letGo) ?? 0
        letGo.alpha = pill.down == .letGo ? 1 : 0.85
        retire.draw(at: x(.retire), held: pill.held(.retire))
        foldUp.draw(at: x(.foldUp), held: pill.held(.foldUp))
        startOver.draw(at: x(.startOver), held: pill.held(.startOver))
        if let probe = pill.thing?.probe.flatMap(f.game.state.probe), let kind = probe.seed {
            unfold.draw(at: x(.unfold), kind, can: f.build?.track != nil, held: pill.held(.unfold), time: f.time)
        } else { unfold.draw(at: x(.unfold), nil, can: false, held: 0, time: f.time) }
        guard pill.thing == .tide else {
            for chip in chips { chip.hide() }
            return
        }
        let game = f.game, load = game.load, pulse = f.flashes.chip > 0 ? 0.5 + 0.5 * sin(f.time * 7) : 0, stage = game.state.stage
        // What the last stage brought pulses.
        let new: CyclerPill.Button = stage == Cycler.builderStage ? .builder : stage == Cycler.heavyStage ? .dart : Cycler.seedStages(.gate).contains(stage) ? .seed(.gate) : .seed(.relay)
        func chip(_ chip: CyclerChip, _ button: CyclerPill.Button, chosen: Bool, home: Bool, face: Int = 0) {
            chip.draw(at: x(button), face: face, chosen: chosen, home: home, pressed: pill.down == button, fresh: new == button ? pulse : 0,
                      time: f.time, reducesMotion: isReduced)
        }
        chip(dart, .dart, chosen: game.chosen == nil, home: game.has(.light), face: load == .heavy ? 1 : 0)
        chip(relaySeed, .seed(.relay), chosen: game.chosen == .seed(.relay), home: game.has(.seed(.relay)))
        chip(gateSeed, .seed(.gate), chosen: game.chosen == .seed(.gate), home: game.has(.seed(.gate)))
        chip(builder, .builder, chosen: game.chosen == .builder, home: game.has(.builder))
        builder.call(calling, isLast: isLast, reducesMotion: isReduced)
    }

    private func drawFace(_ pill: CyclerPill, _ f: CyclerFrame, reducesMotion: Bool) {
        let state = f.game.state
        func show(_ face: SKNode, _ hue: Glow) {
            for other in [probe.node, seed.node, relay.node, gate.node, tide.node] where other.isHidden != (other !== face) { other.isHidden = other !== face }
            let edge = pill.isLong ? long.edge : short.edge
            edge.color = hues[hue.rawValue]
            edge.alpha = 0.6
        }
        // (one that has just gone leaves its last picture on the way out)
        switch pill.thing {
        case nil: break
        case .tide:
            probe.forget()
            show(tide.node, .sky)
            tide.draw(f, from: -pill.halfWidth)
        case let .probe(id):
            guard let p = state.probe(id) else { return }
            let hue = Glow.accent(of: p)
            show(p.isProbe ? probe.node : seed.node, hue)
            if p.isProbe { probe.draw(p, hues[hue.rawValue], f, reducesMotion: reducesMotion) }
            else {
                probe.forget()
                seed.draw(p, hues[hue.rawValue], f)
            }
        case let .station(id):
            guard let station = state.station(id) else { return }
            probe.forget()
            show(station.kind == .gate ? gate.node : relay.node, station.kind == .gate ? .cyan : .gold)
            if station.kind == .gate { gate.draw(station, f) } else { relay.draw(station, f) }
        }
    }
}

// MARK: - Painting

/// Pictures for the pill, painted round their middle, y down, in points.
@MainActor
private enum PillPaint {
    static let number = SKColor.rgb(255, 210, 122)

    /// Fine enough for any phone. (Its size is in points: what `centerRect`
    /// leaves alone is that size, not a part of the sprite's.)
    static func texture(_ width: Double, _ height: Double, _ paint: (CGContext) -> Void) -> SKTexture {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.opaque = false
        format.preferredRange = .standard
        return SKTexture(image: UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image {
            $0.cgContext.translateBy(x: width / 2, y: height / 2)
            paint($0.cgContext)
        })
    }

    static func sprite(_ width: Double, _ height: Double, z: Double, _ paint: (CGContext) -> Void) -> SKSpriteNode {
        let s = SKSpriteNode(texture: texture(width, height, paint))
        s.size = CGSize(width: width, height: height)
        s.zPosition = z
        s.colorBlendFactor = 1
        s.color = .white
        return s
    }

    /// A soft light, brightest in the middle, added to what is under it.
    static func halo(_ radius: Double) -> SKSpriteNode {
        let s = sprite(2 * radius, 2 * radius, z: 0.1) { g in
            let colors = [SKColor.white.cgColor, SKColor(white: 1, alpha: 0.55).cgColor, SKColor(white: 1, alpha: 0).cgColor]
            guard let fade = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 0.45, 1]) else { return }
            g.drawRadialGradient(fade, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: radius, options: [])
        }
        s.blendMode = .add
        return s
    }

    static func disc(_ radius: Double, _ color: SKColor) -> SKSpriteNode {
        let s = sprite(2 * radius + 4, 2 * radius + 4, z: 0.2) { g in
            g.setFillColor(SKColor.white.cgColor)
            g.fillEllipse(in: CGRect(x: -radius, y: -radius, width: 2 * radius, height: 2 * radius))
        }
        s.color = color
        return s
    }

    static func capsule(_ g: CGContext, _ width: Double, _ height: Double) {
        g.addPath(CGPath(roundedRect: CGRect(x: -width / 2, y: -height / 2, width: width, height: height),
                         cornerWidth: height / 2, cornerHeight: height / 2, transform: nil))
    }

    static func diamond(_ g: CGContext, _ r: Double) {
        g.addLines(between: [CGPoint(x: r, y: 0), CGPoint(x: 0, y: r), CGPoint(x: -r, y: 0), CGPoint(x: 0, y: -r)])
        g.closePath()
    }

    /// Nose along +x.
    static func dart(_ g: CGContext, long: Double, wide: Double) {
        g.addLines(between: [CGPoint(x: long, y: 0), CGPoint(x: -long * 0.75, y: wide), CGPoint(x: -long * 0.3, y: 0), CGPoint(x: -long * 0.75, y: -wide)])
        g.closePath()
    }

    static func chipDart(_ g: CGContext, heavy: Bool, _ edge: SKColor) {
        g.setFillColor((heavy ? SKColor.rgb(255, 241, 207) : .rgb(246, 252, 255)).cgColor)
        g.setStrokeColor(edge.cgColor)
        g.setLineWidth(1.5)
        g.setLineJoin(.round)
        g.translateBy(x: 0, y: 1)
        g.rotate(by: -.pi / 2)
        dart(g, long: heavy ? 10.5 : 8, wide: heavy ? 6.8 : 5)
        g.drawPath(using: .fillStroke)
    }
}

/// A whole number. Its picture is made again only when it changes, and not on
/// every frame while it runs.
@MainActor
private final class PillNumber {
    let node = SKLabelNode(fontNamed: "Menlo-Bold")
    private var shown = -1, changed = -1.0

    static func count(in node: SKNode) -> Int { node.children.count { $0 is SKLabelNode } }

    init(_ size: Double, x: Double, y: Double) {
        node.fontSize = size
        node.fontColor = PillPaint.number
        node.horizontalAlignmentMode = .left
        node.verticalAlignmentMode = .center
        node.position = CGPoint(x: x, y: y)
        node.zPosition = 0.2
    }

    func show(_ value: Double, time: Double) {
        let whole = Int(showing: value)
        guard whole != shown, shown < 0 || abs(time - changed) > 0.1 else { return }
        shown = whole
        changed = time
        node.text = String(whole)
    }
}

/// A bar in its well.
@MainActor
private final class PillBar {
    static let height = 7.0
    let node = SKNode()
    private let width: Double
    private let filling: SKSpriteNode

    init(x: Double, y: Double, width: Double) {
        self.width = width
        let h = Self.height
        let well = PillPaint.sprite(width + 2, h + 2, z: 0.1) { g in
            g.setFillColor(SKColor(white: 1, alpha: 0.09).cgColor)
            PillPaint.capsule(g, width, h)
            g.fillPath()
        }
        well.position = CGPoint(x: width / 2, y: 0)
        filling = PillPaint.sprite(h * 3, h, z: 0.2) { g in
            g.setFillColor(SKColor.white.cgColor)
            PillPaint.capsule(g, h * 3, h)
            g.fillPath()
        }
        // Its round ends stay round.
        filling.centerRect = CGRect(x: 0.4, y: 0, width: 0.2, height: 1)
        filling.anchorPoint = CGPoint(x: 0, y: 0.5)
        node.position = CGPoint(x: x, y: y)
        node.addChild(well)
        node.addChild(filling)
    }

    func fill(_ part: Double, _ color: SKColor) {
        filling.isHidden = part <= 0.01
        filling.color = color
        filling.size = CGSize(width: max(Self.height, width * min(1, part)), height: Self.height)
    }
}

// MARK: - What is between the buttons

/// Where the bars of a probe's and a seed's pill begin.
private let barFrom = -62.0

@MainActor
private final class ProbeFace {
    let node = SKNode()
    private let dart: MarkPool, pips: [SKSpriteNode]
    private let cargo = PillBar(x: barFrom, y: 8, width: ProbeFace.barWidth), fuel = PillBar(x: barFrom, y: -8, width: ProbeFace.barWidth)
    private let overdrive: SKSpriteNode
    private let chevrons: [SKSpriteNode], glint: SKSpriteNode
    private var rank = CyclerRankLight()
    private let full: SKTexture, hollow: SKTexture
    private static let barWidth = 74.0
    /// The most pips there is room for.
    private static let mostPips = 5
    /// Belt ore is a dull gold, the outer ring's brighter, trojan and comet dust white-hot.
    private let ores = (0...16).map { i in SKColor.rgb(255, 176 + 70 * Double(i) / 16, 70 + 170 * Double(i) / 16) }
    private let gold = PillPaint.number, tuned = SKColor.rgb(255, 243, 208), faint = SKColor.rgb(255, 220, 150)

    init(_ textures: CyclerTextures) {
        let wide = Self.barWidth
        overdrive = PillPaint.sprite(wide + 8, 15, z: 0.3) { g in
            g.setStrokeColor(SKColor.rgb(125, 243, 255).cgColor)
            g.setLineWidth(1.2)
            PillPaint.capsule(g, wide + 4, 11)
            g.strokePath()
        }
        overdrive.position = CGPoint(x: barFrom + wide / 2, y: 8)
        full = PillPaint.texture(12, 12) { g in
            g.setFillColor(SKColor.white.cgColor)
            PillPaint.diamond(g, 4)
            g.fillPath()
        }
        hollow = PillPaint.texture(12, 12) { g in
            g.setStrokeColor(SKColor.white.cgColor)
            g.setLineWidth(1)
            PillPaint.diamond(g, 4)
            g.strokePath()
        }
        pips = (0..<Self.mostPips).map { [hollow] i in
            let s = SKSpriteNode(texture: hollow)
            s.size = CGSize(width: 12, height: 12)
            s.position = CGPoint(x: barFrom + wide + 14 + 11 * Double(i), y: 8)
            s.zPosition = 0.2
            s.colorBlendFactor = 1
            return s
        }
        // Stacked from the bottom up, where the bars end.
        let chevron = PillPaint.texture(14, 8) { g in
            g.setStrokeColor(SKColor.white.cgColor)
            g.setLineWidth(1.8)
            g.setLineCap(.round)
            g.setLineJoin(.round)
            g.addLines(between: [CGPoint(x: -5, y: 2), CGPoint(x: 0, y: -2), CGPoint(x: 5, y: 2)])
            g.strokePath()
        }
        chevrons = (0..<CyclerRank.marks.count).map { i in
            let s = SKSpriteNode(texture: chevron)
            s.size = CGSize(width: 14, height: 8)
            s.position = CGPoint(x: barFrom + wide + 16, y: -14 + 5 * Double(i))
            s.zPosition = 0.2
            s.colorBlendFactor = 1
            s.color = PillPaint.number
            s.isHidden = true
            return s
        }
        glint = PillPaint.disc(5, .rgb(255, 243, 208))
        glint.blendMode = .add
        glint.zPosition = 0.3
        glint.isHidden = true
        dart = MarkPool(1, textures, z: 0.2)
        for child in [cargo.node, fuel.node, overdrive, glint, dart.node] + pips + chevrons { node.addChild(child) }
        node.isHidden = true
    }

    var shownChevrons: (count: Int, newest: Double) {
        let shown = chevrons.filter { !$0.isHidden }
        return (shown.count, shown.last.map { Double($0.alpha) } ?? 0)
    }

    /// Its face is off the pill: the next one seen is just there.
    func forget() { rank = CyclerRankLight() }

    func draw(_ probe: Probe, _ hue: SKColor, _ f: CyclerFrame, reducesMotion: Bool) {
        let c = f.game.state.config
        dart.begin()
        dart.mark(.dart(probe), Vec2(barFrom - 14, -1), angle: .pi / 2, size: probe.heavy ? 0.92 : 1.07, 1)
        dart.end()

        let grade = probe.cargo > 0.01 ? probe.worth / probe.cargo : 0, rich = max(0, min(1, (grade - 1) / 5))
        cargo.fill(probe.cargo / probe.hold(c), ores[Int(showing: rich * 16, in: 0...16)])
        let left = probe.fuel / probe.tank(c)
        fuel.fill(left, left < CyclerReticle.low ? CyclerReticle.lowFuel : hue)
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
        show(CyclerRank.of(probe.brought), of: probe.id, time: f.time, reducesMotion: reducesMotion)
    }

    private func show(_ count: Int, of id: BodyID, time: Double, reducesMotion: Bool) {
        let (old, rising) = rank.frame(id, rank: count, time: time, reducesMotion: reducesMotion)
        let eased = rising * rising * (3 - 2 * rising)
        for (i, chevron) in chevrons.enumerated() {
            chevron.isHidden = i >= count
            let part = i < old ? 1 : eased
            chevron.alpha = part
            chevron.setScale(1 + 0.6 * (1 - part))
        }
        // The glint comes and goes over the top one as it lands.
        let isGlinting = count > old && rising < 1
        glint.isHidden = !isGlinting
        if isGlinting {
            glint.position = chevrons[count - 1].position
            glint.alpha = 0.8 * sin(.pi * rising)
            glint.setScale(0.6 + 0.9 * rising)
        }
    }
}

/// A seed's, and the builder's.
@MainActor
private final class SeedFace {
    let node = SKNode()
    private let mark: MarkPool, fuel = PillBar(x: barFrom, y: 0, width: 58)

    init(_ textures: CyclerTextures) {
        mark = MarkPool(1, textures, z: 0.2)
        node.addChild(mark.node)
        node.addChild(fuel.node)
        node.isHidden = true
    }

    func draw(_ probe: Probe, _ hue: SKColor, _ f: CyclerFrame) {
        mark.begin()
        if let kind = probe.seed { mark.mark(.seed(kind), Vec2(barFrom - 14, 0), angle: -f.time * 0.6, size: 8 / CyclerTextures.diamondRadius, 1) }
        else { mark.mark(.builder, Vec2(barFrom - 16, 0), angle: f.time * 0.11, size: 14 / CyclerTextures.diamondRadius, color: CyclerRingsView.color, 1) }
        mark.end()
        let left = probe.fuel / probe.tank(f.game.state.config)
        fuel.fill(left, left < CyclerReticle.low ? CyclerReticle.lowFuel : hue)
    }
}

@MainActor
private final class RelayFace {
    let node = SKNode()
    private let buoy: MarkPool, sent = PillNumber(15, x: barFrom + 8, y: -1)

    init(_ textures: CyclerTextures) {
        buoy = MarkPool(2, textures, z: 0.2)
        node.addChild(buoy.node)
        node.addChild(sent.node)
        node.isHidden = true
    }

    func draw(_ station: Station, _ f: CyclerFrame) {
        buoy.begin()
        CyclerStations.buoy(buoy, at: Vec2(barFrom - 12, 0), radius: 8, turn: f.time * 0.7)
        buoy.end()
        sent.show(station.relayed, time: f.time)
    }
}

/// Which way a gate pushes: straight ahead, the way the gate itself goes, is up.
@MainActor
private final class GateFace {
    let node = SKNode()
    private let arrow: SKSpriteNode, chevrons: [SKSpriteNode]
    private static let middle = barFrom + 8

    init() {
        let dial = PillPaint.sprite(46, 46, z: 0.1) { g in
            g.setStrokeColor(SKColor.rgb(159, 246, 255, 0.35).cgColor)
            g.setLineWidth(1.2)
            g.strokeEllipse(in: CGRect(x: -17, y: -17, width: 34, height: 34))
            for q in 0..<4 {
                let a = Double(q) * .pi / 2
                g.move(to: CGPoint(x: 17 * cos(a), y: 17 * sin(a)))
                g.addLine(to: CGPoint(x: 21 * cos(a), y: 21 * sin(a)))
            }
            g.strokePath()
        }
        arrow = PillPaint.sprite(32, 32, z: 0.2) { g in
            g.setStrokeColor(SKColor.rgb(191, 248, 255).cgColor)
            g.setFillColor(SKColor.rgb(191, 248, 255).cgColor)
            g.setLineWidth(2.2)
            g.setLineCap(.round)
            g.move(to: CGPoint(x: -9, y: 0))
            g.addLine(to: CGPoint(x: 7, y: 0))
            g.strokePath()
            g.addLines(between: [CGPoint(x: 13, y: 0), CGPoint(x: 5, y: 5), CGPoint(x: 5, y: -5)])
            g.fillPath()
        }
        // (a pull anywhere turns it: three small chevrons say so)
        chevrons = (0..<3).map { _ in
            PillPaint.sprite(12, 16, z: 0.2) { g in
                g.setStrokeColor(SKColor.rgb(191, 248, 255, 0.5).cgColor)
                g.setLineWidth(1.5)
                g.setLineCap(.round)
                g.setLineJoin(.round)
                g.addLines(between: [CGPoint(x: -3, y: -5), CGPoint(x: 2, y: 0), CGPoint(x: -3, y: 5)])
                g.strokePath()
            }
        }
        dial.position.x = Self.middle
        arrow.position.x = Self.middle
        for child in [dial, arrow] + chevrons { node.addChild(child) }
        node.isHidden = true
    }

    func draw(_ station: Station, _ f: CyclerFrame) {
        arrow.zRotation = .pi / 2 + station.turn
        for (q, chevron) in chevrons.enumerated() {
            let n = Double(q)
            chevron.position.x = Self.middle + 36 + 9 * n + 2 * sin(f.time * 3 - n)
        }
    }
}

@MainActor
private final class TideFace {
    let node = SKNode()
    private let flow = PillNumber(15, x: TideFace.inset, y: 7), bar = PillBar(x: TideFace.inset, y: -11, width: 44)
    /// From the pill's left end.
    private static let inset = 50.0

    init() {
        node.addChild(flow.node)
        node.addChild(bar.node)
        node.isHidden = true
    }

    /// What Tide is taking in a minute: the only place it is a number.
    func draw(_ f: CyclerFrame, from left: Double) {
        node.position.x = left
        flow.show(f.flow.rate, time: f.time)
        bar.fill(f.flow.part, PillPaint.number)
    }
}

// MARK: - Buttons

/// One that acts when held: a ring closes round it meanwhile.
@MainActor
private final class HoldButton {
    let node = SKNode()
    private let disc: SKSpriteNode, ring: CircleNode, closing: CircleNode

    init(disc color: SKColor, ring line: SKColor, _ glyph: (CGContext) -> Void) {
        disc = PillPaint.disc(CyclerPill.disc, color)
        ring = CircleNode(line, width: 2.4, z: 0.4)
        closing = CircleNode(line, width: 3, z: 0.5)
        for c in [ring, closing] { c.node.blendMode = .alpha }
        for child in [disc, PillPaint.sprite(44, 44, z: 0.3, glyph), ring.node, closing.node] { node.addChild(child) }
        ring.show(.zero, radius: CyclerPill.disc, alpha: 0.3)
    }

    /// `x`: nil if the pill hasn't got it.
    func draw(at x: Double?, held: Double) {
        node.isHidden = x == nil
        guard let x else { return }
        node.position.x = x
        disc.alpha = 0.1 + 0.25 * held
        if held > 0.004 { closing.show(.zero, radius: CyclerPill.disc, .part(held)) } else { closing.hide() }
    }
}

/// The biggest thing on the pill: a diamond opening into a ring. Dim where the seed can't settle.
@MainActor
private final class UnfoldButton {
    let node = SKNode()
    private let disc: SKSpriteNode, diamond: SKSpriteNode, rays: SKSpriteNode
    private let ring: CircleNode, closing: CircleNode
    private let gold = SKColor.rgb(255, 208, 120), cyan = SKColor.rgb(125, 243, 255)
    private let warm = SKColor.rgb(255, 241, 207), cool = SKColor.rgb(233, 253, 255)
    private static let glyph = 40.0

    init() {
        disc = PillPaint.disc(CyclerPill.bigDisc, .white)
        ring = CircleNode(.white, width: 2, z: 0.4)
        closing = CircleNode(.white, width: 3.4, z: 0.5)
        for c in [ring, closing] { c.node.blendMode = .alpha }
        diamond = PillPaint.sprite(Self.glyph, Self.glyph, z: 0.3) { g in
            g.setStrokeColor(SKColor.white.cgColor)
            g.setLineWidth(2.6)
            g.setLineJoin(.round)
            PillPaint.diamond(g, 9)
            g.strokePath()
        }
        rays = PillPaint.sprite(Self.glyph, Self.glyph, z: 0.3) { g in
            g.setStrokeColor(SKColor.white.cgColor)
            g.setLineWidth(1.4)
            g.setLineCap(.round)
            for q in 0..<4 {
                let a = Double(q) * .pi / 2 + .pi / 4
                g.move(to: CGPoint(x: 11 * cos(a), y: 11 * sin(a)))
                g.addLine(to: CGPoint(x: 15.5 * cos(a), y: 15.5 * sin(a)))
            }
            g.strokePath()
        }
        for child in [disc, diamond, rays, ring.node, closing.node] { node.addChild(child) }
    }

    /// `x`: nil if the pill hasn't got it. `kind`: nil leaves its last picture.
    func draw(at x: Double?, _ kind: SeedKind?, can: Bool, held: Double, time: Double) {
        node.isHidden = x == nil
        guard let x, let kind else { return }
        let line = kind == .gate ? cyan : gold, face = kind == .gate ? cool : warm, breath = can ? 0.5 + 0.5 * sin(time * 3.4) : 0
        node.position.x = x
        node.alpha = can ? 1 : 0.4
        disc.color = line
        disc.alpha = 0.14 + 0.1 * breath + 0.3 * held
        ring.tint(line)
        ring.show(.zero, radius: CyclerPill.bigDisc, alpha: 0.45 + 0.3 * breath)
        diamond.color = face
        diamond.setScale((6.5 + 5 * held) / 9)
        diamond.zRotation = -.pi / 2 * held
        rays.color = face
        rays.setScale(1 + 0.04 * breath + 0.33 * held)
        closing.tint(line)
        if held > 0.004 { closing.show(.zero, radius: CyclerPill.bigDisc, .part(held)) } else { closing.hide() }
    }
}

/// One of the things Tide can fling. One with nothing at home is dim, chosen
/// or not. The chosen one is lit while it is at home, and keeps a thin ring
/// while it isn't; a new one pulses.
@MainActor
final class CyclerChip {
    let node = SKNode()
    private let disc: SKSpriteNode, ring: CircleNode, thick: CircleNode
    private let faces: [(color: SKColor, glyph: SKSpriteNode)]
    private var light = CyclerChipLight()
    /// The light round one that is calling: the builder's, when it is ready.
    private lazy var halo: SKSpriteNode = {
        let s = PillPaint.halo(CyclerPill.disc * 2)
        s.zPosition = 0.1
        node.addChild(s)
        return s
    }()
    private(set) var calling = 0.0
    /// The last builder's light (made once: `Glow.color` is a new colour each time).
    private static let lastHue = Glow.sky.color
    /// Tests: how bright the light round it is, and its colour.
    var glow: (alpha: Double, color: SKColor) { calling > 0 ? (halo.alpha, halo.color) : (0, .clear) }

    /// What is drawn: how bright the whole chip is, its disc, and its thin and thick rings (0 if hidden).
    var look: (chip: Double, disc: Double, thin: Double, thick: Double) {
        (node.alpha, disc.alpha, ring.node.isHidden ? 0 : ring.node.alpha, thick.node.isHidden ? 0 : thick.node.alpha)
    }

    init(_ faces: [(SKColor, (CGContext) -> Void)]) {
        disc = PillPaint.disc(CyclerPill.disc, faces[0].0)
        ring = CircleNode(faces[0].0, width: 1.2, z: 0.4)
        thick = CircleNode(faces[0].0, width: 2.2, z: 0.4)
        self.faces = faces.map { color, paint in (color, PillPaint.sprite(44, 44, z: 0.3, paint)) }
        for c in [ring, thick] {
            c.node.blendMode = .alpha
            c.show(.zero, radius: CyclerPill.disc)
            node.addChild(c.node)
        }
        node.addChild(disc)
        for face in self.faces { node.addChild(face.glyph) }
    }

    /// Over what `draw` has drawn: `strength` 0...1. It swells with each beat unless motion is reduced.
    func call(_ strength: Double, isLast: Bool, reducesMotion: Bool) {
        let strength = node.isHidden ? 0 : strength
        guard strength > 0 || calling > 0 else { return }
        calling = strength
        halo.isHidden = strength <= 0
        halo.alpha = strength
        halo.color = isLast ? Self.lastHue : CyclerRingsView.color
        halo.setScale(reducesMotion ? 1 : 0.75 + 0.45 * strength)
        guard strength > 0 else { return }
        disc.alpha = max(disc.alpha, 0.5 * strength)
        thick.node.isHidden = false
        thick.node.alpha = max(thick.node.alpha, strength)
        thick.node.setScale(reducesMotion ? 1.15 : 1 + 0.3 * strength)
    }

    func hide() {
        calling = 0
        if halo.parent != nil { halo.isHidden = true }
        light = CyclerChipLight()
        if !node.isHidden { node.isHidden = true }
    }

    /// `x`: nil if the pill hasn't got it. `home`: there is one to fling. `time`: the game's.
    func draw(at x: Double?, face: Int, chosen: Bool, home: Bool, pressed: Bool, fresh: Double, time: Double, reducesMotion: Bool) {
        guard let x else { return hide() }
        node.isHidden = false
        node.position.x = x
        let ready = light.frame(home: home, time: time, reducesMotion: reducesMotion)
        node.alpha = 0.4 + 0.6 * ready
        for (k, each) in faces.enumerated() { each.glyph.isHidden = k != face }
        disc.color = faces[face].color
        let resting = pressed ? 0.18 : 0.06 + 0.12 * fresh
        disc.alpha = chosen ? resting + (0.26 - resting) * ready : resting
        // The chosen one's thin ring gives way to the thick one as it comes ready.
        for (c, alpha) in [(ring, chosen ? 0.95 * (1 - ready) : 0.3 + 0.6 * fresh), (thick, chosen ? 0.95 * ready : 0)] {
            c.node.isHidden = alpha <= 0
            c.tint(faces[face].color)
            c.node.alpha = alpha
            c.node.setScale(1 + 0.15 * fresh)
        }
    }
}
