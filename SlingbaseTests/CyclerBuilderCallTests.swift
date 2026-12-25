import CyclerCore
import Foundation
import SlingCore
import SpriteKit
import Testing
@testable import Slingbase

/// A builder ready at Tide is an event (0035): a bloom, rings across the
/// system, and its chip calling until touched.
@MainActor
struct CyclerBuilderCallTests {
    private nonisolated static let phone = CGSize(width: 390, height: 844)

    /// A game at the builder stage, `converted` planets ringed, Tide in hand.
    private func ready(converted: Int = 0, reducesMotion: Bool = false, size: CGSize = phone) -> CyclerPlayer {
        var p = CyclerPlayer.late(rings: Array(repeating: 1, count: converted), size: size)
        p.scene.reducesMotion = { reducesMotion }
        p.frames(2)
        p.game.pick(.tide)
        p.frames(40)
        return p
    }

    private func brightest(_ p: CyclerPlayer) -> Double { p.scene.bloomForTesting.map(\.alpha).max() ?? 0 }
    private func widest(_ p: CyclerPlayer) -> Double { p.scene.bloomForTesting.map(\.radius).max() ?? 0 }

    @Test func itBloomsSendsOutRingsAndCallsFromTheChip() throws {
        var p = ready()
        let chip = try #require(p.scene.chipForTesting(.builder))
        #expect(p.scene.bloomForTesting.isEmpty && chip.glow.alpha == 0)
        let before = p.scene.ringsLitForTesting
        p.game.onEvent?(.builderReady)
        p.frames(1)
        let start = widest(p)
        p.frames(20)
        #expect(p.scene.ringsLitForTesting - before == 6)
        #expect(brightest(p) > 0.5 && widest(p) > start, "it swells")
        #expect(widest(p) > p.game.state.aura * 2 * p.scene.frameCamera.camera.scale, "well past its aura")
        #expect(chip.glow.alpha > 0 && chip.look.thick > 0)
        p.frames(90)
        #expect(p.scene.bloomForTesting.isEmpty, "gone in a second and a half or so")
        #expect(chip.glow.alpha > 0, "the chip calls on")
    }

    /// The first builder comes with its stage, with no `.builderReady`.
    @Test(arguments: [false, true])
    func theFirstBuilderArrivesTheSameWay(reducesMotion: Bool) throws {
        var p = CyclerPlayer(scene: CyclerScene(game: CyclerGame(session: CyclerSession(stage: Cycler.builderStage))))
        p.scene.reducesMotion = { reducesMotion }
        p.frames(2)
        let before = p.scene.ringsLitForTesting
        p.game.onEvent?(.stage(Cycler.builderStage))
        p.frames(20)
        // (the stage's own four, and the builder's six)
        #expect(p.scene.ringsLitForTesting - before == (reducesMotion ? 0 : 10))
        #expect(brightest(p) > 0.5)
        p.frames(20)
        let chip = try #require(p.scene.chipForTesting(.builder))
        #expect(chip.glow.alpha > 0, "and its chip calls")
    }

    @Test func theChipStopsAfterATime() throws {
        var p = ready()
        let chip = try #require(p.scene.chipForTesting(.builder))
        p.game.onEvent?(.builderReady)
        for _ in 0..<Int(CyclerBuilderCall.chipSeconds) - 1 {
            p.game.pick(.tide)
            p.frames(60)
        }
        #expect(chip.glow.alpha > 0)
        for _ in 0..<2 {
            p.game.pick(.tide)
            p.frames(60)
        }
        #expect(chip.glow.alpha == 0 && p.scene.builderCallForTesting.chipLeft == 0)
    }

    @Test func aTouchOnTheChipStopsIt() throws {
        var p = ready()
        let chip = try #require(p.scene.chipForTesting(.builder))
        p.game.onEvent?(.builderReady)
        p.frames(10)
        #expect(chip.glow.alpha > 0)
        p.tap(p.pill(.builder))
        p.frames(1)
        #expect(chip.glow.alpha == 0 && p.scene.builderCallForTesting.chipLeft == 0)
    }

