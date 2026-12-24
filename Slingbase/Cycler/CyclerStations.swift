import CyclerCore
import SlingCore
import SpriteKit

/// What Tide takes in a minute, as its light follows it: up in a second or two, down more slowly.
struct CyclerFlowLight {
    /// Worth a minute.
    private(set) var rate = 0.0
    /// How long it takes to rise and to settle, s.
    static let rise = 1.5, fall = 4.0

    init(rate: Double = 0) { self.rate = rate }

    mutating func frame(_ seconds: Double, toward want: Double) {
        rate += (want - rate) * (1 - exp(-seconds / (want > rate ? Self.rise : Self.fall)))
    }

    /// 1: all of Tide's light.
    var part: Double { min(1, rate / Cycler.flowFull) }
    /// What there is over all of it, 0..<1: panels on the way hand over far more than any loop
    /// does, and Tide goes on brightening, ever more slowly, and is never as bright as can be.
    var beyond: Double { let over = rate / Cycler.flowFull - 1; return over > 0 ? over / (over + 1.5) : 0 }
    /// The light comes in parts, each easing in 0...1: a gold rim, a second ring
    /// outside it, then glints running round both and a white heart.
    var rim: Double { tier(0.1, 0.24) }
    var aurora: Double { tier(0.24, 0.55) }
    var shine: Double { tier(0.55, 1) }

    private func tier(_ low: Double, _ high: Double) -> Double {
        let k = max(0, min(1, (rate / Cycler.flowFull - low) / (high - low)))
        return k * k * (3 - 2 * k)
    }
}

/// A seed in hand, or about to be flung: where it could be unfolded.
struct CyclerBuild {
    let kind: SeedKind
    /// The track it would settle on now, and the L-point that would take it. Nil if it can't settle, or is still at Tide.
    let track: (orbit: Orbit, snap: LagrangePoint?)?

    @MainActor
    init?(_ game: CyclerGame) {
        if let id = game.aim?.probe ?? (game.aim == nil ? game.picked?.probe : nil), let seed = game.state.probe(id)?.seed {
            kind = seed
            track = game.track(for: id)
        } else if game.aim?.target == .tide, case let .seed(seed) = game.load {
            kind = seed
            track = nil
        } else { return nil }
    }
}

/// With a seed in hand, or one about to be flung: a soft ring at every L4 and
/// L5, the one that would take it lit; otherwise a dashed line of the track it
/// would settle on if it were unfolded now.
@MainActor
final class CyclerBuildView {
    let node = SKNode()
    private let rings: [CircleNode]
    private let marks: MarkPool, dashes: LinePool, glows: GlowPool
    private let hues = Glow.allCases.map(\.color)
    private static let most = 240

    init(_ system: CyclerSystem, _ textures: CyclerTextures, z: Double) {
        rings = system.lagrangeTracks.map { _ in CircleNode(.white, width: 1.4, z: z) }
        marks = MarkPool(rings.count, textures, z: z)
        // (the track is a new one every step: pieces of line cost less than a new shape)
        dashes = LinePool(Self.most, textures, z: z)
        glows = GlowPool(rings.count, textures, z: z - 0.05)
        rings.forEach { node.addChild($0.node) }
        for pool in [marks, dashes, glows] as [SpritePool] { node.addChild(pool.node) }
        node.isHidden = true
    }

    /// (tests)
    var isShowing: Bool { !node.isHidden }
    var dashCount: Int { node.isHidden ? 0 : dashes.count }

