import CyclerCore
import Foundation
import SlingCore
import SpriteKit
import Testing
@testable import Slingbase

/// The ladder of eight stages on Tide's pill and round Tide, and three gates out at once (0033).
@MainActor
struct CyclerLadderTests {
    /// Each stage that brings a thing brings Tide to hand with it: it is on the pill, it pulses, nothing else does, and it is heard.
    @Test(arguments: [
        (2, .seed(.relay)), (3, .seed(.gate)), (4, .dart), (5, .seed(.gate)), (6, .seed(.relay)), (7, .seed(.gate)), (8, .builder),
    ] as [(Int, CyclerPill.Button)]) func whatAStageBroughtPulses(stage: Int, brought: CyclerPill.Button) throws {
        var p = CyclerPlayer(scene: CyclerScene(game: CyclerGame(session: CyclerSession(stage: stage)))), cues: [CyclerCue] = []
        let feedback = CyclerFeedback()
        feedback.attach(to: p.scene)
        feedback.touched()
        feedback.onCue = { cues.append($0) }
        p.frames(2)
        // (the chosen chip's light is steady: for the dart to be seen to pulse, something else has to be chosen)
        if brought == .dart { #expect(p.game.choose(.seed(.relay))) }
        p.game.onEvent?(.stage(stage))
        p.frames(40)
        #expect(p.thing == .tide && cues.contains(.stage(stage)))
        let chips: [CyclerPill.Button] = [.dart, .seed(.relay)] + (stage >= 3 ? [.seed(.gate)] : []) + (stage >= 8 ? [.builder] : [])
        #expect(p.scene.pill.buttons == [.letGo] + chips + [.startOver])
        var least: [CyclerPill.Button: Double] = [:], most = least
        // (a pulse is 0.9 s)
        for _ in 0..<60 {
            p.frames(1)
            for button in chips {
                let disc = try #require(p.scene.chipForTesting(button)).look.disc
                least[button] = min(least[button] ?? 1, disc)
                most[button] = max(most[button] ?? 0, disc)
            }
        }
        #expect(chips.filter { most[$0]! - least[$0]! > 0.05 } == [brought])
    }

    /// The aura is all the first brings: there is nothing for the hand in that.
    @Test func theFirstStageDoesNotBringTideToHand() {
        let p = CyclerPlayer.at(stage: 1)
        #expect(p.thing == nil && p.scene.flashes.chip == 0 && p.scene.flashes.stage > 0)
    }

    /// One gate seed, then two, then three: round Tide, and as VoiceOver tells it from the chip.
    @Test(arguments: [(3, 1, 1), (4, 1, 1), (5, 1, 2), (6, 2, 2), (7, 2, 3), (8, 2, 3)]) func theSeedsThereAreAreShown(stage: Int, relays: Int, gates: Int) throws {
        var p = CyclerPlayer.at(stage: stage)
        let view = SKView(frame: CGRect(x: 0, y: 0, width: 390, height: 844)), builder = stage == 8 ? 1 : 0
        view.presentScene(p.scene)
        defer { view.presentScene(nil) }
        p.frames(2)
        func value(_ label: String) throws -> String? {
            try #require((p.scene.accessibilityElements as? [LiveElement])?.first { $0.accessibilityLabel == label }, "no \(label)").accessibilityValue
        }
        #expect(try value("Relay seed") == "\(relays) at home" && value("Gate seed") == "\(gates) at home")
        #expect(p.scene.seedsForTesting == (relays + builder, gates))
        // And the ring round the one that is next: there is one to spare for it, whichever it is.
        for load in [Load.seed(.gate), .seed(.relay)] + (stage == 8 ? [.builder] : []) {
            #expect(p.game.choose(load))
            p.frames(1)
            #expect(p.scene.seedsForTesting == (relays + builder, gates + 1), "\(load)")
        }
    }

    /// By finger: three gates flung and unfolded, each told apart, turned and folded up on its own.
    @Test func threeGatesAreBuiltTurnedAndFoldedUpEachOnItsOwn() async throws {
        var p = CyclerPlayer.at(stage: 7)
        let view = SKView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        view.presentScene(p.scene)
        defer { view.presentScene(nil) }
        func hand(_ p: inout CyclerPlayer) {
            p.game.pick(.tide)
            p.frames(40)
        }
        var gates: [StationID] = []
        for k in 0..<3 {
            hand(&p)
            let chip = try #require(p.scene.chipForTesting(.seed(.gate)))
            #expect(chip.look.chip > 0.99 && p.game.seedsReady(.gate) == 3 - k)
            let gate = try await p.build(.gate)
            #expect(gate.kind == .gate && p.thing == .station(gate.id))
            gates.append(gate.id)
        }
        #expect(Set(gates).count == 3 && p.game.state.stations.map(\.id) == gates)
        // The last is out: the chip is grey, and won't.
        hand(&p)
        #expect(try #require(p.scene.chipForTesting(.seed(.gate))).look.chip < 0.41)
        p.tap(p.pill(.seed(.gate)))
        #expect(p.game.chosen == nil && p.scene.pill.refused == .seed(.gate))

        // Each is turned by itself.
        for (k, pull) in [Vec2(0, 80), Vec2(80, 0), Vec2(-60, -60)].enumerated() {
            let others = p.game.state.stations.filter { $0.id != gates[k] }.map(\.turn)
            p.game.pick(.station(gates[k]))
            p.frames(2)
            let from = p.clear
            p.down(from)
            p.move(from + pull)
            p.frames(3)
            let turn = try #require(p.game.aim?.turn)
            p.up(from + pull)
            p.frames(2)
            #expect(abs(try #require(p.game.state.station(gates[k])).turn - turn) < 0.05)
            #expect(p.game.state.stations.filter { $0.id != gates[k] }.map(\.turn) == others)
        }
        func named() -> [String] { ((p.scene.accessibilityElements as? [LiveElement]) ?? []).compactMap(\.accessibilityLabel).filter { $0.hasPrefix("Sling gate") } }
        #expect(named() == ["Sling gate 1", "Sling gate 2", "Sling gate 3"])

        // And folded up by itself; its seed comes back.
        p.game.pick(.station(gates[1]))
        p.frames(40)
        p.hold(.foldUp, frames: 40)
        p.frames(2)
        #expect(p.game.state.stations.map(\.id) == [gates[0], gates[2]] && named() == ["Sling gate 1", "Sling gate 2"])
        p.frames(9 * 60)
        #expect(p.game.seedsReady(.gate) == 1)
    }

    /// The fixture with five stations out opens and is drawn; the road of the probe in it goes on through
    /// the gates still before it, and is flown as shown, with a push at each.
    @Test func aRoadThroughMoreThanOneGateIsShownAndFlown() async throws {
        let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../fixtures/cycler/saves/v4-gates.sav").standardizedFileURL
        var p = CyclerPlayer(scene: CyclerScene(try CyclerSave(data: Data(contentsOf: file))))
        #expect(p.game.state.stations.count == 5)
        let gates = p.game.state.stations.filter { $0.kind == .gate }.map(\.id), id = try #require(p.game.state.probes.first).id
        var fired: [CyclerEvent] = []
        p.scene.onEvent = { if case .gate = $0 { fired.append($0) } }
        p.game.pick(.probe(id))
        let game = p.game
        try await p.wait("no road") { game.look != nil }
        let road = try #require(p.game.look?.road)
        // (it is inside the first as the game is saved)
        #expect(road.reading.gates.prefix(3).map(\.place) == gates)
        p.expectFlight(along: road, samples: 60)
        #expect(fired == gates.dropFirst().map { .gate(probe: id, station: $0) })
        #expect(gates.allSatisfy { p.game.state.station($0) != nil })
    }
}
