import CyclerCore
import SlingCore
import SpriteKit

/// One road ahead: a ribbon that fades with every lap, with light running down
/// it at the pace the probe will; gold where it will skim, violet where that is
/// a comet's dust, cyan round a slingshot, a bead and a ghost of Tide (or the
/// relay) at every pass home, a lit piece of panel where it passes one, each gate it threads as it will be then, a red
/// burst if it ends in a crash; and where the builder's ends, the planet as it will be then in two
/// rings of the panel's colour, with panel reaching out along its track on both sides.
///
/// What doesn't move with time (the ribbon, its gold) is laid out only when the
/// road, the view, its fade or the first sample ahead changes.
@MainActor
final class CyclerRoadView {
    let node = SKNode()
    private let ribbon: LinePool
    /// Lights that stay put, and those that run or pulse.
    private let still: GlowPool, live: GlowPool
    private let marks: MarkPool
    private let rings: RingPool
    /// The way each gate pushes.
    private let axes: LinePool
    /// Of Tide, and of the planet the builder converts.
    private let ghosts: [SKSpriteNode], hub: SKSpriteNode
    private let balls: [(planet: BodyID, texture: SKTexture)]
    /// Panel: where the road passes some, and what the builder will make.
    private let panels: LinePool
    /// The pieces of each side of it, fainter and fainter outward.
    private static let arcPieces = 5
    private struct Key {
        let serial: Int, from: Int, alpha: Double, aiming: Bool, stage: Int
        let look: CyclerProjection.Look
    }
    private var laid: Key?

    private static let blue = SKColor.rgb(120, 170, 255), cyan = SKColor.rgb(60, 240, 255)
    private static let auraColor = SKColor.rgb(120, 200, 255), beadColor = SKColor.rgb(216, 251, 255)
    private static let relayColor = SKColor.rgb(255, 200, 96), gateColor = SKColor.rgb(159, 246, 255)

    init(_ textures: CyclerTextures, tide: SKTexture, balls: [(planet: BodyID, texture: SKTexture)], z: Double) {
        ribbon = LinePool(900, textures, z: z)
        still = GlowPool(420, textures, z: z + 0.1)
        live = GlowPool(110, textures, z: z + 0.1)
        rings = RingPool(70, textures, z: z + 0.2)
        marks = MarkPool(24, textures, z: z + 0.4)
        axes = LinePool(12, textures, z: z + 0.2)
        ghosts = (0..<5).map { _ in SKSpriteNode(texture: tide) }
        panels = LinePool(2 * ghosts.count + 2 * Self.arcPieces, textures, z: z + 0.2)
        hub = SKSpriteNode(texture: tide)
        hub.zPosition = z + 0.3
        hub.isHidden = true
        self.balls = balls
        node.addChild(hub)
        for pool in [ribbon, still, live, rings, marks, axes, panels] as [SpritePool] { node.addChild(pool.node) }
        for ghost in ghosts {
            ghost.zPosition = z + 0.3
            ghost.isHidden = true
            node.addChild(ghost)
        }
    }

    func hide() {
        laid = nil
        if !node.isHidden { node.isHidden = true }
    }

    /// Pieces of ribbon showing (tests).
    var pieces: Int { node.isHidden ? 0 : ribbon.count }

