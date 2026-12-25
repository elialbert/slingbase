import CyclerCore
import Foundation
import SlingCore
import SpriteKit
import Testing
@testable import Slingbase

/// The light of closed rings (0034): the flare, what stays lit, and how wild it gets.
@MainActor
struct CyclerFrenzyTests {
    typealias Tuning = CyclerFrenzy.Tuning
    static let five = (1...60).lazy.map { CyclerSystem.generated(seed: $0) }.first { $0.planets.count == CyclerSystem.mostPlanets }!

    private static func light(_ rings: [Double], _ system: CyclerSystem = .classic) -> (light: CyclerRingLight, state: CyclerState) {
        let state = CyclerSession(system: system, stage: Cycler.builderStage, rings: rings).state
        return (CyclerRingLight(state.rings), state)
    }

    // MARK: The flare

    /// By ore a probe brings: the ring that closes flares, once, for as long as it should, and then it is lit.
    @Test func aRingThatClosesFlaresAndStaysLit() throws {
        var p = CyclerPlayer.late(rings: [0.995], speed: 20), closed: BodyID?
        p.scene.reducesMotion = { false }
        p.scene.onEvent = { if case let .ringClosed(planet) = $0 { closed = planet } }
        for (degrees, dv) in [(0.0, 11.0), (30, 6), (60, 5), (90, 7), (150, 4)] {
            let a = p.ahead + degrees * .pi / 180
            p.game.commit(.launch(Launch(direction: Vec2(cos(a), sin(a)), dv: dv)))
            p.game.skip(steps: 12)
        }
        #expect(p.scene.frenzy.rings[0].lit == 0 && p.scene.frenzy.level == 0)
        for _ in 0..<4000 where closed == nil {
            #expect(p.scene.frenzy.rings.allSatisfy { $0.flare == nil })
            p.frames(1)
        }
        #expect(closed == p.game.state.rings[0].planet)
        // (as its seam is seen to close, which is soon)
        var waited = 0
        while p.scene.frenzy.rings[0].flare == nil, waited < 90 { (p.frames(1), waited += 1) }
        let flare = try #require(p.scene.frenzy.rings[0].flare)
        #expect(flare.wave == 0 && flare.size == 1.0 / 3)
        #expect((1.5...2.5).contains(flare.seconds))
        var frames = 0, shocks = 0, lights = 0
        while let now = p.scene.frenzy.rings[0].flare, frames < 400 {
            #expect(p.scene.frenzy.rings[0].lit == 1)
            if now.shock != nil { shocks += 1 }
            lights = max(lights, p.scene.blazeForTesting.lightsShown)
            p.frames(1)
            frames += 1
        }
        #expect(abs(Double(frames) / 60 - flare.seconds) < 0.1 && shocks > 20 && lights > 2)
        #expect(p.scene.frenzy.rings[0].lit == 1 && p.scene.frenzy.glow(0) > 0 && p.scene.blazeForTesting.isSheetShowing)
        p.frames(120)
        #expect(p.scene.frenzy.rings[0].flare == nil, "once")
    }