    func draw(_ f: CyclerFrame) {
        guard let build = f.build else {
            if !node.isHidden { node.isHidden = true }
            return
        }
        node.isHidden = false
        let glow = build.kind == .gate ? Glow.cyan : .gold, hue = hues[glow.rawValue], R = f.game.state.config.snapRadius * f.view.scale
        marks.begin()
        glows.begin()
        for (ring, l) in zip(rings, f.game.system.lagrangeTracks) {
            let at = f.view.screen(l.orbit.position(atStep: f.now, dt: Cycler.engine.dt)), on = build.track?.snap == l.point
            guard f.shows(at, margin: R) else {
                ring.hide()
                continue
            }
            glows.glow(glow, at, R * 1.2, on ? 0.34 + 0.1 * sin(f.time * 6) : 0.07)
            ring.tint(hue)
            ring.show(at, radius: R, on ? .whole : .dashes(3, 7), alpha: on ? 0.95 : 0.3, turn: on ? 0 : f.time * 6 / R)
            ring.node.setScale(on ? 1 - 0.06 * sin(f.time * 6) : 1)
            marks.mark(.diamond, at, angle: -f.time * 0.6, size: (on ? 5 : 3) / CyclerTextures.diamondRadius, color: hue, on ? 0.95 : 0.3)
        }
        marks.end()
        glows.end()
        dashes.begin()
        if let track = build.track, track.snap == nil { dash(track.orbit, hue, f) }
        dashes.end()
    }

    /// Dashes of 7 points and gaps of 8 along an orbit, running the way it goes.
    private func dash(_ o: Orbit, _ hue: SKColor, _ f: CyclerFrame) {
        let long = 7.0, a = o.semiMajorAxis, e = o.eccentricity, b = a * (1 - e * e).squareRoot()
        let c = cos(o.periapsisAngle), s = sin(o.periapsisAngle), scale = f.view.scale
        func point(_ E: Double) -> Vec2 {
            let x = a * (cos(E) - e), y = b * sin(E)
            return f.view.screen(Vec2(x * c - y * s, x * s + y * c))
        }
        /// Points of line for each radian of (eccentric) anomaly.
        func pace(_ E: Double) -> Double { a * scale * (1 - e * e * cos(E) * cos(E)).squareRoot() }
        // (spread out where there would be more than there are pieces for, all on screen)
        let every = max(15, 2 * .pi * a * scale / Double(Self.most) / 4), way = o.meanMotion < 0 ? -1.0 : 1.0
        var E = (f.time * 14).truncatingRemainder(dividingBy: every) / pace(0)
        while E < 2 * .pi {
            let from = point(way * E)
            if f.shows(from) { dashes.line(from, point(way * min(2 * .pi, E + long / pace(E))), 1.3, hue, 0.6) }
            E += every / pace(E)
        }
    }
}

/// An orbit drawn whole: an ellipse with the star at one focus. Its path is remade only when it or the zoom changes.
@MainActor
final class OrbitNode {
    let node = SKShapeNode()
    private var orbit: Orbit?, scale = 0.0, tinted: SKColor?

    init(z: Double) {
        node.fillColor = .clear
        node.lineWidth = 1
        node.blendMode = .add
        node.zPosition = z
        node.isHidden = true
    }

    func show(_ o: Orbit, star: Vec2, scale: Double, _ color: SKColor, alpha: Double) {
        node.isHidden = false
        node.position = CGPoint(star)
        node.alpha = alpha
        // (before anything is skipped: another kind of station can take the same slot at the same L-point)
        if color !== tinted {
            tinted = color
            node.strokeColor = color
        }
        guard o != orbit || scale != self.scale else { return }
        orbit = o
        self.scale = scale
        let a = o.semiMajorAxis * scale, b = a * (1 - o.eccentricity * o.eccentricity).squareRoot()
        node.path = CGPath(ellipseIn: CGRect(x: -a * o.eccentricity - a, y: -b, width: 2 * a, height: 2 * b), transform: nil)
        node.zRotation = o.periapsisAngle
    }

    func hide() { if !node.isHidden { node.isHidden = true } }
}

/// What has been unfolded. A relay: a gold beacon with its reach, that throws
/// what it is given to Tide in a long arc. A gate: an electric ring, brightest
/// across its axis, with chevrons marching the way it pushes. Each with a faint
/// line of the track it keeps to, and in hand the reticle a probe gets.
@MainActor
final class CyclerStations {
    let node = SKNode()

    private struct Look {
        let track: OrbitNode
        /// A relay's reach and the dashes turning inside it; a gate's ring and its two bright sides.
        let reach: CircleNode, dashes: CircleNode, ring: CircleNode, sides: CircleNode
        let reticle: CircleNode

