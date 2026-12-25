import CyclerCore
import SpriteKit
import UIKit

/// The hues of cycler's light (web/src/app/particles.ts, `Glow`).
enum Glow: Int, CaseIterable, Sendable {
    case gold, cyan, violet, crimson, white, blue, amber, mint, sky, peri, rose

    var rgb: (Double, Double, Double) {
        switch self {
        case .gold: (255, 200, 96)
        case .cyan: (110, 236, 255)
        case .violet: (190, 150, 255)
        case .crimson: (255, 84, 72)
        case .white: (235, 245, 255)
        case .blue: (86, 150, 255)
        case .amber: (255, 140, 70)
        case .mint: (120, 255, 190)
        case .sky: (110, 170, 255)
        case .peri: (168, 150, 255)
        case .rose: (255, 150, 196)
        }
    }

    /// Makes a new one each time: keep it.
    var color: SKColor { SKColor.rgb(rgb.0, rgb.1, rgb.2) }

    /// Light probes take these in turn, so a loop can be told from another at a glance.
    /// Heavy ones are gold; a seed is the colour of what it unfolds into; the builder's edges catch the star's light.
    static let accents: [Glow] = [.cyan, .mint, .sky, .peri, .rose]
    static func accent(of probe: Probe) -> Glow {
        probe.seed == .gate ? .cyan : probe.heavy || !probe.isProbe ? .gold : accents[probe.id.rawValue % accents.count]
    }
    /// By the worth of a rock's ore.
    static func grade(_ grade: Double) -> Glow {
        grade >= 6 ? .white : grade >= 5 ? .violet : grade >= 3 ? .cyan : .gold
    }
}

extension SKColor {
    /// sRGB, 0...255.
    static func rgb(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> SKColor {
        SKColor(red: r / 255, green: g / 255, blue: b / 255, alpha: a)
    }
}

/// Cycler's pictures, painted once when the scene is made (`toydraw.ts`,
/// `particles.ts`). Small ones share a sheet, so everything stamped from it is
/// one draw. Images are painted y down; SpriteKit shows them the same way up.
@MainActor
struct CyclerTextures {
    typealias Stop = (at: Double, color: SKColor)

    /// A soft round light in each hue, by `Glow.rawValue`; then the glint.
    let glows: [SKTexture]
    var glint: SKTexture { glows[Glow.allCases.count] }
    /// A line's cross-section: a bright core in a faint skirt `ribbonSpread` times as wide.
    let ribbon: SKTexture
    static let ribbonSpread = 4.0
    /// Its ends fade over this many points, so that two pieces overlapping by as
    /// much add up to one: a bend shows neither a gap nor a bead of doubled light.
    static let ribbonFade = 1.5
    /// The part of the ribbon between the fades, the only part that stretches.
    static let ribbonMiddle = CGRect(x: ribbonFade / ribbonLength, y: 0, width: 1 - 2 * ribbonFade / ribbonLength, height: 1)
    private static let ribbonLength = 4.0
    /// A plain anti-aliased line, `solidSpread` times as wide as it looks.
    let solid: SKTexture
    static let solidSpread = 1.5
    /// Things with edges, by `Mark.rawValue`.
    let marks: [SKTexture]
    /// What a mark's square stands for, points.
    static let markSize = 32.0
    /// Each rock's own stone.
    let stones: [SKTexture]
    /// A stone's square is this many times its drawn radius across.
    static let stoneSpread = 2.6
    /// Rings from thick to hair-thin.
    let rings: [Ring]
    /// The builder's body, and the star's light on it from +x. Half as big again as it is, across.
    let builder: SKTexture, builderLight: SKTexture
    static let builderSpread = 1.2
    /// What a converted planet sits in, lit from +x: this many times the planet's radius to its corners.
    let plate: SKTexture
    static let plateSpread = 1.75
    /// White, for a shader to paint on.
    let blank: SKTexture

    enum Mark: Int, CaseIterable {
        case dartCyan, dartMint, dartSky, dartPeri, dartRose, dartHeavy
        /// An open diamond: a pass home. A crash. A disc and an arrowhead, white, to be tinted.
        case bead, burst, disc, head
        /// Seeds in flight. An open diamond and a chevron pointing along +x, white, to be tinted.
        case seedRelay, seedGate, diamond, chevron
        /// The builder, small: eight sides and the folds across them, white, to be tinted.
        case builder

