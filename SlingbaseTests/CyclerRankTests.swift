@testable import CyclerCore
import Foundation
import SlingCore
import SpriteKit
import Testing
@testable import Slingbase

/// A probe's pill says its rank in chevrons, not a number (0035).
@MainActor
struct CyclerRankTests {
    /// A game with a probe flying: its place in the state.
    private func flying() throws -> (CyclerSession, Int) {
        var session = CyclerSession()
        let v = try #require(session.world.body(Cycler.tide)).velocity, a = atan2(v.y, v.x)
        try session.commit(.launch(Launch(direction: Vec2(cos(a), sin(a)), dv: 6)))
        session.advance(steps: 180)
        return (session, try #require(session.state.probes.firstIndex { $0.isProbe }))
    }

    /// A game with a probe that has brought `brought` home, its pill up.
    private func holding(_ brought: Double) throws -> (CyclerPlayer, BodyID) {
        var (session, i) = try flying()
        session.state.probes[i].brought = brought
        var p = CyclerPlayer(scene: CyclerScene(game: CyclerGame(session: session)))
        p.scene.reducesMotion = { false }
        let id = session.state.probes[i].id
        p.game.pick(.probe(id))
        p.frames(40)
        return (p, id)
    }

    @Test(arguments: [(0, 0), (149, 0), (150, 1), (599, 1), (600, 2), (1999, 2), (2000, 3), (90000, 3)])
    func thePillShowsTheRankAndNoNumber(brought: Int, chevrons: Int) throws {
        let (p, _) = try holding(Double(brought))
        #expect(p.scene.chevronsForTesting.count == chevrons)
        #expect(chevrons == 0 || p.scene.chevronsForTesting.newest == 1, "one it already had is just there")
        #expect(p.scene.pillNumbersForTesting.probe == 0)
    }

    @Test func tidesFlowAndARelaysCountAreStillNumbers() throws {
        let (p, _) = try holding(0)
        #expect(p.scene.pillNumbersForTesting.tide == 1)
        #expect(p.scene.pillNumbersForTesting.relay == 1)
    }

    @Test func oneGainedEasesInUnlessMotionIsReduced() {
        let a = BodyID(1), b = BodyID(2)
        var light = CyclerRankLight()
        #expect(light.frame(a, rank: 1, time: 1, reducesMotion: false).rising == 1, "first seen")
        #expect(light.frame(a, rank: 2, time: 2, reducesMotion: false) == (1, 0))
        #expect(abs(light.frame(a, rank: 2, time: 2.15, reducesMotion: false).rising - 0.5) < 0.001)
        #expect(light.frame(a, rank: 2, time: 2.31, reducesMotion: false).rising == 1)
        #expect(light.frame(b, rank: 3, time: 2.4, reducesMotion: false).rising == 1, "another probe's are not new")
        #expect(light.frame(b, rank: 3, time: 3, reducesMotion: false).rising == 1)
        var still = CyclerRankLight()
        _ = still.frame(a, rank: 0, time: 1, reducesMotion: true)
        #expect(still.frame(a, rank: 1, time: 2, reducesMotion: true).rising == 1)
    }

    @Test(arguments: [(0.0, "no rank yet"), (150, "one chevron"), (600, "two chevrons"), (2400, "three chevrons")])
    func voiceOverSaysTheRankInWords(brought: Double, words: String) throws {
        var (session, i) = try flying()
        session.state.probes[i].brought = brought
        let said = CyclerVoice.describe(session.state.probes[i], session.state.config)
        #expect(said.hasSuffix(words))
        #expect(!said.contains("brought home"))
    }
}
