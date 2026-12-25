import Foundation
import SlingCore

/// Version 2 of the save format (0027): the system the game is played in is in
/// it, and a probe has a pass for each planet of that.
///
/// **Never change what is in the JSON**, nor of the types of version 1 that it
/// is made of: see `SaveV1`. A version 1 game becomes one of these on its way
/// in (`SaveV1.upgraded`), and one of these a version 3 game (`upgraded`), and so on to
/// the version that makes the live types. No build writes this one any more.
///
/// Version 3 has this one's `System`, whose ways from and to the live type are below.
struct SaveV2: SaveForm {
    static let version = 2

    typealias World = SaveV1.World
    typealias Settings = SaveV1.Settings
    typealias Rock = SaveV1.Rock
    typealias Pass = SaveV1.Pass
    typealias Station = SaveV1.Station
    typealias Seed = SaveV1.Seed
    typealias Action = SaveV1.Action
    typealias App = SaveV1.App

    struct Planet: Codable {
        var id: Int
        var name: String
        var mass, radius, drawnRadius: SaveBits
        /// Red, green and blue, 0...255.
        var color: [Int]
        var bands, ring: Bool
        /// Of its rail, round the star.
        var trackRadius, angularSpeed, phase: SaveBits
    }

    struct Belt: Codable {
        var inner, width: SaveBits
        var count: Int
        var grade, ore, clump, wave, size, sizeSpread: SaveBits
    }

    struct Trojans: Codable {
        var planet, count: Int
        var grade, ore: SaveBits
    }

    /// The whole of it, and not only its seed: a later build may make another system of that.
    struct System: Codable {
        /// Sixteen hex digits; nil: the classic one.
        var seed: String?
        var starMass, starRadius: SaveBits
        /// Home first.
        var planets: [Planet]
        var belts: [Belt]
        var trojans: [Trojans]
        var rockSeed: Int
        var cometSeed: Int
        var cometNearest, cometSpread, extent, across: SaveBits
    }

    struct Probe: Codable {
        var id, born: Int
        var heavy: Bool
        /// "relay" or "gate"; nil for a probe.
        var seed: String?
        var cargo, worth, fuel: SaveBits
        var streak: Int
        var gave: SaveBits
        var overdriveEnd: Int
        var brought: SaveBits
        /// One for each planet but home, in the system's order.
        var passes: [Pass]
        /// Slots of the gates it is inside, ascending.
        var insideGates: [Int]
    }

    struct Rules: Codable {
        var rocks: [Rock]
        var probes: [Probe]
        var slots: Int
        var cooling: [Int]
        var nextID: Int
        var banked, goal, total: SaveBits
        var stage: Int
        var cometNumber: Int
        var cometOre: [SaveBits]
        var stations: [Station]
        var returningSeeds: [Seed]
        var flowSecond: Int
        var flowBuckets: [SaveBits]
        var flowRate, flowPeak: SaveBits
    }

    var system: System
    var world: World
    var config: Settings
    var rules: Rules
    var asked: [Action]
    var app: App
}

// MARK: - To version 3

extension SaveV2 {
    /// The same game, before there was a builder: no planet has been converted.
    var upgraded: SaveV3 {
        let probes = rules.probes.map { p in
            SaveV3.Probe(id: p.id, born: p.born, heavy: p.heavy, seed: p.seed, builder: false, cargo: p.cargo, worth: p.worth, fuel: p.fuel, streak: p.streak,
                         gave: p.gave, overdriveEnd: p.overdriveEnd, brought: p.brought, passes: p.passes, insideGates: p.insideGates)
        }
        let r = rules
        return SaveV3(system: system, world: world, config: config,
                      rules: .init(rocks: r.rocks, probes: probes, slots: r.slots, cooling: r.cooling, nextID: r.nextID, banked: r.banked, goal: r.goal,
                                   total: r.total, stage: r.stage, cometNumber: r.cometNumber, cometOre: r.cometOre, stations: r.stations,
                                   returningSeeds: r.returningSeeds, flowSecond: r.flowSecond, flowBuckets: r.flowBuckets, flowRate: r.flowRate, flowPeak: r.flowPeak,
                                   rings: [], builderBack: nil, finished: nil),
                      asked: asked.map(SaveV3.Action.init), app: app)
    }
}

// MARK: - From the live types