        static func dart(_ probe: Probe) -> Mark {
            probe.heavy ? .dartHeavy : Mark(rawValue: probe.id.rawValue % Glow.accents.count) ?? .dartCyan
        }

        static func seed(_ kind: SeedKind) -> Mark { kind == .gate ? .seedGate : .seedRelay }
    }
    /// How far the corners of a diamond mark, a seed's too, are from its middle, and the ends of a chevron from its tip.
    static let diamondRadius = 9.0, chevronReach = 8.0

    struct Ring {
        let texture: SKTexture
        /// Line width over ring radius.
        let thickness: Double
        /// Half the picture's side over ring radius.
        let spread: Double
    }

    /// `rocks`: those of the game it is for, each with a stone of its own.
    init(rocks: [Rock]) {
        glows = Self.sheet(side: 512, columns: 4, count: Glow.allCases.count + 1, mipmaps: true) { k, g, r in
            guard let glow = Glow(rawValue: k) else { return Self.paintGlint(g, r) }
            let (red, green, blue) = glow.rgb
            Self.radial(g, radius: r, [
                (0, .rgb(min(255, red + 90), min(255, green + 90), min(255, blue + 90))),
                (0.14, .rgb(red, green, blue, 0.75)), (0.42, .rgb(red, green, blue, 0.2)), (1, .rgb(red, green, blue, 0)),
            ])
        }
        ribbon = Self.crossSection(height: 64, length: Self.ribbonLength, fade: Self.ribbonFade) { v in
            let core = 1 / Self.ribbonSpread, edge = 0.09
            let a = min(1, max(0, (core - v) / edge + 0.5))
            // (0.18 of the core just outside it, easing to nothing at the edge)
            return max(a, 0.18 * min(1, (1 - v) * 2.2))
        }
        solid = Self.crossSection(height: 24) { v in min(1, max(0, (1 / Self.solidSpread - v) / 0.25 + 0.5)) }
        marks = Self.sheet(side: 384, columns: 4, count: Mark.allCases.count, mipmaps: false) { k, g, r in
            g.scaleBy(x: r / (Self.markSize / 2), y: r / (Self.markSize / 2))
            Self.paint(Mark(rawValue: k)!, g)
        }
        stones = Self.sheet(side: 1024, columns: max(10, Int(Double(rocks.count).squareRoot().rounded(.up))), count: rocks.count, mipmaps: true) { k, g, r in
            Self.paintStone(k, grade: rocks[k].grade, g, r * 2 / Self.stoneSpread)
        }
        // Each √2 finer than the last; the finest is 1/128 of its radius.
        rings = (0..<12).map { k in
            let t = pow(2, -1.5 - Double(k) / 2), spread = 1 + 3.2 * t
            let side = min(640, max(64, 4.5 / t * spread))
            let texture = Self.bake(side) { g in
                let radius = side / 2 / spread
                g.translateBy(x: side / 2, y: side / 2)
                let ring = CGRect(x: -radius, y: -radius, width: 2 * radius, height: 2 * radius)
                for (width, alpha) in [(5.5, 0.07), (3.5, 0.1), (1, 1)] {
                    g.setStrokeColor(SKColor(white: 1, alpha: alpha).cgColor)
                    g.setLineWidth(width * t * radius)
                    g.strokeEllipse(in: ring)
                }
            }
            return Ring(texture: texture, thickness: t, spread: spread)
        }
        builder = Self.bake(384, mipmaps: true) { g in
            g.translateBy(x: 192, y: 192)
            Self.paintBuilder(g, 192 / Self.builderSpread)
        }
        builderLight = Self.bake(384, mipmaps: true) { g in
            g.translateBy(x: 192, y: 192)
            Self.paintBuilderLight(g, 192 / Self.builderSpread)
        }
        plate = Self.bake(256, mipmaps: true) { g in
            g.translateBy(x: 128, y: 128)
            Self.paintPlate(g, 122)
        }
        blank = Self.bake(4) { g in
            g.setFillColor(SKColor.white.cgColor)
            g.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        }
    }

