import CyclerCore
import Foundation
import SlingCore
import SpriteKit

/// Round the probe in hand, for as long as it is: a slowly turning reticle in
/// its own colour, a tick ahead and a shorter one behind (the two ways a push
/// changes an orbit most), its skim reach, and the nudges it has left.
@MainActor
final class CyclerReticle {
    /// Below this part of a tank, fuel is drawn in `lowFuel`.
    static let low = 0.2
    static let lowFuel = SKColor.rgb(255, 154, 106)

    let node = SKNode()
    private let arcs: CircleNode, fuel: CircleNode
    private let rings: RingPool, ticks: LinePool
    private let hues = Glow.allCases.map(\.color)
    private let enough = SKColor.rgb(234, 252, 255)
    private static let radius = 22.0, gauge = 15.0

    init(_ textures: CyclerTextures, z: Double) {
        arcs = CircleNode(.white, width: 2, z: z + 0.1)
        fuel = CircleNode(.white, width: 2.4, z: z + 0.2)
        rings = RingPool(3, textures, z: z)
        ticks = LinePool(2, textures, skirt: false, z: z + 0.1)
        for c in [arcs, fuel] { c.node.blendMode = .alpha }
        for child in [arcs.node, fuel.node, rings.node, ticks.node] { node.addChild(child) }
        node.isHidden = true
    }

    /// (tests)
    var isShowing: Bool { !node.isHidden }

    func draw(_ f: CyclerFrame) {
        let game = f.game, aimed = game.aim?.probe, picked = game.picked.flatMap { $0.probe == nil ? nil : $0 }
        // It fades as the pick is about to lapse.
        let fade = aimed != nil ? 1 : picked.map { max(0, min(1, ($0.until - f.time) / 1.2)) } ?? 0
        guard fade > 0.004, let id = aimed ?? picked?.probe, let probe = game.state.probe(id), let place = game.place(id),
              let body = game.session.world.body(id) else {
            if !node.isHidden { node.isHidden = true }
            return
        }
        node.isHidden = false
        node.alpha = fade
        // (the builder is big enough to be seen inside it)
        let clear = probe.isBuilder ? CyclerBuilder.radius(scale: f.view.scale) + 8 : 0
        let at = f.view.screen(place), config = game.state.config, hue = hues[Glow.accent(of: probe).rawValue]
        let gauge = max(Self.gauge, clear), R = gauge + Self.radius - Self.gauge
        rings.begin()
        // Just picked: a ring from outside the thumb closes onto it.
        if let picked, picked.probe == id, f.time - picked.since < 0.4 {
            let left = 1 - (f.time - picked.since) / 0.4
            rings.ring(at, R + (66 - R) * left * left * left, width: 2.5, hue, 0.95 * left)
        }
        rings.ring(at, max(R + 6, probe.isProbe ? probe.reach(config) * f.view.scale : 0), width: 1, hue, 0.16)
        rings.ring(at, gauge, width: 2.4, .white, 0.14)
        rings.end()
        arcs.tint(hue)
        arcs.show(at, radius: R, .arcs(count: 4, arc: 0.92), alpha: 0.95, turn: -f.time * 0.55)

        let speed = body.velocity.length, way = speed > 0 ? body.velocity * (1 / speed) : Vec2(1, 0)
        ticks.begin()
        ticks.line(at + way * (R + 3), at + way * (R + 10), 2.2, .white, 1)
        ticks.line(at - way * (R + 3), at - way * (R + 7), 1.6, hue, 0.7)
        ticks.end()

        let left = probe.fuel / probe.tank(config)
        fuel.tint(left < Self.low ? Self.lowFuel : enough)
        if left > 0.004 { fuel.show(at, radius: gauge, .part(min(1, left))) } else { fuel.hide() }
    }
}
