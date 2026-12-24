import Foundation
import SlingCore
import Testing
@testable import CyclerCore

/// Systems made from a seed (0027).
struct SystemTests {
    /// Optimised, a system takes 40 ms to make and prove, and there are thousands of them;
    /// a debug build takes sixty times as long, and looks at a few. `scripts/ci.sh` runs both.
    #if DEBUG
    static let seeds = 0..<16
    #else
    static let seeds = 0..<2000
    #endif

    // MARK: Every seed

    /// What a game needs of the place it is played in, checked on what the generator
    /// gives and not by what it checks itself.
    @Test(.timeLimit(.minutes(5))) func everySeedGivesAGoodSystem() async {
        let clock = ContinuousClock(), start = clock.now
        struct Seen: Sendable { let seed: Int, refused: [CyclerSystem.Proof.Failure], proof: CyclerSystem.Proof?, planets: Int, extent: Double }
        let all = await withTaskGroup(of: Seen.self) { group in
            for seed in Self.seeds {
                group.addTask {
                    let (system, refused, proof) = CyclerSystem.search(seed: UInt64(seed))
                    if let proof {
                        Self.checkLayout(system, "seed \(seed)")
                        Self.checkPlaces(system, "seed \(seed)")
                        Self.checkThrows(system, proof, "seed \(seed)")
                        Self.checkArrivals(system, proof, "seed \(seed)")
                    } else { Issue.record("seed \(seed) gave nothing") }
                    return Seen(seed: seed, refused: refused, proof: proof, planets: system.planets.count - 1, extent: system.extent)
                }
            }
            return await group.reduce(into: [Seen]()) { $0.append($1) }
        }
        func spread(_ values: [Double]) -> String {
            let s = values.sorted()
            return [0, 0.5, 0.95, 1].map { String(format: "%.0f", s[Int($0 * Double(s.count - 1))]) }.joined(separator: " / ")
        }
        let refused = all.flatMap(\.refused), proofs = all.compactMap(\.proof)
        #expect(all.map(\.refused.count).max()! < CyclerSystem.mostDrafts / 4)
        #expect(Set(all.map(\.planets)) == [2, 3, 4])
        print("sweep: \(all.count) seeds in \(clock.now - start); \(refused.count) of \(refused.count + all.count) drafts refused: "
            + CyclerSystem.Proof.Failure.allCases.map { why in "\(why) \(refused.filter { $0 == why }.count)" }.joined(separator: ", ")
            + "; at most \(all.map(\.refused.count).max()!) for one seed")
        print("sweep: least / median / 95% / most: first stage \(spread(proofs.map(\.stageSeconds))) s, slingshot launched at \(spread(proofs.map(\.sling.dv))) u/s, "
            + "extent \(spread(all.map(\.extent)))")
        // (a draft refused for the builder alone is a seed whose system was another before there was one)
        let changed = all.filter { $0.refused.contains(.builder) }
        print("sweep: the builder launched at \(spread(proofs.flatMap { $0.arrivals.map(\.dv) })) u/s after \(spread(proofs.flatMap { $0.arrivals.map { Double($0.step) * dt } })) s; "
            + "another system because of it: \(changed.count) seeds \(changed.map(\.seed).sorted().prefix(20))")
    }