    // MARK: Painting

    /// A square picture of `side` pixels.
    static func bake(_ side: Double, mipmaps: Bool = false, _ paint: (CGContext) -> Void) -> SKTexture {
        bake(width: side, height: side, mipmaps: mipmaps, paint)
    }

    static func bake(width: Double, height: Double, mipmaps: Bool = false, _ paint: (CGContext) -> Void) -> SKTexture {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        format.preferredRange = .standard
        let size = CGSize(width: width.rounded(), height: height.rounded())
        let image = UIGraphicsImageRenderer(size: size, format: format).image { paint($0.cgContext) }
        let texture = SKTexture(image: image)
        texture.usesMipmaps = mipmaps
        return texture
    }

    /// `count` pictures side by side in one. `paint(k, g, r)` paints the k-th
    /// round the origin, inside a square 2r across.
    private static func sheet(side: Double, columns: Int, count: Int, mipmaps: Bool,
                              _ paint: (Int, CGContext, Double) -> Void) -> [SKTexture] {
        let cell = side / Double(columns)
        let whole = bake(side, mipmaps: mipmaps) { g in
            for k in 0..<count {
                g.saveGState()
                let x = Double(k % columns) * cell, y = Double(k / columns) * cell
                g.clip(to: CGRect(x: x, y: y, width: cell, height: cell))
                g.translateBy(x: x + cell / 2, y: y + cell / 2)
                paint(k, g, cell / 2)
                g.restoreGState()
            }
        }
        let part = 1 / Double(columns)
        return (0..<count).map { k in
            SKTexture(rect: CGRect(x: Double(k % columns) * part, y: 1 - Double(k / columns + 1) * part, width: part, height: part), in: whole)
        }
    }

    /// A strip to be stretched along x, white, `alpha(v)` at v (0 the middle, 1 the edge) across.
    /// `length` and the `fade` at each end are in points; `height` is in pixels.
    private static func crossSection(height: Double, length: Double = 4, fade: Double = 0, _ alpha: (Double) -> Double) -> SKTexture {
        let fine = 8.0, format = UIGraphicsImageRendererFormat()
        format.scale = fine
        format.opaque = false
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(size: CGSize(width: length, height: height / fine), format: format).image { context in
            for x in 0..<Int(length * fine) {
                let along = (Double(x) + 0.5) / fine, end = min(along, length - along)
                let ramp = fade > 0 ? min(1, end / fade) : 1
                for y in 0..<Int(height) {
                    let v = abs((Double(y) + 0.5) / height * 2 - 1)
                    context.cgContext.setFillColor(SKColor(white: 1, alpha: ramp * alpha(v)).cgColor)
                    context.cgContext.fill(CGRect(x: Double(x) / fine, y: Double(y) / fine, width: 1 / fine, height: 1 / fine))
                }
            }
        }
        return SKTexture(image: image)
    }

    static func gradient(_ stops: [Stop]) -> CGGradient {
        CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: stops.map(\.color.cgColor) as CFArray,
                   locations: stops.map { CGFloat($0.at) })!
    }

    static func radial(_ g: CGContext, at c: CGPoint = .zero, from inner: Double = 0, radius: Double, _ stops: [Stop]) {
        g.drawRadialGradient(gradient(stops), startCenter: c, startRadius: inner, endCenter: c, endRadius: radius, options: [])
    }

    /// A four-point glint, as off a facet.
    private static func paintGlint(_ g: CGContext, _ r: Double) {
        g.setBlendMode(.plusLighter)
        let light = gradient([(0, SKColor(white: 1, alpha: 0)), (0.5, SKColor(white: 1, alpha: 0.95)), (1, SKColor(white: 1, alpha: 0))])
        for turn in [0, Double.pi / 2] {
            g.saveGState()
            g.rotate(by: turn)
            g.move(to: CGPoint(x: -r, y: 0))
            g.addQuadCurve(to: CGPoint(x: r, y: 0), control: CGPoint(x: 0, y: -r * 0.07))
            g.addQuadCurve(to: CGPoint(x: -r, y: 0), control: CGPoint(x: 0, y: r * 0.07))
            g.clip()
            g.drawLinearGradient(light, start: CGPoint(x: -r, y: 0), end: CGPoint(x: r, y: 0), options: [])
            g.restoreGState()
        }
    }