        // (called every frame for an empty slot: no array made)
        @MainActor func hide() {
            track.hide()
            reach.hide()
            dashes.hide()
            ring.hide()
            sides.hide()
            reticle.hide()
        }
    }
    /// One for each slot.
    private let looks: [Look]
    private let glows: GlowPool, lines: LinePool, marks: MarkPool, closing: RingPool
    private let gold = Glow.gold.color, cyan = Glow.cyan.color, arc = SKColor.rgb(255, 214, 130), chevron = SKColor.rgb(191, 248, 255)
    private static let buoyColor = SKColor.rgb(255, 243, 208)
    private static let radius = 24.0, arcPieces = 24

    init(_ textures: CyclerTextures, z: Double) {
        looks = (0..<Cycler.stationSlots).map { _ in
            Look(track: OrbitNode(z: z),
                 reach: CircleNode(Glow.gold.color, width: 1.2, z: z + 0.02), dashes: CircleNode(Glow.white.color, width: 1.2, z: z + 0.02),
                 ring: CircleNode(Glow.cyan.color, width: 1.2, z: z + 0.02), sides: CircleNode(.rgb(191, 248, 255), width: 2.4, z: z + 0.03),
                 reticle: CircleNode(.white, width: 2, z: z + 0.05))
        }
        glows = GlowPool(80, textures, z: z + 0.01)
        lines = LinePool(3 * Self.arcPieces, textures, z: z + 0.02)
        marks = MarkPool(3 * Cycler.stationSlots, textures, z: z + 0.04)
        closing = RingPool(1, textures, z: z + 0.05)
        for look in looks {
            node.addChild(look.track.node)
            for c in [look.reach, look.dashes, look.ring, look.sides, look.reticle] { node.addChild(c.node) }
        }
        for pool in [glows, lines, marks, closing] as [SpritePool] { node.addChild(pool.node) }
    }

    /// A relay's buoy: two squares turning through each other.
    static func buoy(_ marks: MarkPool, at: Vec2, radius: Double, turn: Double) {
        let size = radius / CyclerTextures.diamondRadius
        marks.mark(.diamond, at, angle: turn, size: size, color: buoyColor, 1)
        marks.mark(.diamond, at, angle: .pi / 4 - turn, size: size, color: buoyColor, 1)
    }

    func draw(_ f: CyclerFrame) {
        let stations = f.game.state.stations
        for pool in [glows, lines, marks, closing] as [SpritePool] { pool.begin() }
        defer { for pool in [glows, lines, marks, closing] as [SpritePool] { pool.end() } }
        for (slot, look) in looks.enumerated() {
            guard let station = stations.first(where: { $0.id.slot == slot }) else {
                look.hide()
                continue
            }
            let place = station.orbit.position(atStep: f.now, dt: Cycler.engine.dt), at = f.view.screen(place), thing = CyclerThing.station(station.id)
            let isPicked = f.game.picked?.thing == thing || f.game.aim?.target == thing, isGate = station.kind == .gate
            // Its track (an L-point's is the planet's own, drawn already).
            if station.snap == nil || isPicked {
                look.track.show(station.orbit, star: f.view.screen(.zero), scale: f.view.scale, isGate ? cyan : gold, alpha: isPicked ? 0.4 : 0.1)
            } else { look.track.hide() }
            // It opens as it is unfolded.
            let born = f.flashes.born[slot], open = 1 - born * born
            if isGate {
                look.reach.hide()
                look.dashes.hide()
                drawGate(station, look, at, open, f)
            } else {
                look.ring.hide()
                look.sides.hide()
                drawRelay(station, look, place, at, open, f)
            }
            if isPicked { drawReticle(look.reticle, thing, at, isGate ? cyan : gold, f) } else { look.reticle.hide() }
        }
    }

