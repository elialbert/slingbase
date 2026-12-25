import Foundation
import SlingCore

/// SplitMix64 (Steele, Lea and Flood): the generator systems are made with. (Not the
/// system's own, whose numbers are never the same twice, and nothing a step uses.)
struct SplitMix64 {
    private var state: UInt64
    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// In 0..<1.
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
    mutating func within(_ range: ClosedRange<Double>) -> Double { range.lowerBound + (range.upperBound - range.lowerBound) * unit() }
    /// One of 0..<n.
    mutating func pick(_ n: Int) -> Int { Int(next() % UInt64(n)) }
    mutating func pick(_ range: ClosedRange<Int>) -> Int { range.lowerBound + pick(range.count) }
}

extension CyclerSystem {
    /// The system of `seed`: the same seed, the same system.
    ///
    /// What is drawn from a seed isn't always one that can be played, so drafts
    /// are drawn from it until one has shown that it can (`Proof`): every seed
    /// gives a good system. A save has the system in it, and never makes it again.
    public static func generated(seed: UInt64) -> CyclerSystem { search(seed: seed).system }

    /// Drafts tried before giving up. (Three in five are good: none has yet needed a tenth of this.)
    static let mostDrafts = 200

    /// `generated`, with how it was found: how many drafts were no good, and what the good one showed.
    static func search(seed: UInt64) -> (system: CyclerSystem, refused: [Proof.Failure], proof: Proof?) {
        var drafts = SplitMix64(seed: seed), refused: [Proof.Failure] = []
        for _ in 0..<mostDrafts {
            let system = draft(from: drafts.next(), seed: seed)
            switch Proof.of(system) {
            case let .success(proof): return (system, refused, proof)
            case let .failure(why): refused.append(why)
            }
        }
        return (classic, refused, nil)
    }

    // MARK: Drafts

    static let names = ["Ember", "Moss", "Slate", "Fern", "Basalt", "Onyx", "Cinder", "Heron", "Juniper", "Marl", "Ochre", "Pumice", "Quill", "Rime",
                        "Saffron", "Sorrel", "Tansy", "Umber", "Vesper", "Willow", "Yarrow", "Bramble", "Cobalt", "Drift", "Flint", "Garnet", "Hollow",
                        "Indigo", "Kelp", "Larch", "Mica", "Nettle", "Opal", "Petrel", "Russet", "Sable", "Thistle", "Verity", "Wren", "Zephyr"]

    /// None like Tide's blue, and each a colour of its own.
    static let colors: [SIMD3<UInt8>] = [
        [240, 176, 92], [132, 122, 235], [226, 108, 88], [104, 196, 148], [214, 134, 190], [206, 196, 150], [84, 190, 200], [236, 140, 72],
        [166, 186, 96], [184, 150, 232], [198, 122, 104], [160, 176, 196],
    ]