    /// VoiceOver uses the button with no finger on it.
    @Test func usingTheChipThroughVoiceOverStopsIt() throws {
        var p = ready()
        let chip = try #require(p.scene.chipForTesting(.builder))
        p.game.onEvent?(.builderReady)
        p.frames(10)
        #expect(chip.glow.alpha > 0)
        p.scene.act(.builder)
        p.frames(1)
        #expect(chip.glow.alpha == 0 && p.scene.builderCallForTesting.chipLeft == 0)
    }

    /// The time it calls for is time it can be seen.
    @Test func theChipWaitsForThePillToBeUp() {
        var call = CyclerBuilderCall()
        call.ready(isLast: false)
        call.frame(60, isChipUp: false, isTouched: false, isHome: true)
        #expect(call.chipLeft == CyclerBuilderCall.chipSeconds)
        call.frame(1, isChipUp: true, isTouched: false, isHome: true)
        #expect(call.chipLeft == CyclerBuilderCall.chipSeconds - 1)
        call.frame(1, isChipUp: false, isTouched: false, isHome: false)
        #expect(call.chipLeft == 0, "flung: nothing left to call for")
    }

    @Test func theLastOneIsStronger() throws {
        let most = CyclerSystem.classic.slingers.count - 1
        var usual = ready(), last = ready(converted: most)
        var lit: [Int] = []
        for i in 0..<2 {
            var p = i == 0 ? usual : last
            let before = p.scene.ringsLitForTesting
            p.game.onEvent?(.builderReady)
            p.frames(20)
            lit.append(p.scene.ringsLitForTesting - before)
            if i == 0 { usual = p } else { last = p }
        }
        #expect(!usual.scene.builderCallForTesting.isLast && last.scene.builderCallForTesting.isLast)
        #expect(lit[1] > lit[0])
        #expect(widest(last) > widest(usual))
        #expect(last.scene.bloomForTesting.first?.glow == .sky && usual.scene.bloomForTesting.first?.glow == .gold, "Tide's blue-white")
        last.frames(90)
        #expect(!last.scene.bloomForTesting.isEmpty, "and longer")
    }

    @Test func withReducedMotionItFadesWhereItIsAndTheChipIsSteady() throws {
        var p = ready(reducesMotion: true)
        let chip = try #require(p.scene.chipForTesting(.builder)), before = p.scene.ringsLitForTesting
        p.game.onEvent?(.builderReady)
        p.frames(5)
        let early = (widest(p), brightest(p)), glow = chip.glow.alpha
        p.frames(20)
        #expect(p.scene.ringsLitForTesting == before, "nothing travels")
        #expect(widest(p) == early.0 && brightest(p) > early.1, "a plain fade")
        #expect(glow == 1 && chip.glow.alpha == 1)
    }

    /// Off screen it shows at the edge towards Tide, and the view stays put.
    @Test(arguments: [phone, CGSize(width: 844, height: 390)])
    func offScreenItShowsAtTheEdge(size: CGSize) throws {
        var p = ready(size: size)
        p.game.unpick()
        p.scene.pan(by: Vec2(2000, -1500))
        p.frames(2)
        let camera = p.scene.frameCamera.camera, tide = p.tide
        try #require(abs(tide.x) > size.width / 2 || abs(tide.y) > size.height / 2)
        p.game.onEvent?(.builderReady)
        p.frames(20)
        let at = try #require(p.scene.bloomForTesting.first).at
        #expect(abs(at.x) <= size.width / 2 && abs(at.y) <= size.height / 2)
        #expect(abs(abs(at.x) - size.width / 2) < 1 || abs(abs(at.y) - size.height / 2) < 1)
        #expect(at.x * tide.x + at.y * tide.y > 0)
        #expect(widest(p) > min(size.width, size.height) * 0.8, "wide enough to read with half of it cut off")
        #expect(p.scene.frameCamera.camera == camera)
    }
}
