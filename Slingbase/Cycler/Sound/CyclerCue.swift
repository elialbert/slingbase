import CyclerCore
import SlingCore

/// One thing to be heard (and felt): the voices of web/src/app/toysound.ts.
enum CyclerCue: Equatable, Sendable {
    /// Ore off a rock; richer rings higher.
    case skim(grade: Double)
    /// A comet's dust.
    case surf
    case comet
    /// Cargo arriving. `worth` 0...1; `rich`: from an attuned probe; `far`: at
    /// a relay; `flow` 0...1. One chord a pass, which `probe` and `step` tell.
    case home(probe: BodyID, step: Int, worth: Double, rich: Bool, far: Bool, flow: Double)
    case slingshot(closeness: Double)
    /// A launch (and, from 0020, a nudge): `push` 0...1.
    case fling(push: Double)
    case deploy(gate: Bool, snapped: Bool)
    /// Retired, or a station folded up.
    case dissolve
    case gate
    case chip(on: Bool)
    case attune
    case detune
    case stage(Int)
    case thud
    case slot
    /// Gone over the edge: the web says nothing.
    case escaped

    // The endgame (0030).
    case builderReady
    case builderLaunch
    /// The builder has arrived, and the planet unfolds.
    case unfoldPlanet
    case ringClosed
    case homeRing
    /// Home's ring closing: the ending, which follows, has its own.
    case finished
    // The ending's beats, told by the scene and not by a rules event.
    case endingRise, endingFall, wink, endingGrow
    /// The end of the Reduce Motion ending: silence, with no wink.
    case endingQuiet

    /// Everything stops at this one, and stays stopped until the next game.
    var silences: Bool { self == .wink || self == .endingQuiet }

    // Not rules events: the hand's. A gate turned; a button that wouldn't;
    // (and `chip`, above, for a choice made on Tide's pill).
    case turn
    case deny
    case detent
    case resonance(beads: Int)

    /// What an event sounds like: always exactly one cue. Only reads the game,
    /// as it stands after the frame's steps.
    init(_ event: CyclerEvent, state: CyclerState, world: World) {
        switch event {
        case let .skim(_, source, _, grade):
            if case .mote = source { self = .surf } else { self = .skim(grade: grade) }
        case let .deliver(id, _, worth, haven):
            self = .home(probe: id, step: world.step, worth: min(1, worth),
                         rich: state.probe(id)?.isAttuned(state.config) ?? false, far: haven != .tide,
                         flow: min(1, state.flow.rate / Cycler.flowFull))
        case let .slingshot(_, _, closeness): self = .slingshot(closeness: closeness)
        case let .launch(id, load):
            guard load != .builder else {
                self = .builderLaunch
                return
            }
            var push = 0.0
            if let probe = world.body(id), let tide = world.body(Cycler.tide) {
                push = min(1, (probe.velocity - tide.velocity).length / state.config.maxLaunchDv)
            }
            self = .fling(push: push)
        case let .deploy(_, _, seed, snap, _): self = .deploy(gate: seed == .gate, snapped: snap != nil)
        case .reclaim: self = .dissolve
        case .gate: self = .gate
        case .seedReady: self = .chip(on: true)
        case .attune: self = .attune
        case .detune: self = .detune
        case let .stage(n): self = .stage(n)
        case .comet: self = .comet
        case let .lost(_, reason, _, _):
            switch reason {
            case .crash: self = .thud
            case .retired: self = .dissolve
            case .escape: self = .escaped
            }
        case .slot: self = .slot
        case .builderReady: self = .builderReady
        case .convert: self = .unfoldPlanet
        case .ringClosed: self = .ringClosed
        case .homeRing: self = .homeRing
        case .finished: self = .finished
        }
    }
}