    /// How a draft is laid out, from the star outward: perhaps a belt, home, a belt,
    /// then the other planets, each with its slingshot zone to itself, and
    /// somewhere among them the rich belt. Home's own light mass, size, name and
    /// colour never vary: it is a net and not a well, and always to be known.
    private static func draft(from bits: UInt64, seed: UInt64) -> CyclerSystem {
        var random = SplitMix64(seed: bits)
        let star = 270_000 * random.within(0.9...1.1), others = random.pick(2...4)
        // (more planets, nearer in and smaller: they have to fit on a phone)
        let homeRadius = random.within([150...180, 145...170, 140...158][others - 2]), small = [1, 0.88, 0.72][others - 2]

        // One planet is heavy, anywhere in the order; the rest are light.
        let heavy = random.pick(others)
        var hues = colors, words = names
        let looks = (0..<others).map { k -> (part: Double, drawn: Double, color: SIMD3<UInt8>, name: String, bands: Bool, ring: Bool) in
            let part = (k == heavy ? random.within(1.4...2.3) : random.within(0.4...1.0)) / 100
            let hue = hues.remove(at: random.pick(hues.count)), word = words.remove(at: random.pick(words.count))
            return (part, (5.2 + 340 * part) * small, hue, word, random.unit() < (k == heavy ? 0.8 : 0.3), random.unit() < (k == heavy ? 0.6 : 0.15))
        }

        var belts: [Belt] = []
        if random.unit() < 0.85 {
            let width = random.within(14...24), outer = homeRadius - random.within(32...44)
            belts.append(Belt(inner: outer - width, width: width, count: random.pick(10...18), grade: 1, ore: random.within(50...75),
                              clump: random.within(0.2...0.7), wave: random.within(1.1...2.2), size: 1.8, sizeSpread: 0.8))
        }
        let main = Belt(inner: homeRadius + random.within(30...42), width: random.within(20...34), count: random.pick(22...34), grade: 1,
                        ore: random.within(65...100), clump: random.within(0.2...0.8), wave: random.within(1.1...2.2), size: 2, sizeSpread: 1)
        belts.append(main)

        // Outward from there, everything as near as it can be, and then a share of the room there is left.
        let richAfter = random.pick(others), richWidth = random.within(22...42)
        let zones = looks.map { $0.drawn * Cycler.slingZone }
        let last = richAfter == others - 1 ? zones[others - 1] : 0
        let least = main.outer + 2 * zones.reduce(0, +) - zones[others - 1] + last + richWidth
        let slack = max(0, furthest - 25 - least) * random.within(0.2...0.8)
        let shares = (0...others).map { _ in random.within(0.2...1) }, whole = shares.reduce(0, +)
        var at = main.outer, planets = [Planet(id: Cycler.tide, name: "Tide", mass: 1, radius: 0.5, drawnRadius: 10, color: [92, 170, 255], hasBands: false, hasRing: false,
                                               rail: Rail(host: Cycler.star, radius: homeRadius, angularSpeed: orbitRate(starMass: star, radius: homeRadius),
                                                          phase: random.within(-Double.pi...Double.pi)))]
        for (k, look) in looks.enumerated() {
            let radius = at + slack * shares[k] / whole + zones[k]
            planets.append(Planet(id: BodyID(Cycler.tide.rawValue + 1 + k), name: look.name, mass: star * look.part, radius: look.drawn * 0.6, drawnRadius: look.drawn,
                                  color: look.color, hasBands: look.bands, hasRing: look.ring,
                                  rail: Rail(host: Cycler.star, radius: radius, angularSpeed: orbitRate(starMass: star, radius: radius),
                                             phase: random.within(-Double.pi...Double.pi))))
            at = radius + zones[k]
            if k == richAfter {
                let inner = at + slack * shares[others] / whole
                belts.append(Belt(inner: inner, width: richWidth, count: random.pick(16...26), grade: 3, ore: random.within(110...170),
                                  clump: random.within(0.3...0.8), wave: random.within(1.1...2.2), size: 2.5, sizeSpread: 1.5))
                at = inner + richWidth
            }
        }
        let trojans = [Trojans(planet: planets[1 + heavy].id, count: random.pick(4...7), grade: 5, ore: random.within(160...220))]
        // All that there is to see is inside this, a planet's ring too.
        let edge = max(planets.map { $0.orbitRadius + max(Trojans.spread + 4, $0.drawnRadius * ($0.hasRing ? 2.3 : 1)) }.max()!, belts.last!.outer + 4) + 4
        return CyclerSystem(
            seed: seed, starMass: star, starRadius: 16 * star / 270_000, planets: planets, belts: belts, trojans: trojans, rockSeed: random.pick(1 << 30),
            comets: Comets(seed: random.pick(1 << 30), nearest: homeRadius * random.within(0.42...0.55), spread: homeRadius * random.within(0.45...0.65)),
            extent: edge, across: edge)
    }

    /// The furthest out anything may be: any further, and the opening view, which shows all there is, would show home too small.
    static let furthest = 510.0
}

// MARK: - Proof

extension CyclerSystem {
    /// What a system has shown: that it can be played with what the hand has.
    struct Proof: Equatable, Sendable {
        /// A launch, by the angle from Tide's heading and its speed.
        struct Throw: Equatable, Sendable {
            let angle: Double, dv: Double
            /// The step it leaves at.
            let step: Int
        }

        enum Failure: Error, Equatable, CaseIterable {
            /// It is too wide, or two things are where one should be.
            case room
            /// No launch skims a belt and comes home, again and again.
            case loop
            /// Nor does any whip round a planet and fly on.
            case sling
            /// The simplest play is too slow to the first stage.
            case stage
            /// There is a planet that no launch takes the builder to.
            case builder
        }

        /// Skims and comes home.
        let loop: Throw
        /// Whips round `planet`.
        let sling: Throw, planet: BodyID
        /// Seconds `loop`, thrown whenever there is a probe, takes to the first stage.
        let stageSeconds: Double
        /// Take the builder to each planet but home, in their order.
        let arrivals: [Throw]

