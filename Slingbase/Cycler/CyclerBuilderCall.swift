import CyclerCore
import SlingCore
import SpriteKit

/// A builder is ready at Tide (0035): a bloom there, or at the screen's edge
/// towards it, and the builder's chip calling until it is touched. Rings of
/// light go out with it; those are sparks. The picture only.
struct CyclerBuilderCall {
    /// How long the bloom takes to fade, s: the usual, and the last builder's.
    static let bloomSeconds = 1.5, lastBloomSeconds = 2.4
    /// It comes up to full in this, s (longer with Reduce Motion: a plain fade in and out).
    static let riseSeconds = 0.12, stillRiseSeconds = 0.35
    /// How long the chip calls, counted while it is on screen.
    static let chipSeconds = 6.0
    /// The chip's beats, radians a second: 1.4 a second, under the 3 there may be.
    static let beat = 9.0

    /// Since the bloom began, s; nil when there is none.
    private(set) var age: Double?
    /// The last builder there will be.
    private(set) var isLast = false
    /// How long the chip has yet to call.
    private(set) var chipLeft = 0.0

    var duration: Double { isLast ? Self.lastBloomSeconds : Self.bloomSeconds }

    /// Is this builder the last: only one planet left to convert?
    static func isLast(_ s: CyclerState) -> Bool { s.system.slingers.count { s.rings[$0.id] == nil } <= 1 }

    mutating func ready(isLast: Bool) {
        self.isLast = isLast
        age = 0
        chipLeft = Self.chipSeconds
    }

    /// The chip has been used: it calls no more.
    mutating func answered() { chipLeft = 0 }

    /// A frame. `isChipUp`: the chip is there to be seen. `isTouched`: a finger is on it.
    /// `isHome`: the builder is still there to be flung.
    mutating func frame(_ seconds: Double, isChipUp: Bool, isTouched: Bool, isHome: Bool) {
        if let now = age { age = now + seconds < duration ? now + seconds : nil }
        if isTouched || !isHome { chipLeft = 0 }
        else if isChipUp { chipLeft = max(0, chipLeft - seconds) }
    }

    /// The bloom now: how bright, 0...1, and how far it has swollen, 0...1.
    /// With Reduce Motion it is its full size from the start and only fades.
    func bloom(reducesMotion: Bool) -> (alpha: Double, swell: Double)? {
        guard let age else { return nil }
        let rise = min(1, age / (reducesMotion ? Self.stillRiseSeconds : Self.riseSeconds)), left = max(0, 1 - age / duration)
        return (rise * left * (2 - left), reducesMotion ? 1 : 1 - left * left * left)
    }

    /// How hard the chip is calling, 0...1: beating, or steady with Reduce Motion.
    func chip(time: Double, reducesMotion: Bool) -> Double {
        guard chipLeft > 0 else { return 0 }
        let fade = min(1, chipLeft)
        return fade * (reducesMotion ? 1 : 0.55 + 0.45 * sin(time * Self.beat))
    }
}

/// The light of it: at Tide if it is on screen, else at the edge of the screen
/// nearest it. The camera stays where the player has it.
@MainActor
final class CyclerBuilderBloom {
    private let glows: GlowPool
    var node: SKNode { glows.node }

    init(_ textures: CyclerTextures, z: Double) { glows = GlowPool(3, textures, z: z) }

    #if DEBUG
    /// Tests: the lights showing.
    private(set) var shownForTesting: [(glow: Glow, at: Vec2, radius: Double, alpha: Double)] = []
    #endif

    /// `tide`: where it is on screen; `aura`: its reach, points. `size`: the screen's.
    func draw(_ call: CyclerBuilderCall, tide: Vec2, aura: Double, size: CGSize, reducesMotion: Bool) {
        #if DEBUG
        shownForTesting.removeAll(keepingCapacity: true)
        #endif
        glows.begin()
        defer { glows.end() }
        guard let (alpha, swell) = call.bloom(reducesMotion: reducesMotion) else { return }
        let at = Vec2(max(-size.width / 2, min(size.width / 2, tide.x)), max(-size.height / 2, min(size.height / 2, tide.y)))
        let wide = min(size.width, size.height), isOff = at != tide
        // Well past its aura however far out the view is, and never the whole of a screen close in.
        // At the edge half of it is cut off, and a small one there passes for a star: it is wider.
        let near = min(max(size.width, size.height) * 0.7, max(wide * 0.5, aura * 2.6))
        let full = (isOff ? max(near, wide * 1.4) : near) * (call.isLast ? 1.35 : 1)
        let radius = full * (0.35 + 0.65 * swell)
        light(call.isLast ? .sky : .gold, at, radius, alpha * (call.isLast ? 1 : 0.85))
        light(.white, at, radius * (call.isLast ? 0.5 : 0.36), alpha * (call.isLast ? 0.9 : 0.6))
        // The last one's reaches further still.
        if call.isLast { light(.sky, at, radius * 1.7, alpha * 0.45) }
    }

    private func light(_ glow: Glow, _ at: Vec2, _ radius: Double, _ alpha: Double) {
        glows.glow(glow, at, radius, alpha)
        #if DEBUG
        shownForTesting.append((glow, at, radius, alpha))
        #endif
    }
}
