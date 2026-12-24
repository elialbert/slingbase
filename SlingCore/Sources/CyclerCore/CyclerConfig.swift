/// The numbers of cycler that a player's build might tune, with the web
/// panel's defaults (`cyclerConfig()` in web/src/game/cycler.ts). What doesn't
/// vary between games is in `Cycler`.
public struct CyclerConfig: Equatable, Sendable {
    public enum Renewal: String, Equatable, Sendable {
        /// Rocks left alone for `Cycler.regenAfter` grow back `regenRate` ore a second.
        case slowRegen = "slow-regen"
        /// They never do.
        case finite
    }

    // MARK: Skimming

    /// How far a rock's skim halo reaches, game units.
    public var skimRadius = 24.0
    /// Ore a second at the centre of a halo, at a matched speed.
    public var skimRate = 18.0
    /// How quickly relative speed takes from skimming, u/s: the flow falls
    /// from full at a fifth of this to a quarter at about this.
    public var skimPace = 45.0
    /// Most ore a light probe holds.
    public var cargoCap = 40.0

    // MARK: Home

    /// Tide's aura: beaming and recharging happen inside it.
    public var deliveryRadius = 50.0
    /// Ore a second beamed home inside the aura.
    public var beamRate = 45.0
    /// Nudge Δv a second regained inside the aura.
    public var rechargeRate = 18.0

    // MARK: The hand

    /// Nudge Δv a probe holds.
    public var probeTank = 20.0
    /// Fastest launch, as speed left once clear of Tide. The hand's limit: the rules don't clamp.
    public var maxLaunchDv = 14.0
    /// Biggest single nudge. The hand's limit: the rules don't clamp.
    public var maxNudgeDv = 10.0
    /// Clock rate while a finger is down on a launch.
    public var aimTimeScale = 0.2
    /// Clock rate while a finger is down on a nudge.
    public var nudgeTimeScale = 0.15
    /// How far ahead a preview looks, game seconds.
    public var previewSec = 90.0
    /// Clock rate with no finger down.
    public var speed = 1.0
    /// Pull back like a slingshot (true) or drag where you want to go.
    public var slingshotDrag = true

    // MARK: Slots

    /// Probe slots lit at the start.
    public var startProbes = 3
    /// Most slots there can be.
    public var maxProbes = 10
    /// Worth that lights the first extra slot.
    public var slotGoal = 70.0
    /// How many times more each next slot takes.
    public var slotGrow = 1.35

    // MARK: Rocks and slingshots

    /// Nudge Δv from a slingshot at any planet but home.
    public var slingshotCharge = 2.0
    /// Whether rocks grow back.
    public var renewal = Renewal.slowRegen
    /// Ore a second a rock left alone grows back.
    public var regenRate = 0.15
    /// After a slingshot, skimming is `overdriveBoost` times faster for this long, s.
    public var overdriveSec = 15.0
    /// How many times faster an overdriven probe skims.
    public var overdriveBoost = 2.0

    // MARK: Comets

    /// Whether comets pass through at all.
    public var comets = true
    /// About how far apart they come, s.
    public var cometEvery = 62.0
    /// About when the first one comes, s.
    public var cometFirst = 38.0

    // MARK: Attunement and stages

    /// Deliveries in a row, with no nudge between, that attune a probe.
    public var attuneAfter = 3
    /// How many times further an attuned probe skims.
    public var attuneReach = 1.2
    /// A nudge this small (Δv) leaves an attunement alone: enough to lean into a comet's tail.
    public var gentleNudge = 2.5
    /// Scales what Tide must bank for each stage (`Cycler.stages`); 0: no stages.
    public var stageScale = 1.0

    // MARK: Seeds and stations

    /// Nudge Δv a seed holds: more than a probe's, to shape an orbit worth unfolding on.
    public var seedTank = 30.0
    /// How far a relay station takes ore and recharges from.
    public var relayRadius = 40.0
    /// How near a sling gate counts as through it.
    public var gateRadius = 22.0
    /// The push a sling gate gives, u/s.
    public var gateDv = 5.0
    /// A seed unfolded this near a planet's L4 or L5 settles onto it.
    public var snapRadius = 36.0

    public init() {}
}
