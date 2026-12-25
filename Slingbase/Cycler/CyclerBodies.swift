import CyclerCore
import SlingCore
import SpriteKit

/// What the last few moments have left glowing, 0...1 and fading.
struct CyclerFlashes {
    /// Tide took ore in; lit a slot; was asked for a probe it hasn't got; began a stage.
    var home = 0.0, slot = 0.0, empty = 0.0, stage = 0.0
    /// A probe whipped round one of the planets that give slingshots, in their order.
    var lens = [Double](repeating: 0, count: CyclerSystem.mostPlanets - 1)
    /// By station slot: a relay is sending home; a gate fired; it has just unfolded.
    var beam = [Double](repeating: 0, count: Cycler.stationSlots)
    var gate = [Double](repeating: 0, count: Cycler.stationSlots)
    var born = [Double](repeating: 0, count: Cycler.stationSlots)
    /// Something new is on Tide's pill.
    var chip = 0.0

    mutating func fade(_ seconds: Double) {
        home = max(0, home - seconds * 1.6)
        slot = max(0, slot - seconds * 0.6)
        empty = max(0, empty - seconds * 2.5)
        stage = max(0, stage - seconds * 0.4)
        for k in lens.indices { lens[k] = max(0, lens[k] - seconds * 0.7) }
        for k in beam.indices {
            beam[k] = max(0, beam[k] - seconds * 0.8)
            gate[k] = max(0, gate[k] - seconds * 1.4)
            born[k] = max(0, born[k] - seconds * 0.9)
        }
        chip = max(0, chip - seconds / CyclerTouch.newSeedSeconds)
    }
}

/// Rocks: faceted stones turning slowly, and over each a glint as bright as the ore it has left.
@MainActor
final class CyclerRocks {
    let node = SKNode()
    private let sprites: [SKSpriteNode]
    /// Where each is at the moment drawn, world units.
    private(set) var places: [Vec2]

    init(_ textures: CyclerTextures, z: Double) {
        sprites = textures.stones.map(SKSpriteNode.init(texture:))
        places = Array(repeating: .zero, count: sprites.count)
        sprites.forEach(node.addChild)
        node.zPosition = z
    }

    func draw(_ f: CyclerFrame, glows: GlowPool) {
        let scale = f.view.scale, rocks = f.game.state.rocks, time = f.time
        let light = max(0.75, min(1.6, scale))
        for k in sprites.indices {
            let rock = rocks[k], stone = sprites[k], n = Double(k)
            places[k] = rock.track.position(atStep: f.now, dt: Cycler.engine.dt)
            let at = f.view.screen(places[k])
            guard f.shows(at) else {
                if !stone.isHidden { stone.isHidden = true }
                continue
            }
            if stone.isHidden { stone.isHidden = false }
            let side = max(2.1, rock.radius * scale * 1.15) * CyclerTextures.stoneSpread
            stone.position = CGPoint(at)
            stone.size = CGSize(width: side, height: side)
            stone.zRotation = (time * (0.12 + 0.05 * Double(k % 5)) * (k % 2 == 0 ? 1 : -1) + n).truncatingRemainder(dividingBy: 2 * .pi)

            let full = rock.ore / rock.cap, twinkle = 0.8 + 0.2 * sin(time * (1.1 + Double(k % 7) * 0.23) + n * 2.4)
            glows.glow(.grade(rock.grade), at, (5.5 + 1.6 * rock.radius) * light * (0.6 + 0.4 * full), (0.12 + 0.75 * full) * twinkle)
            if rock.grade >= 3 { glows.glow(.gold, at, 6 * light, 0.45 * full * twinkle) }
            // Now and then a facet catches the star.
            let flash = sin(time * (0.5 + Double(k % 5) * 0.13) + n * 4.1)
            if flash > 0.9 { glows.glint(at, (7 + 2.5 * rock.radius) * light, (flash - 0.9) * 9 * full) }
        }
    }
}

/// The planets that give slingshots, each in the faint lens of its slingshot zone, which shimmers when a probe whips through.
@MainActor
final class CyclerSlingers {
    let node = SKNode()

