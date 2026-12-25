import CyclerCore
import Foundation
import SlingCore
import SpriteKit
import Testing
@testable import Slingbase

/// Tide's chips: grey with nothing to fling, chosen or not (0032).
@MainActor
struct CyclerChipTests {
    private static let buttons: [CyclerPill.Button] = [.dart, .seed(.relay), .seed(.gate), .builder]
    /// A node's alpha is a `CGFloat` in and a `Float` inside.
    private func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.001 }

    /// Every chip, both of the dart's faces: chosen and empty it is as dim as
    /// any empty one, without the lit disc or the thick ring, and still to be told apart.
    @Test func anEmptyChipIsDimChosenOrNot() throws {
        let p = CyclerPlayer.staged()
        for button in Self.buttons {
            let chip = try #require(p.scene.chipForTesting(button))
            for face in 0..<(button == .dart ? 2 : 1) {
                func look(chosen: Bool, home: Bool) -> (chip: Double, disc: Double, thin: Double, thick: Double) {
                    chip.hide()
                    chip.draw(at: 0, face: face, chosen: chosen, home: home, pressed: false, fresh: 0, time: 0, reducesMotion: false)
                    return chip.look
                }
                let lit = look(chosen: true, home: true), chosen = look(chosen: true, home: false), other = look(chosen: false, home: false)
                #expect(near(lit.chip, 1) && near(lit.disc, 0.26) && near(lit.thick, 0.95) && lit.thin == 0)
                #expect(near(chosen.chip, 0.4) && near(other.chip, 0.4))
                #expect(chosen.thick == 0 && near(chosen.disc, other.disc))
                #expect(chosen.thin > 2 * other.thin && other.thin > 0, "the choice still shows")
            }
        }
    }

    @Test func aChipComesUpOverAShortEase() {
        var light = CyclerChipLight()
        #expect(light.frame(home: true, time: 1, reducesMotion: false) == 1, "one first seen ready is up already")
        #expect(light.frame(home: false, time: 2, reducesMotion: false) == 0)
        #expect(light.frame(home: true, time: 3, reducesMotion: false) == 0)
        #expect(near(light.frame(home: true, time: 3.1, reducesMotion: false), 0.5))
        #expect(light.frame(home: true, time: 3.25, reducesMotion: false) == 1)
        #expect(light.frame(home: false, time: 4, reducesMotion: true) == 0)
        #expect(light.frame(home: true, time: 5, reducesMotion: true) == 1, "at once with Reduce Motion")
    }

    /// Picks Tide and plays until its pill is up.
    private func hand(_ p: inout CyclerPlayer) {
        p.game.pick(.tide)
        p.frames(40)
    }

    /// Plays, with Tide in hand, until `ready`; then the chip is on its way up, and soon full.
    private func expectRise(_ button: CyclerPill.Button, _ p: inout CyclerPlayer, until ready: (CyclerGame) -> Bool) throws {
        let chip = try #require(p.scene.chipForTesting(button))
        var frames = 0
        while !ready(p.game), frames < 3000 {
            #expect(near(chip.look.chip, 0.4))
            p.game.pick(.tide)
            p.frames(1)
            frames += 1
        }
        try #require(ready(p.game))
        #expect(chip.look.chip < 0.7, "not at once")
        p.frames(15)
        #expect(near(chip.look.chip, 1))
    }

    @Test func theChosenDartIsGreyWithEveryProbeFlyingAndFullWhenASlotLights() throws {
        var p = CyclerPlayer.staged()
        while p.game.probesReady > 0 {
            let a = p.ahead + .pi / 6
            p.game.commit(.launch(Launch(direction: Vec2(cos(a), sin(a)), dv: 6)))
            p.game.skip(steps: 30)
        }
        hand(&p)
        try #require(p.game.chosen == nil && p.game.probesReady == 0)
        let chip = try #require(p.scene.chipForTesting(.dart))
        #expect(near(chip.look.chip, 0.4) && chip.look.thick == 0 && chip.look.thin > 0)
        p.game.commit(.retire(try #require(p.game.state.probes.first { $0.isProbe }).id))
        try expectRise(.dart, &p) { $0.probesReady > 0 }
        #expect(near(chip.look.thick, 0.95) && chip.look.thin == 0)
    }

    @Test func aSeedInFlightIsGreyAndComesBackUp() async throws {
        var p = CyclerPlayer.at(stage: 3)
        try await p.flingSeed(.gate)
        let seed = try #require(p.seeds.first).id
        p.tap(p.pill(.letGo))
        p.frames(30)
        hand(&p)
        let chip = try #require(p.scene.chipForTesting(.seed(.gate)))
        #expect(near(chip.look.chip, 0.4) && chip.look.thick == 0)
        p.game.commit(.retire(seed))
        try expectRise(.seed(.gate), &p) { $0.seedsReady(.gate) > 0 }
    }

    @Test func theBuilderAwayIsGreyAndComesBackUp() throws {
        var p = CyclerPlayer.late()
        hand(&p)
        try #require(p.game.choose(.builder))
        let a = p.ahead
        p.game.commit(.launch(Launch(direction: Vec2(cos(a), sin(a)), dv: 4, load: .builder)))
        p.game.skip(steps: 1)
        let builder = try #require(p.game.state.probes.first { $0.isBuilder }).id
        hand(&p)
        let chip = try #require(p.scene.chipForTesting(.builder))
        #expect(near(chip.look.chip, 0.4) && chip.look.thick == 0)
        p.game.commit(.retire(builder))
        try expectRise(.builder, &p) { $0.isBuilderReady }
    }
}
