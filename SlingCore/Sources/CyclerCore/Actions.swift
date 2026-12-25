import SlingCore

/// A launch from Tide.
public struct Launch: Equatable, Sendable {
    /// Unit vector.
    public var direction: Vec2
    /// Speed left once clear of Tide.
    public var dv: Double
    /// Nil: `CyclerState.defaultLoad` at the step it leaves.
    public var load: Load?

    public init(direction: Vec2, dv: Double, load: Load? = nil) {
        self.direction = direction
        self.dv = dv
        self.load = load
    }

    var isValid: Bool {
        abs(direction.lengthSquared - 1) < 1e-6 && dv.isFinite && dv >= 0
    }
}

/// A push on a probe, a seed or the builder in flight, paid from its fuel.
public struct Nudge: Equatable, Sendable {
    public var probe: BodyID
    /// Its length is what it costs.
    public var deltaV: Vec2
    /// The step its burn is to start at: `Cycler.lead` ahead of when it was
    /// planned. If an earlier nudge of the probe is still burning then, this
    /// one starts as that ends.
    public var startStep: Int

    public init(probe: BodyID, deltaV: Vec2, startStep: Int) {
        self.probe = probe
        self.deltaV = deltaV
        self.startStep = startStep
    }
}

/// Everything a player can do. Each is logged at the step it takes effect
/// before (`CyclerSession.commit`). One that can't be done then (no slot
/// ready, the probe gone, not enough fuel, a launch once the game is finished) does nothing, there and in every replay.
public enum CyclerAction: Equatable, Sendable {
    case launch(Launch)
    /// Logged when it is committed, not when it burns: its fuel is set aside at once.
    case nudge(Nudge)
    /// A probe is let go; a seed or the builder in flight is called home.
    case retire(BodyID)
    /// A seed in flight unfolds where it is.
    case deploy(BodyID)
    /// A station folds up; its seed is back at Tide after a while.
    case reclaim(StationID)
    /// A gate is turned to push `turn` radians round from the way it is going.
    case aimGate(StationID, turn: Double)
}

/// What a probe skims.
public enum SkimSource: Equatable, Sendable {
    /// Index in `CyclerState.rocks`.
    case rock(Int)
    /// Which mote of the comet in the system; 0 is its head.
    case mote(Int)
}

/// Where ore is handed over.
public enum Haven: Equatable, Sendable {
    case tide
    case relay(StationID)
    /// What is built of the ring this planet is the hub of (`CyclerState.rings`).
    case panel(BodyID)
}

public enum LossReason: Equatable, Sendable {
    case crash, escape, retired
}

/// What happened, for light and sound. Not state: nothing in the rules reads them.
public enum CyclerEvent: Equatable, Sendable {
    /// `amount`: ore over `Cycler.eventEvery` steps, at the present rate.
    case skim(probe: BodyID, source: SkimSource, amount: Double, grade: Double)
    /// `amount` and `worth` are this step's.
    case deliver(probe: BodyID, amount: Double, worth: Double, at: Haven)
    /// `closeness`: 0 at the edge of the planet's zone, 1 at its middle.
    case slingshot(probe: BodyID, planet: BodyID, closeness: Double)
    case launch(probe: BodyID, load: Load)
    /// `position`: where the seed was.
    case deploy(probe: BodyID, station: StationID, seed: SeedKind, snap: LagrangePoint?, position: Vec2)
    case reclaim(station: StationID, seed: SeedKind, position: Vec2)
    /// A gate pushed a probe.
    case gate(probe: BodyID, station: StationID)
    /// A seed is back at Tide.
    case seedReady(SeedKind)
    case attune(probe: BodyID)
    /// A nudge undid an attunement.
    case detune(probe: BodyID)
    case stage(Int)
    /// Comet number `n` has come.
    case comet(Int)
    case lost(probe: BodyID, reason: LossReason, position: Vec2, velocity: Vec2)
    /// There are now this many slots.
    case slot(Int)
    /// The builder is back at Tide. (The first comes with its stage, and only that is told.)
    case builderReady
    /// The builder has touched `planet` and is gone. `position`: where it was.
    case convert(probe: BodyID, planet: BodyID, position: Vec2)
    /// This planet's ring is all the way round.
    case ringClosed(BodyID)
    /// Every other ring is closed, and Tide's own has begun.
    case homeRing
    /// Tide's ring is closed, and with it the game is finished: the last event of its step.
    case finished
}