    private struct Look {
        let planet: CyclerSystem.Planet
        let ball: SKSpriteNode
        /// Its ring, if it has one: the half behind the ball and the half in front.
        let ring: [SKSpriteNode]
        let zone: CircleNode
        let shimmer: [CircleNode]
    }
    private let looks: [Look]

    /// How big a planet is drawn, points.
    static func radius(of planet: CyclerSystem.Planet, scale: Double) -> Double { max(3.5, planet.drawnRadius * scale) }
    /// The hub of a panel is this part of the planet it was.
    static let hubPart = 0.68

    /// The picture of each, for the ghost of one on a road.
    var balls: [(planet: BodyID, texture: SKTexture)] { looks.map { ($0.planet.id, $0.ball.texture!) } }

    init(_ system: CyclerSystem, z: Double, zoneZ: Double) {
        looks = system.slingers.map { planet in
            let ball = SKSpriteNode(texture: CyclerTextures.ball(planet.color, bands: planet.hasBands))
            ball.zPosition = z + 0.1
            let ring: [SKSpriteNode] = (planet.hasRing ? [false, true] : []).map { near in
                let half = SKSpriteNode(texture: CyclerTextures.planetRing(planet.color, near: near))
                half.blendMode = .add
                half.zPosition = z + (near ? 0.2 : 0)
                return half
            }
            return Look(planet: planet, ball: ball, ring: ring, zone: CircleNode(Glow.cyan.color, width: 1, z: zoneZ),
                        shimmer: (0..<3).map { _ in CircleNode(Glow.cyan.color, width: 1.4, z: zoneZ) })
        }
        for look in looks {
            node.addChild(look.ball)
            look.ring.forEach(node.addChild)
            node.addChild(look.zone.node)
            look.shimmer.forEach { node.addChild($0.node) }
        }
    }

    func draw(_ f: CyclerFrame, glows: GlowPool) {
        for (k, look) in looks.enumerated() {
            let place = look.planet.position(atStep: f.now), at = f.view.screen(place), hit = f.flashes.lens[k]
            let zone = look.planet.slingRadius, R = zone * f.view.scale
            let inside = f.game.state.probes.contains { p in f.game.place(p.id).map { ($0 - place).length < zone } ?? false } ? 1.0 : 0
            glows.glow(.cyan, at, R * 1.15, (0.05 + 0.07 * inside + 0.5 * hit) * (0.9 + 0.1 * sin(f.time * 9 + Double(k))))
            look.zone.show(at, radius: R, alpha: 0.07 + 0.12 * inside + 0.6 * hit)
            look.zone.node.setScale(1 - 0.12 * hit)
            for (q, arc) in look.shimmer.enumerated() {
                let n = Double(q)
                if hit > 0.02 {
                    arc.show(at, radius: R * (0.45 + 0.2 * n), .arcs(count: 1, arc: 1.1), alpha: hit * 0.8, turn: -(f.time * (2.2 + n) + n * 2.1))
                } else { arc.hide() }
            }

            // (as the hub of a panel it is set into a plate, and smaller; it is aimed at just as before)
            let r = Self.radius(of: look.planet, scale: f.view.scale) * (1 - (1 - Self.hubPart) * f.rings.hub(look.planet.id))
            look.ball.position = CGPoint(at)
            look.ball.size = CGSize(width: r * CyclerTextures.ballSpread, height: r * CyclerTextures.ballSpread)
            look.ball.zRotation = atan2(-place.y, -place.x)
            for half in look.ring {
                half.position = CGPoint(at)
                half.size = CGSize(width: r * CyclerTextures.ringSpread, height: r * CyclerTextures.ringSpread)
            }
        }
    }
}

/// Home: its aura with the rim that fills toward the next stage, the gold halo
/// that fills toward the next slot, a pip for each slot, and outside them its
/// seeds. What it takes in a minute shows as light: quiet blue, then a gold rim,
/// a second ring turning outside it, glints running round both, a white heart.
@MainActor
final class CyclerTide {
    let node = SKNode()
    let ballTexture: SKTexture
    private let ball: SKSpriteNode
    private let aura: CircleNode, rim: CircleNode, collector: CircleNode
    private let halo: CircleNode, filled: CircleNode
    private let reticle: CircleNode
    /// The light of its flow.
    private let warm: CircleNode, aurora: CircleNode
    private let seeds: MarkPool, seedRings: RingPool
    private let relayColor = Glow.gold.color, gateColor = Glow.cyan.color