extension SaveV2.System {
    init(_ s: CyclerSystem) {
        seed = s.seed.map(SaveBits.hex)
        (starMass, starRadius) = (SaveBits(s.starMass), SaveBits(s.starRadius))
        planets = s.planets.map { p in
            .init(id: p.id.rawValue, name: p.name, mass: SaveBits(p.mass), radius: SaveBits(p.radius), drawnRadius: SaveBits(p.drawnRadius),
                  color: [Int(p.color.x), Int(p.color.y), Int(p.color.z)], bands: p.hasBands, ring: p.hasRing,
                  trackRadius: SaveBits(p.rail.radius), angularSpeed: SaveBits(p.rail.angularSpeed), phase: SaveBits(p.rail.phase))
        }
        belts = s.belts.map { b in
            .init(inner: SaveBits(b.inner), width: SaveBits(b.width), count: b.count, grade: SaveBits(b.grade), ore: SaveBits(b.ore),
                  clump: SaveBits(b.clump), wave: SaveBits(b.wave), size: SaveBits(b.size), sizeSpread: SaveBits(b.sizeSpread))
        }
        trojans = s.trojans.map { .init(planet: $0.planet.rawValue, count: $0.count, grade: SaveBits($0.grade), ore: SaveBits($0.ore)) }
        (rockSeed, cometSeed) = (s.rockSeed, s.comets.seed)
        (cometNearest, cometSpread) = (SaveBits(s.comets.nearest), SaveBits(s.comets.spread))
        (extent, across) = (SaveBits(s.extent), SaveBits(s.across))
    }
}

// MARK: - To the live types
// (what is refused, and why no more than that: see `Sound`)

extension SaveV2.System {
    func live() throws(CyclerSaveError) -> CyclerSystem {
        // (The picture has a texture for each planet and belt, and the bigger ones reach the edge.)
        let length = 1.0...1e4
        var worlds: [CyclerSystem.Planet] = []
        try Sound.check((2...CyclerSystem.mostPlanets).contains(planets.count), "\(planets.count) planets")
        for p in planets {
            // (home is home, and the rest are told from it, from each other and from a probe)
            try Sound.check(p.id == Cycler.tide.rawValue + worlds.count, "planet \(p.id)")
            try Sound.check(p.color.count == 3 && p.color.allSatisfy((0...255).contains), "colour of \(p.id)")
            try Sound.check(p.name.count <= 100, "a name of \(p.name.count) letters")
            worlds.append(.init(
                id: BodyID(p.id), name: p.name, mass: try Sound.real(p.mass, "mass of \(p.id)", in: 0...1e9),
                radius: try Sound.real(p.radius, "radius of \(p.id)", in: 0...1e3), drawnRadius: try Sound.real(p.drawnRadius, "size of \(p.id)", in: 0.1...1e3),
                color: SIMD3(UInt8(p.color[0]), UInt8(p.color[1]), UInt8(p.color[2])), hasBands: p.bands, hasRing: p.ring,
                rail: Rail(host: Cycler.star, radius: try Sound.real(p.trackRadius, "track of \(p.id)", in: length),
                           angularSpeed: try Sound.real(p.angularSpeed, "pace of \(p.id)", within: 1e3), phase: try Sound.real(p.phase, "phase of \(p.id)", within: 1e9))))
        }
        try Sound.few(belts, "belts", atMost: 10)
        try Sound.few(trojans, "groups of trojans", atMost: 10)
        var bands: [CyclerSystem.Belt] = [], groups: [CyclerSystem.Trojans] = []
        for b in belts {
            try Sound.check((0...1000).contains(b.count), "\(b.count) rocks in a belt")
            bands.append(.init(inner: try Sound.real(b.inner, "a belt's edge", in: length), width: try Sound.real(b.width, "a belt's width", in: 0...1e4),
                               count: b.count, grade: try Sound.real(b.grade, "a belt's grade", in: 0...1e3), ore: try Sound.real(b.ore, "a belt's ore", in: 1e-3...1e6),
                               clump: try Sound.real(b.clump, "a belt's clumps", within: 1e3), wave: try Sound.real(b.wave, "a belt's waves", within: 1e3),
                               size: try Sound.real(b.size, "a belt's stones", in: 0...100), sizeSpread: try Sound.real(b.sizeSpread, "a belt's stones", in: 0...100)))
        }
        for t in trojans {
            try Sound.check((0...1000).contains(t.count), "\(t.count) trojans")
            groups.append(.init(planet: BodyID(t.planet), count: t.count, grade: try Sound.real(t.grade, "a trojan's grade", in: 0...1e3),
                                ore: try Sound.real(t.ore, "a trojan's ore", in: 1e-3...1e6)))
        }
        var number: UInt64?
        if let seed {
            guard seed.utf8.count == 16, let bits = UInt64(seed, radix: 16) else { throw .invalid("seed \(seed)") }
            number = bits
        }
        return CyclerSystem(
            seed: number, starMass: try Sound.real(starMass, "the star's mass", in: 1...1e9), starRadius: try Sound.real(starRadius, "the star's radius", in: 0.1...1e3),
            planets: worlds, belts: bands, trojans: groups, rockSeed: rockSeed,
            comets: .init(seed: cometSeed, nearest: try Sound.real(cometNearest, "comets", in: length), spread: try Sound.real(cometSpread, "comets", in: 0...1e4)),
            extent: try Sound.real(extent, "the edge", in: 10...1e4), across: try Sound.real(across, "the opening view", in: 10...1e4))
    }
}
