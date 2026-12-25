import Foundation
import SlingCore
import Testing
@testable import CyclerCore

/// Plays the endgame as a player with some practice would, by what a player can do and see: it flings
/// probes on the loop that would bring the most home, looked for with a copy of the game; lets go of those that
/// bring nothing; and sends the builder to the nearest planet left whenever it is home.
struct EndgameBot {
    var game: CyclerSession
    /// The step the builder's stage began at.
    private(set) var begun: Int
    /// What each probe had brought when it was last looked at.
    private var brought: [BodyID: (step: Int, worth: Double)] = [:]
    /// The step each ring closed at, and each planet was converted at.
    private(set) var closed: [Int] = [], converted: [Int] = []

    /// At the builder's stage with every slot lit, two relays unfolded out among the other planets, and its loops
    /// flown for two minutes: what it takes to have come so far.
    init(in system: CyclerSystem) throws {
        game = CyclerSession(system: system)
        game.state.stage = Cycler.builderStage - 1
        game.state.slots = game.state.config.maxProbes
        for k in 0..<2 { _ = try game.putStation(.relay, radius: system.planets[1].orbitRadius * 0.85, angle: Double(k) * .pi) }
        begun = game.step
        let last = begun + 120 * 120
        // (a great minute may bring it sooner)
        while game.step < last, game.state.stage < Cycler.builderStage { try play() }
        game.state.stage = Cycler.builderStage
        begun = game.step
    }

    var minutes: Double { Double(game.step - begun) * dt / 60 }

    /// Half a second.
    mutating func play() throws {
        if game.state.isBuilderReady, game.pending.isEmpty,
           let (planet, way) = game.state.system.slingers.lazy.filter({ [game] in game.state.rings[$0.id] == nil })
            .compactMap({ [game] planet in game.findArrival(at: planet).map { (planet, $0) } }).first {
            _ = planet
            try game.commit(.launch(game.launch(way, .builder)), atStep: way.step)
        }
        if game.step / 60 % 2 == 0 {
            for probe in game.state.probes where probe.isProbe {
                let last = brought[probe.id] ?? (probe.born, 0)
                if probe.brought > last.worth { brought[probe.id] = (game.step, probe.brought) }
                else if game.step - last.step > 100 * 120 { try game.commit(.retire(probe.id)) }
            }
            // (one at a time: the next sees what the last has left)
            if game.state.slotsReady > 0, let best = best() { try game.commit(.launch(best), atStep: game.step + Cycler.lead) }
        }
        game.advance(steps: 60)
        for event in game.takeEvents() {
            if case .ringClosed = event { closed.append(game.step) }
            if case .convert = event { converted.append(game.step) }
        }
    }

    /// The launch that by itself, from here, would bring the most in the next minute and a quarter.
    private func best() -> Launch? {
        var alone = game
        alone.state.probes = []
        alone.state.rings = Rings()
        guard let world = try? game.world.removing(ships: game.world.bodies.filter(\.isShip).map(\.id)) else { return nil }
        alone = CyclerSession(world: world, state: alone.state, log: [])
        var best: (Launch, Double)?
        for dv in [4.0, 8, 11, 14] {
            for angle in [0, 0.25, -0.25, 0.5, -0.5, 0.75, -0.75, 1] {
                let launch = Launch(direction: game.heading(angle * .pi), dv: dv, load: game.state.defaultLoad)
                var ahead = alone
                try? ahead.commit(.launch(launch))
                ahead.advance(steps: 75 * 120)
                let worth = ahead.state.probes.first?.brought ?? 0
                if worth > best?.1 ?? 0 { best = (launch, worth) }
            }
        }
        return best?.0
    }
}

#if !DEBUG
extension SystemTests {
    /// From the builder's stage to the end, in the classic system and in a few from seeds, with two other planets, three and
    /// four; and the whole of it again from the log. (Optimised only: it is hours of play.)
    @Test(.timeLimit(.minutes(5))) func aBotPlaysTheEndgameToTheEnd() async throws {
        try await withThrowingTaskGroup(of: String.self) { group in
            for seed in [nil, 2, 4, 5, 8, 13, 20] as [Int?] {
                group.addTask {
                    let system = seed.map { CyclerSystem.generated(seed: UInt64($0)) } ?? .classic
                    var bot = try EndgameBot(in: system)
                    let total = bot.game.state.total, start = bot.game.checkpoint()
                    while bot.game.state.finished == nil, bot.minutes < 90 { try bot.play() }
                    let length = system.planets.reduce(0) { $0 + 2 * .pi * $1.orbitRadius }
                    #expect(bot.game.state.finished != nil, "\(seed.map(String.init) ?? "classic") isn't finished")
                    // (seen: 14 min in classic. A wide margin: another machine's sines make another game of it.)
                    if seed == nil { #expect((7...25).contains(bot.minutes)) }
                    #expect(bot.converted.count == system.slingers.count && bot.closed.count == system.planets.count)
                    var again = CyclerSession.replay(from: start, log: bot.game.log)
                    again.advance(steps: bot.game.step - again.step)
                    #expect(again.world == bot.game.world && again.state == bot.game.state)
                    func at(_ steps: [Int]) -> String { steps.map { String(format: "%.1f", Double($0 - bot.begun) * dt / 60) }.joined(separator: " ") }
                    return String(format: "bot: %@: %d planets, %.0f units of ring, finished in %.1f min at %.0f a minute; converted at %@, closed at %@",
                                  seed.map { "seed \($0)" } ?? "classic", system.planets.count - 1, length, bot.minutes, (bot.game.state.total - total) / bot.minutes,
                                  at(bot.converted), at(bot.closed))
                }
            }
            for try await line in group { print(line) }
        }
    }
}
#endif