    /// (tests) What is drawn of its seeds: relays' and the builder's marks, and rings: a gate's each, and the one round what is next.
    var seedsShown: (marks: Int, rings: Int) { (seeds.count, seedRings.count) }

    /// How big it is drawn, points.
    static func radius(of home: CyclerSystem.Planet, scale: Double) -> Double { max(7, home.drawnRadius * scale) }

    init(_ home: CyclerSystem.Planet, _ textures: CyclerTextures, z: Double) {
        ballTexture = CyclerTextures.ball(home.color, bands: home.hasBands)
        ball = SKSpriteNode(texture: ballTexture)
        ball.zPosition = z
        aura = CircleNode(.rgb(120, 200, 255), width: 1.2, z: z - 0.5)
        rim = CircleNode(.rgb(214, 240, 255), width: 1.6, z: z - 0.4)
        collector = CircleNode(.rgb(150, 220, 255), width: 1.6, z: z - 0.4)
        halo = CircleNode(.rgb(255, 200, 96), width: 2.5, z: z + 0.1)
        filled = CircleNode(.rgb(255, 210, 122), width: 2.5, z: z + 0.2)
        reticle = CircleNode(.rgb(216, 251, 255), width: 2, z: z + 0.2)
        warm = CircleNode(.rgb(255, 208, 120), width: 2.2, z: z - 0.4)
        aurora = CircleNode(.rgb(255, 226, 170), width: 1.8, z: z - 0.4)
        seeds = MarkPool(SeedKind.allCases.reduce(0) { $0 + Cycler.seedStages($1).count } + 1, textures, z: z + 0.2)
        // (a gate's seed is a ring, and the one flung next has another round it)
        seedRings = RingPool(Cycler.seedStages(.gate).count + 1, textures, z: z + 0.2)
        filled.node.blendMode = .alpha
        node.addChild(ball)
        for c in [aura, rim, collector, halo, filled, reticle, warm, aurora] { node.addChild(c.node) }
        for pool in [seeds, seedRings] as [SpritePool] { node.addChild(pool.node) }
    }

    /// How far the next stage is on, 0...1: by what is banked, or by Tide's best
    /// minute where the stage can come that way, whichever is further.
    static func stageProgress(_ s: CyclerState) -> Double {
        let scale = s.config.stageScale
        guard scale > 0, s.stage < Cycler.stages.count else { return 0 }
        let next = Cycler.stages[s.stage], from = s.stage > 0 ? Cycler.stages[s.stage - 1].total * scale : 0
        let banked = (s.total - from) / (next.total * scale - from), best = next.flow.map { s.flow.peak / ($0 * scale) } ?? 0
        return max(0, min(1, max(banked, best)))
    }