    func draw(_ road: CyclerRoad, alpha: Double, aiming: Bool, _ f: CyclerFrame) {
        let steps = road.path.steps, places = road.path.positions, read = road.reading, n = steps.count
        // (samples are evenly spaced, but for one a crash cuts short)
        var from = max(0, Int(((f.now - Double(steps[0])) / Double(Cycler.sampleEvery)).rounded(.up)))
        guard from < n - 1, alpha > 0.004 else { return hide() }
        from = min(from, n - 2)
        node.isHidden = false
        let span = Double(n - from), scale = f.view.scale, time = f.time
        func fade(_ i: Int) -> Double { pow(1 - Double(i - from) / span, 1.15) * 0.88 + 0.12 }
        func point(_ i: Int) -> Vec2 { f.view.screen(places[i], atStep: Double(steps[i])) }

        if !isLaid(road, from, alpha, aiming, f) { lay(road, from, alpha, aiming, f, fade: fade, point: point) }

        live.begin()
        // Samples are evenly spaced in time, so even steps along them are the probe's own pace.
        let run = (time * 80).truncatingRemainder(dividingBy: span), pulses = 6
        for q in 0..<pulses {
            let u = Double(from) + (run + Double(q) * span / Double(pulses)).truncatingRemainder(dividingBy: span), i = Int(u)
            guard i < n - 1 else { continue }
            let at = Interpolation.lerp(point(i), point(i + 1), u - Double(i)), a = alpha * fade(i)
            live.glow(.sky, at, 11, 0.55 * a)
            live.glow(.white, at, 4.2, 0.95 * a)
            if i > from + 2 { live.glow(.sky, point(i - 2), 6, 0.35 * a) }
        }

        // Passes home: the more of these, the better the loop closes on itself. Behind each, where Tide or the relay will be then.
        let pulse = 0.5 + 0.5 * sin(time * 5)
        marks.begin()
        rings.begin()
        panels.begin()
        var lap = 0, seen = 0
        for pass in read.returns where pass.sample >= from {
            let i = pass.sample, step = Double(steps[i]), at = point(i), a = alpha * max(0.55, fade(i))
            // (what is past the first few is only a bead)
            let isNear = lap < ghosts.count
            switch pass.place {
            case let .relay(id):
                // (folded up since the road was worked out)
                guard let relay = f.game.state.station(id) else { continue }
                guard isNear else { break }
                let place = f.view.screen(relay.orbit.position(atStep: step, dt: Cycler.engine.dt), atStep: step)
                rings.ring(place, f.game.state.config.relayRadius * scale, width: 1, Self.relayColor, 0.34 * a)
                live.glow(.gold, place, 9, 0.7 * a)
            case let .panel(planet):
                // As much of the panel as is in reach of it, across the way it goes.
                guard isNear, let ring = f.game.state.rings[planet] else { break }
                let angle = atan2(places[i].y, places[i].x), half = Cycler.panelReach / ring.track.radius
                arc(ring.track.radius, from: angle - half, to: angle + half, pieces: 2, width: 3, 0.95 * a, atStep: step, f)
            case .tide:
                guard isNear else { break }
                let place = f.game.system.home.position(atStep: step), tide = f.view.screen(place, atStep: step)
                rings.ring(tide, f.game.state.aura * scale, width: 1, Self.auraColor, 0.34 * a)
                let ghost = ghosts[seen], side = max(3.5, f.game.system.home.drawnRadius * scale) * CyclerTextures.ballSpread
                ghost.isHidden = false
                ghost.position = CGPoint(tide)
                ghost.size = CGSize(width: side, height: side)
                ghost.zRotation = atan2(-place.y, -place.x)
                ghost.alpha = 0.5 * a
                seen += 1
            }
            live.glow(.cyan, at, 20 + 5 * pulse, 0.8 * a)
            live.glow(.gold, at, 11, 0.9 * a)
            marks.mark(.bead, at, size: (6 + 1.5 * pulse) / 7, a)
            // One ring for each pass before it.
            for q in 0..<min(3, lap) { rings.ring(at, 12 + 4 * Double(q), width: 1, Self.beadColor, 0.5 * a) }
            lap += 1
        }
        for k in seen..<ghosts.count where !ghosts[k].isHidden { ghosts[k].isHidden = true }
        // Gates it threads: the gate as it will be then, and a spark where the road bends.
        axes.begin()
        for pass in read.gates where pass.sample >= from {
            guard let gate = f.game.state.station(pass.place) else { continue }
            let i = pass.sample, step = Double(steps[i]), a = alpha * max(0.55, fade(i)), R = f.game.state.config.gateRadius * scale
            let at = f.view.screen(gate.orbit.position(atStep: step, dt: Cycler.engine.dt), atStep: step)
            let axis = gateAxis(gate, atStep: steps[i], dt: Cycler.engine.dt), way = Vec2(cos(axis), sin(axis))
            live.glow(.cyan, at, R * 1.4, 0.4 * a)
            rings.ring(at, R, width: 1.4, Self.gateColor, 0.8 * a)
            axes.line(at - way * (R * 0.5), at + way * (R * 1.5), 1.4, Self.gateColor, 0.8 * a)
            live.glow(.white, point(i), 9 + 3 * pulse, 0.9 * a)
        }
        axes.end()
        // Not a crash: what the planet will be.
        if let end = road.path.end, let planet = road.path.converts.flatMap(f.game.system.planet) {
            let step = Double(end.step), place = planet.position(atStep: step), at = f.view.screen(place, atStep: step), way = atan2(place.y, place.x)
            let r = CyclerSlingers.radius(of: planet, scale: scale)
            live.glow(.gold, at, 3.4 * r + 14 + 4 * pulse, 0.55 * alpha)
            // (nothing crosses the rings: a bar through a circle is a sign that forbids)
            let reach = Self.markReach(planetRadius: r, orbitRadius: planet.orbitRadius, scale: scale), piece = (reach.to - reach.from) / Double(Self.arcPieces)
            for side in [-1.0, 1.0] {
                for k in 0..<Self.arcPieces {
                    let from = reach.from + piece * Double(k)
                    arc(planet.orbitRadius, from: way + side * from, to: way + side * (from + piece), pieces: 1, width: max(3, 2 * CyclerRingsView.halfWidth * scale),
                        (0.95 - 0.16 * Double(k)) * alpha, atStep: step, f)
                }
            }
            rings.ring(at, r + Self.markRings.inner, width: 2.4, CyclerRingsView.color, 0.95 * alpha)
            rings.ring(at, r + Self.markRings.outer + Self.markRings.pulse * pulse, width: 1.2, CyclerRingsView.color, (0.75 - 0.4 * pulse) * alpha)
            if let ball = balls.first(where: { $0.planet == planet.id })?.texture, hub.texture !== ball { hub.texture = ball }
            hub.isHidden = false
            hub.position = CGPoint(at)
            hub.size = CGSize(width: r * CyclerTextures.ballSpread, height: r * CyclerTextures.ballSpread)
            hub.zRotation = way + .pi
            hub.alpha = 0.75 * alpha
        } else if !hub.isHidden { hub.isHidden = true }
        panels.end()
        if road.crashes, let end = road.path.end {
            let at = f.view.screen(end.position, atStep: Double(end.step))
            live.glow(.crimson, at, 24 + 5 * pulse, alpha)
            marks.mark(.burst, at, alpha)
        }
        rings.end()
        marks.end()
        live.end()
    }