    static func checkLayout(_ s: CyclerSystem, _ name: Comment) {
        // Home is a net and not a well, and is always the same but for its track.
        let home = s.home, others = Array(s.slingers)
        #expect(home.id == Cycler.tide && home.name == "Tide" && home.mass == 1 && home.radius == 0.5 && home.drawnRadius == 10, name)
        #expect((140...180).contains(home.orbitRadius) && (243_000...297_000).contains(s.starMass), name)
        // The rest are light: one of them less so.
        #expect((2...4).contains(others.count) && others.map(\.id.rawValue) == Array(3..<3 + others.count), name)
        #expect(others.allSatisfy { (0.004...0.023).contains($0.mass / s.starMass) } && others.filter { $0.mass / s.starMass > 0.01 }.count == 1, name)
        #expect(Set(s.planets.map(\.name)).count == s.planets.count && Set(s.planets.map(\.color)).count == s.planets.count, name)
        // Long enough to aim at.
        #expect(s.planets.allSatisfy { 2 * .pi / $0.rail.angularSpeed > 18 }, name)
        // Kepler's, or nothing at an L-point stays there.
        #expect(s.planets.allSatisfy { abs($0.rail.angularSpeed - (s.starMass / pow($0.orbitRadius, 3)).squareRoot()) < 1e-12 }, name)

        // Star, tracks, zones and belts: no two in the same place.
        var rings = others.map { ($0.orbitRadius - $0.drawnRadius * 5.5, $0.orbitRadius + $0.drawnRadius * 5.5) } + s.belts.map { ($0.inner, $0.outer) }
        rings.append((home.orbitRadius - 25, home.orbitRadius + 25))
        rings.sort { $0.0 < $1.0 }
        #expect(rings[0].0 > 4 * s.starRadius, name)
        #expect(zip(rings, rings.dropFirst()).allSatisfy { $0.1 <= $1.0 + 1e-9 }, name)

        // All of it in the opening view, and that not so wide that Tide is lost in it.
        #expect(s.across == s.extent && s.extent <= 510 && others.allSatisfy { $0.orbitRadius + $0.drawnRadius < s.extent }, name)
        let rocks = s.makeRocks()
        #expect((40...100).contains(rocks.count) && rocks.allSatisfy { $0.track.radius + $0.radius < s.extent && $0.ore == $0.cap }, name)
        #expect(s.belts.contains { $0.grade >= 3 } && s.belts.contains { $0.grade == 1 }, name)
        var k = 0
        for belt in s.belts {
            #expect(rocks[k..<k + belt.count].allSatisfy { (belt.inner...belt.outer).contains($0.track.radius) }, name)
            k += belt.count
        }
    }

    /// Stations, L-points and comets, which are placed by the system.
    static func checkPlaces(_ s: CyclerSystem, _ name: Comment) {
        let config = CyclerConfig()
        #expect(s.lagrangeTracks.count == 2 * s.planets.count, name)
        for l in s.lagrangeTracks {
            // A seed drifting along there settles onto it, and not another's.
            let step = 777, at = l.orbit.position(atStep: Double(step), dt: dt) + Vec2(3, -2), v = (s.starMass / at.length).squareRoot()
            let track = deployOrbit(position: at, velocity: Vec2(-at.y, at.x) * (v / at.length), atStep: step, config: config, system: s, dt: dt)
            #expect(track?.snap == l.point, name)
            #expect((Cycler.orbitNear...s.lost * Cycler.orbitFar).contains(l.orbit.semiMajorAxis), name)
        }
        // Anywhere else there is something to do, a station can go round.
        for r in s.belts.map({ ($0.inner + $0.outer) / 2 }) {
            let at = Vec2(angle: s.home.phase + 0.3, length: r), v = (s.starMass / r).squareRoot()
            #expect(deployOrbit(position: at, velocity: Vec2(-at.y, at.x) * (v / r), atStep: 0, config: config, system: s, dt: dt) != nil, name)
        }
        // Comets pass between the star and the first of the other planets, and are gone before the next.
        for n in 0..<12 {
            let k = Comet(number: n, config: config, system: s)
            #expect(k.periapsisDistance > 3 * s.starRadius && k.periapsisDistance < s.planets[1].orbitRadius, name)
            #expect(k.span > 5 && k.periapsisTime + k.span < Comet(number: n + 1, config: config, system: s).periapsisTime, name)
        }
    }

    /// The throws it was accepted for, made in a game, with its rules and not a preview.
    static func checkThrows(_ system: CyclerSystem, _ proof: CyclerSystem.Proof, _ name: Comment) {
        let most = CyclerConfig().maxLaunchDv
        #expect(proof.loop.dv <= most && proof.sling.dv > 0 && proof.sling.dv <= most && proof.stageSeconds <= 180, name)
        func fly(_ t: CyclerSystem.Proof.Throw, _ seconds: Double) -> (events: [CyclerEvent], isThere: Bool)? {
            var s = CyclerSession(system: system)
            s.advance(steps: t.step)
            guard (try? s.commit(.launch(s.launch(t)))) != nil else { return nil }
            s.advance(steps: Int(seconds * 120))
            return (s.takeEvents(), !s.state.probes.isEmpty)
        }
        var skims = 0, home = 0
        let loop = fly(proof.loop, 60)
        for event in loop?.events ?? [] {
            if case .skim = event { skims += 1 }
            if case .deliver = event { home += 1 }
        }
        #expect(loop?.isThere == true && skims > 0 && home > 0, "\(name): there \(loop?.isThere ?? false), skims \(skims), home \(home)")
        let sling = fly(proof.sling, 60)
        // (the first it meets: what comes after is another throw's business)
        #expect(sling?.events.contains { if case let .slingshot(_, planet, _) = $0 { planet == proof.planet } else { false } } == true, name)
    }