    func draw(_ f: CyclerFrame, under: GlowPool, over: GlowPool) {
        let s = f.game.state, flashes = f.flashes, place = f.game.system.home.position(atStep: f.now), at = f.view.screen(place), time = f.time
        let R = s.aura * f.view.scale, r = Self.radius(of: f.game.system.home, scale: f.view.scale), grown = s.stage >= 1 ? 1.0 : 0
        under.glow(.blue, at, R * 1.25, 0.34 + 0.1 * grown + 0.05 * sin(time * 1.3))
        under.glow(.gold, at, R * 1.3, 0.6 * flashes.home + 0.6 * flashes.slot)
        under.glow(.white, at, R * 1.9, 0.5 * flashes.stage)
        aura.show(at, radius: R, alpha: 0.2 + 0.4 * flashes.home)
        drawFlow(f, at, R, r, under: under, over: over)
        // The collector, once it has grown: a second ring turning inside the aura.
        if grown > 0 { collector.show(at, radius: R * 0.9, .dashes(9, 13), alpha: 0.4, turn: time * 9 / (R * 0.9)) } else { collector.hide() }
        let stage = Self.stageProgress(s)
        if stage > 0.004 { rim.show(at, radius: R, .part(stage), alpha: 0.5) } else { rim.hide() }

        ball.position = CGPoint(at)
        ball.size = CGSize(width: r * CyclerTextures.ballSpread, height: r * CyclerTextures.ballSpread)
        ball.zRotation = atan2(-place.y, -place.x)

        // In hand: the next pull launches from here.
        let picked = f.game.picked.flatMap { $0.thing == .tide ? $0 : nil }
        if f.game.aim?.target == .tide || picked != nil {
            let fade = f.game.aim != nil ? 1 : picked.map { max(0, min(1, ($0.until - time) / 1.2)) } ?? 0
            reticle.show(at, radius: r + 24, .arcs(count: 4, arc: 0.95), alpha: 0.9 * fade, turn: -time * 0.7)
        } else { reticle.hide() }

        let near = r + 6, next = min(1, s.banked / s.goal)
        halo.show(at, radius: near, alpha: 0.14)
        if next > 0.005 { filled.show(at, radius: near, .part(next)) } else { filled.hide() }

        // One pip a slot: bright when a probe is ready, dim while it is out. The next to fly is first; a heavy one is big and gold.
        let ready = s.slotsReady, load = f.game.load, far = near + 8, shake = flashes.empty * 3 * sin(time * 60)
        for i in 0..<s.slots {
            let n = Double(i), a = -(time * 0.25 + n * 2 * .pi / Double(s.slots))
            let pip = Vec2(at.x + shake + far * cos(a), at.y + far * sin(a))
            if i < ready {
                if i == 0, load == .heavy {
                    over.glow(.gold, pip, 14 + 2 * sin(time * 3), 1)
                    over.glow(.white, pip, 6.5, 1)
                } else {
                    over.glow(.cyan, pip, 9 + 1.5 * sin(time * 3 + n), 0.95)
                    over.glow(.white, pip, 4.5, 1)
                }
            } else {
                over.glow(flashes.empty > 0 ? .crimson : .blue, pip, 5.5, 0.4 + 0.5 * flashes.empty)
            }
        }
        drawSeeds(f, at, far: far + 14, load, over)
    }

    private func drawFlow(_ f: CyclerFrame, _ at: Vec2, _ R: Double, _ r: Double, under: GlowPool, over: GlowPool) {
        let rim = f.flow.rim, second = f.flow.aurora, shine = f.flow.shine, beyond = f.flow.beyond, time = f.time
        if rim > 0.01 {
            under.glow(.gold, at, R * 1.35, 0.3 * rim + 0.2 * second)
            warm.show(at, radius: R * 1.04, alpha: 0.85 * rim)
            under.glow(.white, at, r * (2.2 + 1.8 * rim + 1.5 * shine), 0.3 * rim + 0.3 * shine + 0.2 * beyond)
        } else { warm.hide() }
        if second > 0.01 {
            aurora.show(at, radius: R * 1.17, .dashes(14, 10, 3, 10), alpha: 0.8 * second, turn: -(time * 16 / (R * 1.17)).truncatingRemainder(dividingBy: 2 * .pi))
            under.glow(.gold, at, R * 2, (0.26 * second + 0.2 * shine) * (0.85 + 0.15 * sin(time * 1.7)))
        } else { aurora.hide() }
        guard shine > 0.01 else { return }
        // More than all of it: wider, and never as bright as it can be drawn.
        under.glow(.gold, at, R * (2 + 1.4 * beyond), 0.24 * beyond)
        for q in 0..<7 {
            let n = Double(q), odd = q % 2 == 1, a = -(time * (odd ? 0.5 : -0.36) + n * 2 * .pi / 7), far = R * (odd ? 1.17 : 1.04)
            over.glint(at + Vec2(cos(a), sin(a)) * far, 10 + 7 * shine + 6 * beyond, shine * (0.55 + 0.45 * sin(time * 3.1 + n * 1.9)))
        }
    }