        static func of(_ system: CyclerSystem) -> Result<Proof, Failure> {
            guard system.hasRoom else { return .failure(.room) }
            let game = CyclerSession(system: system)
            guard let loop = game.findLoop() else { return .failure(.loop) }
            guard let sling = game.findSling() else { return .failure(.sling) }
            guard let seconds = game.secondsToFirstStage(throwing: loop) else { return .failure(.stage) }
            var arrivals: [Throw] = []
            for planet in system.slingers {
                guard let arrival = game.findArrival(at: planet) else { return .failure(.builder) }
                arrivals.append(arrival)
            }
            return .success(Proof(loop: loop, sling: sling.0, planet: sling.1, stageSeconds: seconds, arrivals: arrivals))
        }

        /// A probe thrown on the loop is home this often in `loopSeconds`, with this much ore skimmed.
        static let loopSeconds = 60.0, loopReturns = 2, loopOre = 40.0
        /// The first stage takes the simplest play no longer than this.
        static let mostStageSeconds = 180.0
        /// After the slingshot the probe flies on for this long.
        static let slingSeconds = 20.0
        /// The builder is at any planet this soon, the wait for the moment to launch it included.
        static let arrivalSeconds = 180.0
    }

    /// Everything has its place: tracks, zones and belts apart, and the whole of it on a phone.
    var hasRoom: Bool {
        var from = home.orbitRadius
        let things = slingers.map { ($0.orbitRadius - $0.slingRadius, $0.orbitRadius + $0.slingRadius) }
            + belts.filter { $0.inner > home.orbitRadius }.map { ($0.inner, $0.outer) }
        for (inner, outer) in things.sorted(by: { $0.0 < $1.0 }) {
            guard inner >= from - 1e-9 else { return false }
            from = outer
        }
        return extent <= Self.furthest
    }
}

extension CyclerSession {
    func launch(_ t: CyclerSystem.Proof.Throw, _ load: Load = .light) -> Launch {
        let v = state.system.home.rail.state(atStep: t.step, dt: world.config.dt).velocity, a = atan2(v.y, v.x) + t.angle
        return Launch(direction: Vec2(cos(a), sin(a)), dv: t.dv, load: load)
    }

    /// The road of a throw, `seconds` long, and what is on it.
    private func road(_ t: CyclerSystem.Proof.Throw, seconds: Double) -> (PredictedPath, PathReading)? {
        guard var ahead = predictor(launch: launch(t), atStep: t.step),
              (try? ahead.run(toStep: t.step + CyclerRules.steps(seconds, world.config.dt))) != nil else { return nil }
        return (ahead.path, state.readPath(ahead.path))
    }

    /// The first of a player's plain throws that skims and comes home: across Tide's
    /// way first (an orbit as long as Tide's own, so that it is there again), then the rest.
    func findLoop() -> CyclerSystem.Proof.Throw? {
        for dv in [11.0, 8, 13, 6] {
            for angle in [0.5, -0.5, 0.6, -0.6, 0.4, -0.4, 0.75, -0.75, 1, 0.25, -0.25] {
                let t = CyclerSystem.Proof.Throw(angle: angle * .pi, dv: dv, step: world.step + Cycler.lead)
                guard let (path, read) = road(t, seconds: CyclerSystem.Proof.loopSeconds), path.end == nil,
                      read.returns.count >= CyclerSystem.Proof.loopReturns, let last = read.returns.last?.sample,
                      // (what it skims on its way home, and not after)
                      read.rocks.reduce(0, { $0 + ($1.sample < last ? $1.ore : 0) }) >= CyclerSystem.Proof.loopOre, bringsOre(t) else { continue }
                return t
            }
        }
        return nil
    }

    /// Thrown in a copy, with the rules and not the preview's estimate of them, it hands ore over at Tide.
    private func bringsOre(_ t: CyclerSystem.Proof.Throw) -> Bool {
        var game = self
        guard (try? game.commit(.launch(launch(t)), atStep: t.step)) != nil else { return false }
        game.advance(steps: CyclerRules.steps(CyclerSystem.Proof.loopSeconds, world.config.dt))
        return game.state.total > 0 && !game.state.probes.isEmpty
    }