    /// The rings round a planet that will be converted: this far out from it, points, and how much further the outer one goes as it pulses.
    static let markRings = (inner: 7.0, outer: 12.0, pulse: 4.0)

    /// The panel on each side of them, as angles from the planet about the star: from outside the rings at their
    /// widest, and long enough to be seen to bend with the track. `planetRadius` in points.
    static func markReach(planetRadius: Double, orbitRadius: Double, scale: Double) -> (from: Double, to: Double) {
        let from = (planetRadius + markRings.outer + markRings.pulse + 3) / scale
        return (from / orbitRadius, (from + max(Cycler.firstArc, 46 / scale)) / orbitRadius)
    }

    /// A piece of a track as panel, where it is seen at `step`.
    private func arc(_ radius: Double, from: Double, to: Double, pieces: Int, width: Double, _ alpha: Double, atStep step: Double, _ f: CyclerFrame) {
        func point(_ k: Int) -> Vec2 {
            let a = from + (to - from) * Double(k) / Double(pieces)
            return f.view.screen(Vec2(radius * cos(a), radius * sin(a)), atStep: step)
        }
        for k in 0..<pieces { panels.line(point(k), point(k + 1), width, CyclerRingsView.color, alpha) }
    }

    private func isLaid(_ road: CyclerRoad, _ from: Int, _ alpha: Double, _ aiming: Bool, _ f: CyclerFrame) -> Bool {
        guard let laid else { return false }
        return laid.serial == road.serial && laid.from == from && laid.alpha == alpha && laid.aiming == aiming
            && laid.stage == f.game.state.stage && f.view.looksLike(laid.look)
    }