    /// Seeds, on a ring of their own turning the other way: a gold diamond for a
    /// relay, a cyan ring for a gate, and the builder, bigger. Bright at home, an outline while away; the
    /// one chosen to be flung next is bigger, with a ring round it.
    private func drawSeeds(_ f: CyclerFrame, _ at: Vec2, far: Double, _ load: Load, _ over: GlowPool) {
        let s = f.game.state, time = f.time
        seeds.begin()
        seedRings.begin()
        defer {
            seeds.end()
            seedRings.end()
        }
        let relays = s.seedsOwned(.relay), owned = relays + s.seedsOwned(.gate), all = owned + (s.hasBuilder ? 1 : 0)
        guard all > 0 else { return }
        let relaysHome = s.seedsReady(.relay), gatesHome = s.seedsReady(.gate)
        for i in 0..<all {
            let isBuilder = i == owned, isGate = !isBuilder && i >= relays, k = isGate ? i - relays : i
            let isHome = isBuilder ? s.isBuilderReady : k < (isGate ? gatesHome : relaysHome)
            let isNext = isHome && (isBuilder ? load == .builder : k == 0 && load == .seed(isGate ? .gate : .relay))
            let a = time * 0.18 - Double(i) * 2 * .pi / Double(all) - 0.6, p = at + Vec2(cos(a), sin(a)) * far
            let size = isNext ? 6.5 + 0.8 * sin(time * 4) : 4.5, color = isGate ? gateColor : relayColor, alpha = isHome ? 1 : 0.35
            if isHome {
                over.glow(isGate ? .cyan : .gold, p, isNext ? 17 : 11, 0.95)
                over.glow(.white, p, isNext ? 6 : 4, 1)
            }
            if isBuilder { seeds.mark(.builder, p, angle: time * 0.2, size: size * 1.35 / CyclerTextures.diamondRadius, color: CyclerRingsView.color, alpha) }
            else if isGate { seedRings.ring(p, size * 0.85, width: isHome ? 1.6 : 1, color, alpha) }
            else { seeds.mark(.diamond, p, angle: -time * 0.5, size: size / CyclerTextures.diamondRadius, color: color, alpha) }
            if isNext { seedRings.ring(p, isBuilder ? 14 : 12, width: 1.2, color, 0.8) }
        }
    }
}

/// A comet: a white-violet head, a glittering tail of the dust still on it, and a faint line of where it is going.
@MainActor
enum CyclerCometLook {
    private static let tail = SKColor.rgb(176, 160, 255)

    static func draw(_ f: CyclerFrame, glows: GlowPool, lines: LinePool) {
        let s = f.game.state, dt = Cycler.engine.dt, t = f.now * dt, time = f.time
        guard let comet = Comet.present(at: t, config: s.config, system: s.system) else { return }
        // Fades in and out at the edge of the system.
        let edge = min(1, max(0, (comet.span - abs(t - comet.periapsisTime)) / 2.5))
        // Where it is going: brighter while a hand is on something, which is when it matters.
        let lead = (f.game.aim != nil || f.game.picked != nil ? 0.55 : 0.22) * edge
        for i in 1...26 {
            let then = t + Double(i) * 0.45
            guard comet.isPresent(at: then) else { break }
            glows.glow(.violet, f.view.screen(comet.position(at: then), atStep: then / dt), 3.2, lead * (1 - Double(i) / 27))
        }
        // The tail: first a long soft plume, then the dust itself.
        let head = f.view.screen(comet.position(at: t))
        var last = head
        for i in 1...26 {
            let at = f.view.screen(comet.position(at: t - Double(i) * Cycler.cometLag * 0.8)), q = 1 - Double(i) / 27
            lines.line(last, at, 4 + 9 * (1 - q), tail, 0.13 * q * edge)
            lines.line(last, at, 0.8 + 1.6 * q, tail, 0.7 * q * q * edge)
            last = at
        }
        for j in (0..<Cycler.cometMotes).reversed() {
            let left = s.comet.number == comet.number ? s.comet.ore[j] / Comet.fullOre(j) : 1
            guard left > 0 else { continue }
            let at = f.view.screen(comet.position(at: t - Double(j) * Cycler.cometLag)), twinkle = 0.7 + 0.3 * sin(time * 9 + Double(j) * 1.9)
            glows.glow(j % 2 == 1 ? .violet : .white, at, (j > 0 ? 7 : 12) * (0.6 + 0.4 * left), (0.35 + 0.6 * left) * twinkle * edge)
            if j > 0 { glows.glint(at, 9, 0.8 * left * twinkle * edge) }
        }
        glows.glow(.violet, head, 34, 0.7 * edge)
        glows.glow(.white, head, 12, edge)
        glows.glint(head, 34 + 5 * sin(time * 5), 0.9 * edge)
    }
}
