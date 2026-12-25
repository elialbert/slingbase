#if DEBUG
import SlingCore

// For the app's demos and tests: the endgame is hours into a game, and nothing here is in a release.

extension CyclerSession {
    /// A new game as if it had already come to `stage`, with rings of its first planets but home
    /// begun and built this far (0...1), and home's too if there is one more than those.
    public init(config: CyclerConfig = CyclerConfig(), system: CyclerSystem = .classic, stage: Int, rings: [Double] = []) {
        self.init(config: config, system: system)
        state.stage = min(max(stage, rings.isEmpty ? 0 : Cycler.builderStage), Cycler.stages.count)
        guard state.stage > 0 else { return }
        state.total = Cycler.stages[state.stage - 1].total * config.stageScale
        for (planet, part) in zip(Array(system.slingers) + [system.home], rings) {
            // (home's begins when the rest are closed, and closed it would be the end)
            let isHome = planet.id == system.home.id
            guard !isHome || state.isHomeDue else { return }
            var ring = Ring(planet, born: 0)
            ring.built = max(ring.built, ring.length * min(part, isHome ? 0.999 : 1))
            state.rings.append(ring)
        }
        // (as the rules would have it: they are never without)
        if state.isHomeDue { state.rings.append(Ring(system.home, born: 0)) }
    }

    /// A launch of the builder that converts `planet` with no nudge, and the step it is to leave at. Nil if none is found soon.
    public func arrival(at planet: BodyID) -> (launch: Launch, step: Int)? {
        guard let planet = state.system.planet(planet), let way = findArrival(at: planet) else { return nil }
        return (launch(way, .builder), way.step)
    }
}
#endif