    private func lay(_ road: CyclerRoad, _ from: Int, _ alpha: Double, _ aiming: Bool, _ f: CyclerFrame,
                     fade: (Int) -> Double, point: (Int) -> Vec2) {
        laid = Key(serial: road.serial, from: from, alpha: alpha, aiming: aiming, stage: f.game.state.stage, look: f.view.look)
        let read = road.reading, n = road.path.steps.count, dt = Cycler.engine.dt
        ribbon.begin()
        var last = from, a = point(from)
        func piece(to b: Vec2, _ i: Int, sling: Bool) {
            ribbon.line(a, b, sling ? 2.2 : 1.6, sling ? Self.cyan : Self.blue, alpha * fade(i) * (sling ? 1 : 0.8))
            a = b
        }
        for j in road.joints where j > from {
            piece(to: point(j), last, sling: read.sling[last] != nil || read.sling[j] != nil)
            last = j
        }
        // (a crash comes between two samples)
        if let end = road.path.end { piece(to: f.view.screen(end.position, atStep: Double(end.step)), last, sling: false) }
        ribbon.end()

        still.begin()
        // Gold swells: how much lights up is how good the throw is.
        for i in stride(from: from, to: n, by: 2) {
            let next = min(i + 1, n - 1), flow = max(read.glow[i], read.glow[next])
            guard flow > 0 else { continue }
            let k = min(1, flow / 16), rich = read.rich[i] || read.rich[next]
            still.glow(rich ? .violet : .gold, point(i), (5 + 13 * k.squareRoot()) * (rich ? 1.3 : 1),
                       alpha * (0.18 + 0.4 * k) * (0.5 + 0.5 * fade(i)) * (rich ? 1.6 : 1))
        }
        // Where it meets the comet: the comet as it will be then.
        if let i = read.cometSample, i >= from {
            let step = Double(road.path.steps[i])
            if let comet = Comet.present(at: step * dt, config: f.game.state.config, system: f.game.system) {
                let at = f.view.screen(comet.position(at: step * dt), atStep: step), a = alpha * max(0.5, fade(i))
                still.glow(.violet, at, 22, 0.6 * a)
                still.glow(.white, at, 8, 0.7 * a)
                still.glint(at, 20, 0.7 * a)
            }
        }
        // Each rock it will skim, where the two meet.
        if aiming {
            for pass in read.rocks where pass.sample >= from && pass.ore >= 0.4 {
                let step = Double(road.path.steps[pass.sample]), rock = f.game.state.rocks[pass.rock]
                still.glow(.grade(rock.grade), f.view.screen(rock.track.position(atStep: step, dt: dt), atStep: step),
                           7 + min(9, pass.ore), 0.7 * alpha * fade(pass.sample))
            }
        }
        still.end()
    }
}