    @Test func eachFlareIsBiggerThanTheOneBefore() {
        let all = (1...5).map { CyclerFrenzy.Flare(size: Double($0) / 5, radius: 200, reach: 900) }
        for (a, b) in zip(all, all.dropFirst()) { #expect(b.power > a.power && b.seconds > a.seconds) }
        #expect(all.allSatisfy { (1.5...2.5).contains($0.seconds) })
    }

    /// What it lights goes up once and comes down once, with no jump on the way: nothing in it can flicker.
    @Test func aFlareSwellsAndDiesAwayOnce() {
        let (light, state) = Self.light([1])
        var frenzy = CyclerFrenzy(light, in: state)
        frenzy.flareAgain()
        var blooms: [Double] = [], kicks: [Double] = [], flashes: [Double] = []
        repeat {
            frenzy.frame(1.0 / 120, light, in: state, reducesMotion: false)
            blooms.append(frenzy.rings[0].flare?.bloom ?? 0)
            kicks.append(frenzy.kick)
            flashes.append(frenzy.flash(at: 165))
        } while frenzy.rings[0].flare != nil
        for values in [blooms, kicks, flashes] {
            #expect(values.max()! > 0.3 && values.last == 0)
            let top = values.firstIndex(of: values.max()!)!
            #expect(zip(values[...top], values[...top].dropFirst()).allSatisfy { $1 >= $0 })
            #expect(zip(values[top...], values[top...].dropFirst()).allSatisfy { $1 <= $0 })
        }
    }

    /// It goes into the star and its glow after it: nothing of it is cut off as the front arrives.
    @Test func theShockGoesIntoTheStarSmoothly() {
        var p = CyclerPlayer.late(rings: [1])
        p.scene.reducesMotion = { false }
        p.scene.flareHeldAt = 99
        var last: Double?, crossed = false
        for _ in 0..<400 {
            p.frames(1, every: 1.0 / 120)
            let (inward, strength) = p.scene.blazeForTesting.shockShown
            guard strength > 0.01 else { if last == nil { continue } else { break } }
            if let last {
                #expect(inward < last && last - inward < 15)
                if last > 0, inward <= 0 { crossed = true }
            }
            last = inward
        }
        #expect(crossed && last! < -100, "its front goes on past the star, and what follows it fades")
    }

    /// A ring that closes while another's shock is on its way takes nothing from that until it has one of its own.
    @Test func aSecondFlareLeavesTheFirstItsShock() throws {
        let (light, state) = Self.light([1, 1]), one = Self.light([1, 0.9])
        var frenzy = CyclerFrenzy(one.light, in: one.state)
        frenzy.flareAgain()
        while frenzy.shocking == nil { frenzy.frame(1.0 / 120, one.light, in: one.state, reducesMotion: false) }
        let first = try #require(frenzy.shocking), place = first.radius + 60
        while frenzy.flash(at: place) == 0 { frenzy.frame(1.0 / 120, one.light, in: one.state, reducesMotion: false) }
        let before = frenzy.flash(at: place)
        frenzy.frame(1.0 / 120, light, in: state, reducesMotion: false)
        #expect(frenzy.rings[1].flare != nil && frenzy.rings[1].flare?.shock == nil)
        #expect(frenzy.shocking?.radius == first.radius && abs(frenzy.flash(at: place) - before) < 0.3 && frenzy.flash(at: place) > 0)
        while frenzy.rings[1].flare?.shock == nil { frenzy.frame(1.0 / 120, light, in: state, reducesMotion: false) }
        #expect(frenzy.shocking?.radius == state.rings[1].track.radius)
    }

    // MARK: The level

    @Test func theLevelIsClosedRingsOverAllAndThenHomes() {
        func level(_ rings: [Double]) -> Double { CyclerFrenzy.level(of: Self.light(rings, Self.five).state.rings, planets: 5) }
        #expect(level([]) == 0 && level([0.9]) == 0)
        #expect(level([1]) == 0.2 && level([1, 0.7, 1]) == 0.4 && level([1, 1, 1, 0.99]) == 0.6)
        // (home's has only just begun)
        #expect((0.8..<0.85).contains(level([1, 1, 1, 1])))
        #expect(abs(level([1, 1, 1, 1, 0.5]) - 0.9) < 1e-9 && level([1, 1, 1, 1, 0.99]) > 0.99)
        #expect(CyclerFrenzy.level(of: CyclerEndingTests.finished().session.state.rings, planets: CyclerEndingTests.finished().session.state.system.planets.count) == 1)
    }

    /// A game opened again is as lit as it was, at once, and nothing flares.
    @Test(arguments: [false, true]) func aLoadedGameIsLitAtItsLevel(reducesMotion: Bool) throws {
        var p = CyclerPlayer(scene: CyclerScene(game: CyclerGame(session: CyclerSession(system: Self.five, stage: Cycler.builderStage, rings: [1, 1, 0.5]))))
        p.scene.reducesMotion = { reducesMotion }
        let again = try CyclerSave(data: p.scene.save.encoded())
        var q = CyclerPlayer(scene: CyclerScene(again))
        q.scene.reducesMotion = { reducesMotion }
        #expect(q.scene.frenzy.level == 0.4 && q.scene.frenzy.rings.map(\.lit) == [1, 1, 0, 0, 0])
        for _ in 0..<120 {
            q.frames(1)
            #expect(q.scene.frenzy.rings.allSatisfy { $0.flare == nil } && q.scene.frenzy.level == 0.4)
        }
        p.frames(1)
        #expect(p.scene.blazeForTesting.isSheetShowing && q.scene.blazeForTesting.isSheetShowing)
    }

    /// No ring closed: nothing of it is drawn.
    @Test func beforeTheFirstRingThereIsNothing() {
        var p = CyclerPlayer.late(rings: [0.9])
        p.frames(10)
        #expect(!p.scene.blazeForTesting.isSheetShowing && p.scene.blazeForTesting.lightsShown == 0 && p.scene.blazeForTesting.linesShown == 0)
        #expect(p.scene.frenzy.star == 1)
    }

    // MARK: Reduce Motion, and no strobing

    @Test func withReduceMotionTheLightIsSteady() {
        let (light, state) = Self.light([1, 1, 1, 1, 0.5], Self.five)
        var frenzy = CyclerFrenzy(light, in: state)
        frenzy.frame(1.0 / 60, light, in: state, reducesMotion: true)
        let glows = (0..<4).map(frenzy.glow), star = frenzy.star
        for _ in 0..<600 {
            frenzy.frame(1.0 / 60, light, in: state, reducesMotion: true)
            #expect((0..<4).map(frenzy.glow) == glows && frenzy.star == star && frenzy.shimmer == 0)
            #expect(frenzy.arcs.allSatisfy { !$0.isAlive } && frenzy.rings.allSatisfy { $0.run == 0 && $0.flare == nil })
        }
        #expect(star > 1.5)
        // One that closes comes up to its light and no more: no wave, no shock.
        frenzy.flareAgain()
        var last = 0.0
        for _ in 0..<120 {
            frenzy.frame(1.0 / 60, light, in: state, reducesMotion: true)
            #expect(frenzy.rings[3].flare == nil && frenzy.rings[3].lit >= last && frenzy.kick == 0)
            last = frenzy.rings[3].lit
        }
        #expect(last == 1)
        // Brighter with the level.
        let less = Self.light([1], Self.five)
        var one = CyclerFrenzy(less.light, in: less.state)
        one.frame(1.0 / 60, less.light, in: less.state, reducesMotion: true)
        #expect(one.glow(0) < glows[0])

        var p = CyclerPlayer.late(Self.five, rings: [1, 1, 1, 1, 0.5])
        p.scene.reducesMotion = { true }
        p.frames(120)
        #expect(p.scene.blazeForTesting.linesShown == 0 && p.scene.blazeForTesting.lightsShown == 0 && p.scene.blazeForTesting.isSheetShowing)
    }

    /// Nothing comes and goes three times a second, at any level.
    @Test func nothingStrobes() {
        for rings in [[1.0], [1, 1], [1, 1, 1, 1, 0.99]] {
            let (light, state) = Self.light(rings, Self.five), frenzy = CyclerFrenzy(light, in: state)
            for radius in stride(from: 40.0, to: 700, by: 20) { #expect(frenzy.runRate(radius: radius) * Tuning.beads / (2 * .pi) < 2.5) }
        }
        #expect(Tuning.breathing.1 < 1 && 1 / Tuning.sparkleSeconds < 2 && 1 / Tuning.arcLife.0 <= 2)
        // The shimmer: what its numbers allow, and what is seen in many places at the top, second by second.
        for level in stride(from: 0.0, through: 1, by: 0.1) { #expect(CyclerFrenzy.seamsPassing(level: level) < 2.5) }
        for n in 0..<40 {
            let times = Self.seams(at: Vec2(900 * (CyclerFrenzy.chance(Double(n), 1) - 0.5), 900 * (CyclerFrenzy.chance(Double(n), 2) - 0.5)), seconds: 20)
            #expect(Double(times.count) / 20 < 2.5)
            for (i, time) in times.enumerated() { #expect(times[i...].count { $0 < time + 1 } <= 3) }
        }
        // An arc is never switched on or off.
        let (light, state) = Self.light([1, 1, 1, 1, 0.99], Self.five)
        var frenzy = CyclerFrenzy(light, in: state), before = [Double](repeating: 0, count: CyclerFrenzy.arcCount), most = 0
        for _ in 0..<1200 {
            frenzy.frame(1.0 / 120, light, in: state, reducesMotion: false)
            let now = frenzy.arcs.map(\.light)
            #expect(zip(before, now).allSatisfy { abs($0 - $1) < 0.15 })
            before = now
            most = max(most, now.count { $0 > 0 })
        }
        #expect(most > 5)
    }

    /// When a seam of the shimmer passes `place`, worked out as the shader does: it brightens and darkens again by enough to see.
    private static func seams(at place: Vec2, seconds: Double) -> [Double] {
        var times: [Double] = [], low = Double.infinity, high: Double?
        for step in 0..<Int(seconds * 60) {
            let t = Double(step) / 60, sweep = Tuning.sweep.1 * t, drift = Tuning.drift.1 * t
            var q = place * 0.021, bent = q, way = 1.0, sum = 0.0
            for _ in 0..<Tuning.layers {
                let x = q.x + sin(bent.y * Tuning.bend.0 + drift) + Tuning.leaning * cos(bent.y * Tuning.lean.0 - drift)
                let y = q.y + cos(bent.x * Tuning.bend.1 - drift) + Tuning.leaning * sin(bent.x * Tuning.lean.1 + drift)
                bent = Vec2(x, y)
                sum += 0.05 / (0.05 + abs(sin(x * Tuning.cut.0 + way * sweep) + cos(y * Tuning.cut.1)))
                way = -way
                q = Vec2(0.8 * q.x - 0.6 * q.y, 0.6 * q.x + 0.8 * q.y) * 1.23
            }
            let light = min(1.2, sum * 0.55)
            if let top = high {
                high = max(top, light)
                if light < top - 0.15 { (high, low) = (nil, light); times.append(t) }
            } else {
                low = min(low, light)
                if light > low + 0.15 { high = light }
            }
        }
        return times
    }

    // MARK: What the hand needs, and what it costs

    private static func nodes(_ node: SKNode) -> Int { node.children.reduce(node.children.count) { $0 + nodes($1) } }
    private static func depths(_ node: SKNode, _ z: CGFloat = 0) -> [CGFloat] {
        node.children.isEmpty ? [z + node.zPosition] : node.children.flatMap { depths($0, z + node.zPosition) }
    }

    /// The roads, what is aimed and picked, the probes and the pill are all in front of every bit of it, and at their full light.
    @Test func theHandIsAboveTheEffects() async throws {
        var p = CyclerPlayer.late(Self.five, rings: [1, 1, 1, 1, 0.5])
        p.scene.reducesMotion = { false }
        p.game.commit(.launch(Launch(direction: Vec2(cos(p.ahead), sin(p.ahead)), dv: 6)))
        p.game.skip(steps: 240)
        p.game.pick(.probe(try #require(p.game.state.probes.first?.id)))
        let game = p.game
        try await p.wait("no road") { game.look != nil }
        p.frames(60)
        // And it draws back for them; let go of, it comes again.
        #expect(p.scene.frenzy.hush > 0.95 && p.scene.frenzy.rest < 0.5)
        let highest = try #require(Self.depths(p.scene.blazeForTesting.node).max())
        #expect(p.scene.isReticleShowingForTesting && p.scene.roadPiecesForTesting.look > 0)
        for node in p.scene.handForTesting {
            #expect(try #require(Self.depths(node).min()) > highest && node.alpha == 1)
        }
        p.game.unpick()
        p.frames(120)
        #expect(p.scene.frenzy.hush < 0.05)
    }

    /// The most there is of it: one sheet, and what two pools hold, whose sprites each share one picture. No more nodes than before the first ring.
    @Test func itIsAFewDrawsAndNothingIsMade() {
        var none = CyclerPlayer.late(Self.five), all = CyclerPlayer.late(Self.five, rings: [1, 1, 1, 1, 0.99])
        for p in [none, all] { p.scene.reducesMotion = { false } }
        none.frames(10)
        all.frames(10)
        let nodes = Self.nodes(all.scene), blaze = all.scene.blazeForTesting
        #expect(nodes == Self.nodes(none.scene))
        #expect(Self.nodes(blaze.node) == 3 + CyclerFrenzyView.lightCount + CyclerFrenzyView.lineCount && Self.nodes(blaze.node) <= 310)
        var lights = 0, lines = 0
        for _ in 0..<900 {
            all.frames(1)
            (lights, lines) = (max(lights, blaze.lightsShown), max(lines, blaze.linesShown))
        }
        #expect(lines > 40 && lines <= CyclerFrenzyView.lineCount && lights > 15 && lights < CyclerFrenzyView.lightCount, "\(lines) lines, \(lights) lights")
        #expect(Self.nodes(all.scene) == nodes)
    }

    // MARK: The ending

    /// It goes on from as bright as it had become: from the level just before home's ring closes, and a game opened finished.
    @Test(arguments: [false, true]) func theEndingStartsFromTheFrenzy(isOpened: Bool) {
        var p = isOpened ? CyclerPlayer(scene: CyclerScene(CyclerEndingTests.finished())) : CyclerPlayer.late(rings: [1, 1, 1], speed: 20)
        p.scene.reducesMotion = { false }
        p.scene.onStartOver = {}
        if !isOpened {
            for (degrees, dv) in [(30.0, 6.0), (90, 11)] {
                let a = p.ahead + degrees * .pi / 180
                p.game.commit(.launch(Launch(direction: Vec2(cos(a), sin(a)), dv: dv)))
                p.game.skip(steps: 180)
            }
        }
        var level = 0.0, star = 0.0
        for _ in 0..<4000 where !p.scene.isEnding {
            p.frames(1)
            #expect(p.scene.frenzy.level >= level)
            level = p.scene.frenzy.level
        }
        #expect(p.scene.isEnding && level > 0.99)
        while let ending = p.scene.ending, ending.phase == .power {
            #expect(p.scene.frenzy.level >= level && p.scene.frenzy.star > 1.7)
            star = max(star, p.scene.frenzy.star)
            level = p.scene.frenzy.level
            p.frames(1)
        }
        // Home's own flare is part of the power-up; one opened finished has none.
        #expect(isOpened ? star < 1.8 : star > 2)
        for _ in 0..<600 where p.scene.ending?.isStarOut != true { p.frames(1) }
        #expect(p.scene.ending?.isStarOut == true && p.scene.blazeForTesting.isSheetHidden && p.scene.blazeForTesting.lightsShown == 0)
    }

    /// Home's ring is alight as it grows, and nowhere on it does that light go out or drop as it closes and the ending begins.
    @Test(arguments: [false, true]) func homesLightGoesOnAsItCloses(reducesMotion: Bool) {
        var p = CyclerPlayer.late(rings: [1, 1, 1], speed: 20), isWhole = false, after = 0
        p.scene.reducesMotion = { reducesMotion }
        p.scene.onStartOver = {}
        for (degrees, dv) in [(30.0, 6.0), (90, 11)] {
            let a = p.ahead + degrees * .pi / 180
            p.game.commit(.launch(Launch(direction: Vec2(cos(a), sin(a)), dv: dv)))
            p.game.skip(steps: 180)
        }
        p.frames(1)
        var last = p.scene.blazeForTesting.homeShown
        #expect(last > 0.7)
        for _ in 0..<4000 where after < 140 {
            p.frames(1)
            let now = p.scene.blazeForTesting.homeShown
            #expect(now > last * 0.97, "\(last) to \(now), \(after) frames after it closed")
            last = now
            isWhole = p.scene.ringLight.rings.last?.isWhole == true
            if isWhole { after += 1 }
        }
        #expect(isWhole && p.scene.isEnding && last > 2)
    }

    /// It can end from any level there was: here with none of it ever seen.
    @Test func aGameEndsWithReduceMotionToo() {
        var p = CyclerPlayer(scene: CyclerScene(CyclerEndingTests.finished())), over = 0
        p.scene.reducesMotion = { true }
        p.scene.onStartOver = { over += 1 }
        p.frames(240)
        #expect(over == 1 && p.scene.frenzy.level == 1 && p.scene.blazeForTesting.linesShown == 0)
    }
}