    /// The builder reaches every planet in a game, one after another's launch: within a few minutes, and with what the hand has.
    static func checkArrivals(_ system: CyclerSystem, _ proof: CyclerSystem.Proof, _ name: Comment) {
        #expect(proof.arrivals.count == system.slingers.count, name)
        for (planet, t) in zip(system.slingers, proof.arrivals) {
            var s = CyclerSession(system: system)
            s.state.stage = Cycler.builderStage
            #expect(t.dv > 0 && t.dv <= s.state.config.maxLaunchDv, name)
            guard (try? s.commit(.launch(s.launch(t, .builder)), atStep: t.step)) != nil else {
                Issue.record(name)
                continue
            }
            while s.state.rings.isEmpty, s.step < 180 * 120 { s.stepOnce() }
            #expect(s.state.rings.map(\.planet) == [planet.id], "\(name): \(planet.id) \(s.state.rings.map(\.planet))")
        }
    }

    @Test func theSameSeedIsTheSameSystem() {
        let seeds: [UInt64] = [1, .max], systems = seeds.map(CyclerSystem.generated)
        #expect(seeds.map(CyclerSystem.generated) == systems)
        #expect(systems.map(\.seed) == seeds && systems[0].planets != systems[1].planets && systems[0].makeRocks() == systems[0].makeRocks())
    }

    /// What the generator asks of a system isn't more than the one everybody knows gives (but that its zones overlap its belts).
    @Test func classicWouldPassToo() throws {
        let game = CyclerSession(), loop = try #require(game.findLoop())
        #expect(game.findSling() != nil)
        #expect(try #require(game.secondsToFirstStage(throwing: loop)) < 60)
        for planet in game.state.system.slingers { #expect(game.findArrival(at: planet) != nil) }
    }

    // MARK: A whole game in one

    /// Every stage, station, seed and comet, in a system that isn't classic; and played again from its log it is the same.
    @Test func everythingHappensInAGeneratedSystemAndReplays() throws {
        let system = try SaveTests.fixture("v2-generated.sav").session.state.system
        let s = try SaveTests.play(system: system, steps: 9000), again = try SaveTests.play(system: system, steps: 9000)
        expectSame(s, again)
        #expect(s.state.stage == Cycler.stages.count && s.state.stations.count == 3 && s.state.system == system)
    }

    /// There is room for a pass by each of four slingers, and each is told of.
    @Test func everyPlanetGivesSlingshots() throws {
        for (system, count) in try [(CyclerSystem.classic, 2), (Self.crowded(), 4)] {
            #expect(system.slingers.count == count)
            for planet in system.slingers {
                var s = CyclerSession(system: system)
                let at = planet.rail.state(atStep: 0, dt: dt), out = at.position * (1 / at.position.length)
                // Across its zone, half way out from the planet.
                let id = try s.put(at.position + out * (planet.slingRadius * 0.6) - at.velocity * (planet.slingRadius * 1.2 / at.velocity.length),
                                   at.velocity + at.velocity * (40 / at.velocity.length))
                s.advance(steps: 600)
                #expect(s.takeEvents().contains { if case .slingshot(id, planet.id, _) = $0 { true } else { false } }, "\(planet.id) of \(count)")
            }
        }
    }

    /// One with as many planets as there can be.
    static func crowded() throws -> CyclerSystem {
        let system = try SaveTests.fixture("v2-generated.sav").session.state.system
        try #require(system.planets.count == CyclerSystem.mostPlanets)
        return system
    }
}