    /// In points; things with a direction point along +x.
    private static func paint(_ mark: Mark, _ g: CGContext) {
        g.setLineJoin(.round)
        g.setLineCap(.round)
        switch mark {
        case .dartCyan, .dartMint, .dartSky, .dartPeri, .dartRose, .dartHeavy:
            let heavy = mark == .dartHeavy, big = heavy ? 1.45 : 1.0, long = 7.5 * big, wide = 4.6 * big
            let (r, gr, b) = (heavy ? Glow.gold : Glow.accents[mark.rawValue]).rgb
            g.setFillColor((heavy ? SKColor.rgb(255, 241, 207) : .rgb(246, 252, 255)).cgColor)
            g.setStrokeColor(SKColor.rgb(r, gr, b).cgColor)
            g.setLineWidth(1.4)
            g.addLines(between: [CGPoint(x: long, y: 0), CGPoint(x: -long * 0.75, y: wide),
                                 CGPoint(x: -long * 0.3, y: 0), CGPoint(x: -long * 0.75, y: -wide)])
            g.closePath()
            g.drawPath(using: .fillStroke)
        case .bead:
            g.setStrokeColor(SKColor.rgb(216, 251, 255).cgColor)
            g.setLineWidth(1.8)
            g.addLines(between: [CGPoint(x: 0, y: -7), CGPoint(x: 7, y: 0), CGPoint(x: 0, y: 7), CGPoint(x: -7, y: 0)])
            g.closePath()
            g.strokePath()
        case .burst:
            g.setStrokeColor(SKColor.rgb(255, 138, 120).cgColor)
            g.setLineWidth(2)
            for q in 0..<8 {
                let a = Double(q) * .pi / 4, far = q % 2 == 0 ? 13.0 : 9.0
                g.move(to: CGPoint(x: 5 * cos(a), y: 5 * sin(a)))
                g.addLine(to: CGPoint(x: far * cos(a), y: far * sin(a)))
            }
            g.strokePath()
        case .disc:
            g.setFillColor(SKColor.white.cgColor)
            g.fillEllipse(in: CGRect(x: -14, y: -14, width: 28, height: 28))
        case .head:
            g.setFillColor(SKColor.white.cgColor)
            g.addLines(between: [CGPoint(x: 14, y: 0), CGPoint(x: -14, y: 15.4), CGPoint(x: -14, y: -15.4)])
            g.fillPath()
        case .seedRelay, .seedGate, .diamond:
            let r = diamondRadius
            g.addLines(between: [CGPoint(x: r, y: 0), CGPoint(x: 0, y: r), CGPoint(x: -r, y: 0), CGPoint(x: 0, y: -r)])
            g.closePath()
            g.setLineWidth(1.8)
            guard mark != .diamond else {
                g.setStrokeColor(SKColor.white.cgColor)
                return g.strokePath()
            }
            let (red, green, blue) = (mark == .seedGate ? Glow.cyan : .gold).rgb
            g.setFillColor((mark == .seedGate ? SKColor.rgb(233, 253, 255) : .rgb(255, 241, 207)).cgColor)
            g.setStrokeColor(SKColor.rgb(red, green, blue).cgColor)
            g.drawPath(using: .fillStroke)
        case .chevron:
            let h = chevronReach
            g.setStrokeColor(SKColor.white.cgColor)
            g.setLineWidth(2.2)
            g.addLines(between: [CGPoint(x: -h, y: -h), .zero, CGPoint(x: -h, y: h)])
            g.strokePath()
        case .builder:
            g.setStrokeColor(SKColor.white.cgColor)
            paintBuilderGlyph(g, diamondRadius)
        }
    }

    /// The corners of the builder: eight, not quite even.
    private static func builderCorners(_ r: Double) -> [CGPoint] {
        let far = [1, 0.93, 1, 0.95, 0.98, 0.92, 1, 0.95]
        return far.indices.map { i in
            let a = Double(i) * .pi / 4 + (i % 2 == 0 ? 0 : 0.07)
            return CGPoint(x: r * far[i] * cos(a), y: r * far[i] * sin(a))
        }
    }