    private func drawGate(_ gate: Station, _ look: Look, _ at: Vec2, _ open: Double, _ f: CyclerFrame) {
        let R = max(1, f.game.state.config.gateRadius * f.view.scale * open), fire = f.flashes.gate[gate.id.slot], n = Double(gate.id.slot)
        let turn = f.game.aim?.station == gate.id ? f.game.aim?.turn ?? gate.turn : gate.turn
        let axis = gate.orbit.heading(atStep: f.now, dt: Cycler.engine.dt) + turn, way = Vec2(cos(axis), sin(axis))
        glows.glow(.cyan, at, R * 1.5, 0.16 + 0.05 * sin(f.time * 2.1 + n) + 0.7 * fire)
        look.ring.show(at, radius: R, alpha: 0.3 + 0.6 * fire)
        look.sides.show(at, radius: R, .arcs(count: 2, arc: 1.24), turn: axis + .pi / 2 - 0.62)
        let size = max(3.2, R * 0.3) / CyclerTextures.chevronReach
        for q in 0..<3 {
            let t = (f.time * 0.9 + Double(q) / 3).truncatingRemainder(dividingBy: 1)
            marks.mark(.chevron, at + way * ((t - 0.5) * 1.8 * R), angle: axis, size: size, color: chevron, sin(.pi * t) * (0.75 + 0.25 * fire))
        }
        if fire > 0.02 {
            glows.glow(.white, at, R * (2.2 - fire), fire)
            glows.glint(at, R * 2.2, fire)
        }
    }

    private func drawRelay(_ relay: Station, _ look: Look, _ place: Vec2, _ at: Vec2, _ open: Double, _ f: CyclerFrame) {
        let R = max(1, f.game.state.config.relayRadius * f.view.scale * open), beam = min(1, f.flashes.beam[relay.id.slot])
        glows.glow(.gold, at, R * 1.25, 0.2 + 0.05 * sin(f.time * 1.3 + Double(relay.id.slot)) + 0.5 * beam)
        look.reach.show(at, radius: R, alpha: 0.3 + 0.5 * beam)
        look.dashes.show(at, radius: R * 0.8, .dashes(3, 9), alpha: 0.25, turn: (f.time * 12 / (R * 0.8)).truncatingRemainder(dividingBy: 2 * .pi))
        if beam > 0.01 {
            // The long throw home: an arc bowed away from the star, with light running down it.
            let tide = f.game.system.home.position(atStep: f.now), middle = (place + tide) * 0.5
            let bend = f.view.screen(middle + middle * (0.3 * (tide - place).length / max(1, middle.length))), home = f.view.screen(tide)
            func point(_ t: Double) -> Vec2 { at * ((1 - t) * (1 - t)) + bend * (2 * (1 - t) * t) + home * (t * t) }
            var from = at
            for i in 1...Self.arcPieces {
                let to = point(Double(i) / Double(Self.arcPieces))
                lines.line(from, to, 2, arc, 0.9 * beam)
                from = to
            }
            for n in 0..<4 {
                let p = point((f.time * 0.9 + Double(n) / 4).truncatingRemainder(dividingBy: 1))
                glows.glow(.gold, p, 11, beam)
                glows.glow(.white, p, 5, beam)
            }
        }
        glows.glow(.white, at, 9, 0.8)
        Self.buoy(marks, at: at, radius: 6.5, turn: f.time * 0.7)
    }

    private func drawReticle(_ reticle: CircleNode, _ thing: CyclerThing, _ at: Vec2, _ hue: SKColor, _ f: CyclerFrame) {
        let picked = f.game.picked, fade = f.game.aim != nil ? 1 : picked.map { max(0, min(1, ($0.until - f.time) / 1.2)) } ?? 0
        if let picked, picked.thing == thing, f.time - picked.since < 0.4 {
            let left = 1 - (f.time - picked.since) / 0.4
            closing.ring(at, Self.radius + (66 - Self.radius) * left * left * left, width: 2.5, hue, 0.95 * left)
        }
        reticle.tint(hue)
        reticle.show(at, radius: Self.radius, .arcs(count: 4, arc: 0.92), alpha: 0.95 * fade, turn: -f.time * 0.55)
    }
}