/// The pull: a dotted band the way the finger went, from what it pulls or, when
/// it is steering from somewhere else, from a ring where it began; and at Tide,
/// the probe or the gate an arrow the way the push goes.
@MainActor
final class CyclerAimView {
    let node = SKNode()
    private let dots: MarkPool, shaft: LinePool, light: GlowPool, began: RingPool
    private let pools: [SpritePool]
    /// Light enough to leave an attunement alone.
    private let soft = SKColor.rgb(255, 233, 184), start = SKColor.rgb(216, 251, 255)
    /// Cool for a touch, amber for all of it (and never through green).
    private let colors = (0...32).map { i -> SKColor in
        let k = Double(i) / 32
        return .rgb(120 + 135 * k, 236 - 66 * k, 255 - 175 * k)
    }

    init(_ textures: CyclerTextures, z: Double) {
        dots = MarkPool(45, textures, z: z)
        began = RingPool(1, textures, z: z)
        shaft = LinePool(2, textures, skirt: false, z: z)
        light = GlowPool(1, textures, z: z - 0.1)
        pools = [dots, shaft, light, began]
        for pool in pools { node.addChild(pool.node) }
    }

    func draw(_ f: CyclerFrame) {
        for pool in pools { pool.begin() }
        defer { for pool in pools { pool.end() } }
        guard let aim = f.game.aim else { return }
        let place: Vec2, clear: Double
        switch aim.target {
        case .tide: (place, clear) = (f.game.system.home.position(atStep: f.now), CyclerTide.radius(of: f.game.system.home, scale: f.view.scale) + 26)
        case let .probe(id):
            guard let at = f.game.place(id) else { return }
            (place, clear) = (at, f.game.state.probe(id)?.isBuilder == true ? max(29, CyclerBuilder.radius(scale: f.view.scale) + 22) : 29)
        case let .station(id):
            guard let at = f.game.place(id) else { return }
            (place, clear) = (at, f.game.state.config.gateRadius * f.view.scale + 8)
        }
        let at = f.view.screen(place), from = aim.isOnTarget ? at : aim.start
        if !aim.isOnTarget {
            began.ring(from, 11, width: 1.5, start, 0.55)
            dots.mark(.disc, from, size: 4.0 / 28, color: start, 0.55)
        }
        // Turning a gate, only the way matters: the arrow is always as long, and cool.
        let way: Vec2, hard: Double, isTurn: Bool
        if let gate = aim.station.flatMap(f.game.state.station), let turn = aim.turn {
            let axis = gate.orbit.heading(atStep: f.now, dt: Cycler.engine.dt) + turn
            (way, hard, isTurn) = (Vec2(cos(axis), sin(axis)), 0, true)
        } else if let want = aim.want { (way, hard, isTurn) = (want.direction, aim.power, false) } else { return }
        let color = colors[Int(showing: hard * 32, in: 0...32)]
        let long = aim.pull.length, gap = max(9, long / 40), width = 2 + 2.5 * aim.power
        for i in 0..<Int(long / gap) {
            dots.mark(.disc, from + aim.pull * (Double(i) * gap / long), size: width / 28, color: color, aim.locked ? 0.95 : 0.6)
        }
        // Longer the harder, white when dead ahead or dead astern, gold-white
        // while it is a light touch: up to a notch across it.
        func reach(_ power: Double) -> Double { clear + (isTurn ? 34 : 16 + 44 * power) }
        let isSoft = aim.gentle > 0 && aim.power <= aim.gentle, tip = reach(aim.power), head = 8 + 3 * aim.power
        let solid = aim.locked ? SKColor.white : isSoft ? soft : color
        dots.mark(.head, at + way * (tip - head / 2), angle: atan2(way.y, way.x), size: head / 28, color: solid, 1)
        shaft.line(at + way * clear, at + way * (tip - head * 0.6), 2.6, solid, 1)
        if aim.gentle > 0 {
            let notch = at + way * reach(aim.gentle), side = Vec2(-way.y, way.x) * 6
            shaft.line(notch - side, notch + side, 2, soft, isSoft ? 1 : 0.6)
        }
        light.glow(aim.locked ? .white : .cyan, at + way * tip, 14 + 6 * aim.power, 0.6)
    }
}