    /// Its outline and folds, in whatever colour is set. Also the picture on its chip and its pill.
    static func paintBuilderGlyph(_ g: CGContext, _ r: Double) {
        let corners = builderCorners(r)
        g.setLineJoin(.round)
        g.setLineWidth(r * 0.17)
        g.addLines(between: corners)
        g.closePath()
        g.strokePath()
        g.setLineWidth(r * 0.11)
        for (a, b) in [(0, 3), (3, 6), (6, 1), (4, 7)] { g.strokeLineSegments(between: [corners[a], corners[b]]) }
    }

    /// A dark body the size of a planet: facets round a flat face, each its own shade, some of
    /// them cells of panel; and the edges of the panels folded against it, thin and warm.
    private static func paintBuilder(_ g: CGContext, _ r: Double) {
        let corners = builderCorners(r), n = corners.count
        let face = (0..<n).map { i -> CGPoint in
            let a = Double(i) * .pi / 4 + 0.42, far = r * (i % 2 == 0 ? 0.56 : 0.47)
            return CGPoint(x: far * cos(a), y: far * sin(a))
        }
        func fill(_ points: [CGPoint], _ shade: Double, cells: Bool) {
            g.saveGState()
            g.addLines(between: points)
            g.closePath()
            g.clip()
            g.setFillColor(SKColor.rgb(20 + 34 * shade, 24 + 36 * shade, 46 + 62 * shade).cgColor)
            g.fill(CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r))
            if cells {
                // Along the facet, as it was folded.
                g.rotate(by: atan2(points[1].y - points[0].y, points[1].x - points[0].x))
                g.setStrokeColor(SKColor.rgb(120, 140, 220, 0.4).cgColor)
                g.setLineWidth(r * 0.014)
                for k in -12...12 {
                    let x = Double(k) * r * 0.13
                    g.strokeLineSegments(between: [CGPoint(x: x, y: -2 * r), CGPoint(x: x, y: 2 * r), CGPoint(x: -2 * r, y: x), CGPoint(x: 2 * r, y: x)])
                }
            }
            g.restoreGState()
        }
        let shades = [0.55, 0.15, 0.75, 0.3, 0.05, 0.6, 0.2, 0.85]
        for i in 0..<n {
            let j = (i + 1) % n
            fill([corners[i], corners[j], face[i]], shades[i], cells: i % 3 != 1)
            fill([corners[j], face[j], face[i]], shades[(i + 3) % n] * 0.7, cells: i % 3 == 1)
        }
        fill(face, 0.32, cells: true)
        g.setLineJoin(.round)
        // Folds: dark in the depth of each, and a lit edge beside it.
        for (color, width, shift) in [(SKColor.rgb(3, 5, 14, 0.9), 0.05, 0.0), (.rgb(255, 214, 140, 0.8), 0.02, 0.018)] {
            g.saveGState()
            g.translateBy(x: r * shift, y: -r * shift)
            g.setStrokeColor(color.cgColor)
            g.setLineWidth(r * width)
            for i in 0..<n { g.strokeLineSegments(between: [face[i], face[(i + 1) % n], corners[i], face[i], corners[(i + 1) % n], face[i]]) }
            g.restoreGState()
        }
        g.setStrokeColor(SKColor.rgb(196, 170, 128, 0.75).cgColor)
        g.setLineWidth(r * 0.03)
        g.addLines(between: corners)
        g.closePath()
        g.strokePath()
    }

    /// Added over it: a hard bright limb toward the star, thinning out along the sides.
    private static func paintBuilderLight(_ g: CGContext, _ r: Double) {
        let round = r * 0.95
        g.addEllipse(in: CGRect(x: -round, y: -round, width: 2 * round, height: 2 * round))
        g.clip()
        g.drawRadialGradient(gradient([(0, .rgb(255, 222, 160, 0)), (0.74, .rgb(255, 205, 130, 0)), (0.93, .rgb(255, 214, 140, 0.55)), (1, .rgb(255, 240, 210, 0.95))]),
                             startCenter: CGPoint(x: -r * 0.42, y: 0), startRadius: 0, endCenter: CGPoint(x: -r * 0.34, y: 0), endRadius: r * 1.29, options: [])
        radial(g, at: CGPoint(x: r, y: 0), radius: r * 1.5, [(0, .rgb(255, 205, 130, 0.4)), (1, .rgb(255, 190, 110, 0))])
    }

    /// Eight-sided, of the same dark panel, bright along the edges that face the star.
    private static func paintPlate(_ g: CGContext, _ r: Double) {
        let corners = (0..<8).map { i in CGPoint(x: r * cos(Double(i) * .pi / 4 + .pi / 8), y: r * sin(Double(i) * .pi / 4 + .pi / 8)) }
        g.setLineJoin(.round)
        g.addLines(between: corners)
        g.closePath()
        g.setFillColor(SKColor.rgb(24, 28, 58, 0.96).cgColor)
        g.fillPath()
        g.setStrokeColor(SKColor.rgb(110, 124, 190, 0.45).cgColor)
        g.setLineWidth(r * 0.025)
        for corner in corners { g.strokeLineSegments(between: [.zero, corner]) }
        for far in [0.68, 0.84] {
            g.addLines(between: corners.map { CGPoint(x: $0.x * far, y: $0.y * far) })
            g.closePath()
            g.strokePath()
        }
        for i in 0..<8 {
            let a = corners[i], b = corners[(i + 1) % 8], facing = max(0, (a.x + b.x) / 2 / r)
            g.setStrokeColor(SKColor.rgb(255, 214 + 20 * facing, 140 + 60 * facing, 0.25 + 0.75 * facing).cgColor)
            g.setLineWidth(r * (0.03 + 0.05 * facing))
            g.strokeLineSegments(between: [CGPoint(x: a.x * 0.96, y: a.y * 0.96), CGPoint(x: b.x * 0.96, y: b.y * 0.96)])
        }
    }

    /// A stone of radius about `q`: five or six corners, each a little nearer
    /// or further than the last, one facet lit and one dark.
    private static func paintStone(_ k: Int, grade: Double, _ g: CGContext, _ q: Double) {
        let n = 5 + k % 2
        let corners = (0..<n).map { i -> CGPoint in
            let far = q * (0.72 + 0.5 * abs(sin(Double(k) * 12.9898 + Double(i) * 78.233)))
            let a = Double(i) * 2 * .pi / Double(n)
            return CGPoint(x: far * cos(a), y: far * sin(a))
        }
        g.setFillColor((grade >= 5 ? SKColor.rgb(134, 114, 173) : grade >= 3 ? .rgb(95, 136, 148) : .rgb(133, 116, 111)).cgColor)
        g.addLines(between: corners)
        g.fillPath()
        for (first, fill) in [(0, SKColor(white: 1, alpha: 0.34)), (2, .rgb(4, 6, 20, 0.38))] {
            g.setFillColor(fill.cgColor)
            g.addLines(between: [.zero, corners[first], corners[first + 1]])
            g.fillPath()
        }
    }

    // MARK: Scenery

    /// Midnight, top to bottom.
    static func sky() -> SKTexture {
        bake(width: 4, height: 512) { g in
            g.drawLinearGradient(gradient([(0, .rgb(5, 7, 18)), (0.6, .rgb(9, 13, 30)), (1, .rgb(7, 10, 24))]),
                                 start: .zero, end: CGPoint(x: 0, y: 512), options: [])
        }
    }

    /// Far gas: a few big soft clouds. Painted strong and drawn faint, so its steps don't show stretched.
    static func nebula() -> SKTexture {
        let tints: [(Double, Double, Double)] = [(96, 62, 170), (28, 96, 140), (150, 58, 84), (40, 62, 150), (24, 110, 110)]
        var random = SplitMix64(seed: 77)
        return bake(512) { g in
            g.scaleBy(x: 2, y: 2)
            g.setBlendMode(.plusLighter)
            for i in 0..<11 {
                let at = CGPoint(x: random.next(in: 30...226), y: random.next(in: 30...226))
                let radius = random.next(in: 46...116), a = random.next(in: 0.3...0.65), (r, gr, b) = tints[i % tints.count]
                radial(g, at: at, radius: radius, [(0, .rgb(r, gr, b, a)), (0.5, .rgb(r, gr, b, a * 0.45)), (1, .rgb(r, gr, b, 0))])
            }
        }
    }

    /// A tile of `count` stars, `side` points across, that repeats.
    static func stars(seed: UInt64, count: Int, biggest: Double, side: Double) -> SKTexture {
        var random = SplitMix64(seed: seed)
        return bake(side * 2) { g in
            g.scaleBy(x: 2, y: 2)
            for _ in 0..<count {
                let u = random.next(in: 0...1), s = 0.4 + u * u * biggest
                let x = random.next(in: 2...side - 2), y = random.next(in: 2...side - 2)
                g.setFillColor(SKColor.rgb(random.next(in: 200...255), random.next(in: 215...255), 255, random.next(in: 0.12...0.62)).cgColor)
                g.fillEllipse(in: CGRect(x: x - s, y: y - s, width: 2 * s, height: 2 * s))
            }
        }
    }

    /// Long faint rays from the middle.
    static func rays() -> SKTexture {
        var random = SplitMix64(seed: 5)
        return bake(512) { g in
            g.translateBy(x: 256, y: 256)
            g.setBlendMode(.plusLighter)
            for _ in 0..<46 {
                let a = random.next(in: 0...2 * .pi), w = random.next(in: 0.015...0.065), long = random.next(in: 110...255)
                g.saveGState()
                g.move(to: .zero)
                g.addArc(center: .zero, radius: long, startAngle: a - w, endAngle: a + w, clockwise: false)
                g.closePath()
                g.clip()
                radial(g, from: 10, radius: long, [(0, .rgb(255, 190, 100, 0.16)), (1, .rgb(255, 140, 60, 0))])
                g.restoreGState()
            }
        }
    }

    /// The light of the star once rings are closed: solid to its core's edge, at 0.4 of it.
    static func heart() -> SKTexture {
        bake(128) { g in
            radial(g, at: CGPoint(x: 64, y: 64), radius: 64, [
                (0, .rgb(255, 250, 238)), (0.42, .rgb(255, 244, 224)), (0.55, .rgb(255, 220, 160, 0.45)), (1, .rgb(255, 190, 110, 0)),
            ])
        }
    }

    static func starCore() -> SKTexture {
        bake(128) { g in
            g.translateBy(x: 64, y: 64)
            g.addEllipse(in: CGRect(x: -62, y: -62, width: 124, height: 124))
            g.clip()
            radial(g, radius: 63, [(0, .rgb(255, 253, 242)), (0.55, .rgb(255, 233, 176)), (1, .rgb(255, 182, 85))])
        }
    }

    /// A planet's picture is this many times its radius across.
    static let ballSpread = 160.0 / 60
    /// A planet lit from +x.
    static func ball(_ color: SIMD3<UInt8>, bands: Bool) -> SKTexture {
        let r = Double(color.x), gr = Double(color.y), b = Double(color.z)
        return bake(256, mipmaps: true) { g in
            g.scaleBy(x: 1.6, y: 1.6)
            g.translateBy(x: 80, y: 80)
            let R = 60.0, all = CGRect(x: -80, y: -80, width: 160, height: 160)
            // Thin air, brightest on the day side.
            g.drawRadialGradient(gradient([(0, .rgb(r, gr, b, 0.55)), (1, .rgb(r, gr, b, 0))]),
                                 startCenter: CGPoint(x: 8, y: 0), startRadius: R * 0.9, endCenter: CGPoint(x: 4, y: 0), endRadius: R * 1.26, options: [])
            g.addEllipse(in: CGRect(x: -R, y: -R, width: 2 * R, height: 2 * R))
            g.clip()
            g.setFillColor(SKColor.rgb(r * 0.5, gr * 0.5, b * 0.55).cgColor)
            g.fill(all)
            if bands {
                for i in -5..<6 {
                    g.setFillColor((i % 2 == 0 ? SKColor.rgb(20, 20, 70, 0.13) : .rgb(255, 235, 255, 0.13)).cgColor)
                    g.fill(CGRect(x: Double(i) * 12 + 3, y: -80, width: 7, height: 160))
                }
            }
            g.drawRadialGradient(gradient([(0, .rgb(min(255, r + 80), min(255, gr + 80), min(255, b + 60), 0.95)),
                                           (0.55, .rgb(r, gr, b, 0.5)), (1, .rgb(r, gr, b, 0))]),
                                 startCenter: CGPoint(x: R * 0.75, y: 0), startRadius: 0, endCenter: CGPoint(x: R * 0.55, y: 0), endRadius: R * 1.35, options: [])
            g.drawLinearGradient(gradient([(0, .rgb(3, 5, 16, 0)), (0.5, .rgb(3, 5, 16, 0.55)), (1, .rgb(3, 5, 16, 0.92))]),
                                 start: CGPoint(x: R * 0.5, y: 0), end: CGPoint(x: -R, y: 0), options: [.drawsAfterEndLocation])
        }
    }

    /// Half of a planet's tilted ring; the far half goes under the ball, the near one over it. As big as `ringSpread` radii across.
    static let ringSpread = 5.0
    static func planetRing(_ color: SIMD3<UInt8>, near: Bool) -> SKTexture {
        let r = min(255, Double(color.x) + 70), gr = min(255, Double(color.y) + 70), b = min(255, Double(color.z) + 20)
        return bake(256, mipmaps: true) { g in
            let R = 256 / Self.ringSpread
            g.translateBy(x: 128, y: 128)
            g.rotate(by: -0.38)
            g.setBlendMode(.plusLighter)
            // (the near half is the lower one: y is down)
            g.clip(to: CGRect(x: -140, y: near ? 0 : -140, width: 280, height: 140))
            for (k, w, a) in [(1.62, 0.3, 0.5), (1.95, 0.16, 0.32), (2.2, 0.08, 0.2)] {
                g.setStrokeColor(SKColor.rgb(r, gr, b, a * (near ? 1 : 0.55)).cgColor)
                g.setLineWidth(R * w)
                g.strokeEllipse(in: CGRect(x: -R * k, y: -R * k * 0.3, width: 2 * R * k, height: 2 * R * k * 0.3))
            }
        }
    }

    /// A belt's dust: a soft band with streaks and specks. `reach`: the world radius its edge stands for.
    static func dust(seed: UInt64, inner: Double, outer: Double, _ tint: (Double, Double, Double)) -> (texture: SKTexture, reach: Double) {
        let side = 1024.0, reach = outer + 14, k = side / 2 / reach, mid = (inner + outer) / 2, half = (outer - inner) / 2 + 10
        // (line widths were chosen on a picture 640 across)
        let fine = side / 640
        let (r, gr, b) = tint
        var random = SplitMix64(seed: seed)
        func unit() -> Double { random.next(in: 0...1) }
        let texture = bake(side) { g in
            g.translateBy(x: side / 2, y: side / 2)
            radial(g, from: (mid - half) * k, radius: (mid + half) * k, [
                (0, .rgb(r, gr, b, 0)), (0.3, .rgb(r, gr, b, 0.05)), (0.5, .rgb(r, gr, b, 0.085)), (0.72, .rgb(r, gr, b, 0.04)), (1, .rgb(r, gr, b, 0)),
            ])
            g.setLineCap(.round)
            for _ in 0..<520 {
                let far = (mid + half * 0.9 * (unit() + unit() - 1)) * k, a = unit() * 2 * .pi
                g.setStrokeColor(SKColor.rgb(r, gr, b, 0.02 + 0.075 * unit()).cgColor)
                g.setLineWidth((0.5 + 1.6 * unit()) * fine)
                g.addArc(center: .zero, radius: far, startAngle: a, endAngle: a + 0.02 + 0.14 * unit(), clockwise: false)
                g.strokePath()
            }
            for _ in 0..<300 {
                let far = (mid + half * (unit() + unit() - 1)) * k, a = unit() * 2 * .pi, u = unit(), s = (0.4 + 0.8 * unit()) * fine
                g.setFillColor(SKColor.rgb(min(255, r + 40), min(255, gr + 40), min(255, b + 40), 0.08 + 0.3 * u * u).cgColor)
                g.fillEllipse(in: CGRect(x: far * cos(a) - s, y: far * sin(a) - s, width: 2 * s, height: 2 * s))
            }
        }
        return (texture, reach)
    }
}