    /// A throw straight ahead that meets a planet at the far end of its orbit,
    /// at the first moment there is one: by the shape of the orbit, and then flown.
    func findSling() -> (CyclerSystem.Proof.Throw, BodyID)? {
        let system = state.system, mu = system.starMass, r = system.home.orbitRadius, dt = world.config.dt
        let speed = (mu / r).squareRoot()
        for planet in system.slingers {
            let rail = planet.rail
            // An orbit that reaches its track, or some part of its zone short of it or beyond.
            for beyond in [0, -0.2, 0.2, -0.35, 0.1, 0.6] {
                let far = rail.radius + beyond * planet.slingRadius, a = (r + far) / 2, dv = (mu * (2 / r - 1 / a)).squareRoot() - speed
                guard dv > 0, dv <= state.config.maxLaunchDv else { continue }
                // Half a turn later it is on the other side, and so should the planet be.
                let half = Double.pi * (a * a * a / mu).squareRoot()
                let now = rail.phase - system.home.rail.phase + rail.angularSpeed * half - Double.pi, closing = system.home.rail.angularSpeed - rail.angularSpeed
                var wait = (now / closing).truncatingRemainder(dividingBy: 2 * .pi / closing)
                if wait < 0.2 { wait += 2 * .pi / closing }
                let t = CyclerSystem.Proof.Throw(angle: 0, dv: dv, step: world.step + CyclerRules.steps(wait, dt))
                guard let (path, read) = road(t, seconds: half + CyclerSystem.Proof.slingSeconds + 5), path.end == nil,
                      let into = read.sling.firstIndex(where: { $0 != nil }), let met = read.sling[into],
                      // (it whips round once it is past the nearest)
                      read.sling[into...].contains(where: { $0 == nil }) else { continue }
                return (t, met)
            }
        }
        return nil
    }

    /// A throw straight ahead of the builder that converts `planet`, without a nudge: by the
    /// shape of the orbit that touches its track, and then flown, as `findSling`.
    /// The first that does, within `Proof.arrivalSeconds`.
    func findArrival(at planet: CyclerSystem.Planet) -> CyclerSystem.Proof.Throw? {
        let system = state.system, mu = system.starMass, r = system.home.orbitRadius, dt = world.config.dt, now = Double(world.step) * dt
        let speed = (mu / r).squareRoot(), rail = planet.rail, touch = Cycler.builderRadius + planet.drawnRadius
        let closing = system.home.rail.angularSpeed - rail.angularSpeed
        for lap in 0..<8 {
            // Out to its track, a little beyond or short of it, and a little before or after it is there.
            for (beyond, late) in [(0.0, 0.0), (0.5, 0), (-0.5, 0), (0, 0.5), (0, -0.5), (1.5, 0), (1.5, 0.7), (1.5, -0.7)] {
                let far = rail.radius + beyond * touch, a = (r + far) / 2, dv = (mu * (2 / r - 1 / a)).squareRoot() - speed
                guard dv > 0, dv <= state.config.maxLaunchDv else { continue }
                let half = Double.pi * (a * a * a / mu).squareRoot()
                let ahead = (rail.phase + rail.angularSpeed * (now + half)) - (system.home.rail.phase + system.home.rail.angularSpeed * now) - .pi
                var wait = (ahead / closing).truncatingRemainder(dividingBy: 2 * .pi / closing)
                if wait < 0.2 { wait += 2 * .pi / closing }
                wait += Double(lap) * 2 * .pi / closing + late * touch / (rail.angularSpeed * rail.radius)
                guard wait >= Double(Cycler.lead) * dt, wait + half + 5 <= CyclerSystem.Proof.arrivalSeconds else { continue }
                let t = CyclerSystem.Proof.Throw(angle: 0, dv: dv, step: world.step + CyclerRules.steps(wait, dt))
                guard var road = predictor(launch: launch(t, .builder), atStep: t.step),
                      (try? road.run(toStep: t.step + CyclerRules.steps(half + 5, dt))) != nil, road.path.converts == planet.id else { continue }
                return t
            }
        }
        return nil
    }

    /// Plays a copy as simply as can be: the same throw whenever there is a probe for it.
    func secondsToFirstStage(throwing t: CyclerSystem.Proof.Throw) -> Double? {
        var game = self
        let dt = world.config.dt, last = world.step + CyclerRules.steps(CyclerSystem.Proof.mostStageSeconds, dt)
        while game.world.step < last {
            if game.state.slotsReady > 0, game.pending.isEmpty {
                let step = game.world.step + 60
                try? game.commit(.launch(game.launch(.init(angle: t.angle, dv: t.dv, step: step))), atStep: step)
            }
            game.advance(steps: 30)
            _ = game.takeEvents()
            if game.state.stage > 0 { return Double(game.world.step) * dt }
        }
        return nil
    }
}
