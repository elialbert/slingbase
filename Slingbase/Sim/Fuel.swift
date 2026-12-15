import Foundation
import SlingCore

/// Per-ship Δv budget (ticket 0014). This is a game rule, so it lives above
/// SlingCore (AGENTS.md): the engine's step knows nothing of fuel. Remaining
/// Δv is a pure function of the committed input log (`Timeline.fuelRemaining`),
/// so rewind, undo and abandoning a future recompute it exactly and no extra
/// snapshot state exists. Every tuning constant for fuel lives here.
enum FuelTuning {
    /// Δv every ship starts with, in game units per game second. An
    /// inner-orbit-to-Atlas transfer burn is ≈ 6.3 (`ThrustTuning`), so 20
    /// pays for about three of them. One burn can ask for at most
    /// `ThrustMapping.maxDeltaV` (24), so a fresh ship can't spend it all in
    /// one drag, but nearly.
    static let budget = 20.0

    /// Slack for floating-point sums when comparing a request with what is
    /// left (a clamped drag must always be accepted at commit).
    static let epsilon = 1e-9

    /// Δv below which a ship counts as out of fuel.
    static let empty = 1e-6

    /// The Δv a ship starts with.
    static func budget(for ship: BodyID) -> Double { budget }

    /// `deltaV` scaled down (never up) to at most `remaining` long. Zero when
    /// nothing is left.
    static func clamp(_ deltaV: Vec2, toRemaining remaining: Double) -> Vec2 {
        guard remaining > empty else { return .zero }
        let length = deltaV.length
        guard length.isFinite, length > remaining else { return deltaV }
        return deltaV * (remaining / length)
    }
}

/// Why a commit was refused for lack of fuel.
enum FuelError: Error, Equatable {
    /// The burn asks for more than `remaining`.
    case insufficient(BodyID, requested: Double, remaining: Double)
}

/// What the gauge shows for one ship: what is left, and while aiming what the
/// burn will spend.
struct FuelReadout: Equatable {
    var budget: Double
    /// Left after every committed (including pending) burn.
    var remaining: Double
    /// What the aimed burn spends (clamped to `remaining`); 0 when not aiming.
    var spend = 0.0
    /// What the finger asked for before clamping; 0 when not aiming.
    var wanted = 0.0

    var isEmpty: Bool { remaining <= FuelTuning.empty }
    /// The drag asks for more than is left.
    var isClamped: Bool { wanted > remaining + FuelTuning.epsilon }
    /// Fractions of the budget (0…1).
    var remainingFraction: Double { budget > 0 ? min(max(remaining / budget, 0), 1) : 0 }
    var afterFraction: Double { budget > 0 ? min(max((remaining - spend) / budget, 0), 1) : 0 }

    /// The gauge in words, for VoiceOver: what is left, and while `aiming`
    /// what this burn spends, whether it is clamped, or that nothing is left.
    func spoken(aiming: Bool) -> String {
        let left = String(format: "%.1f of %.1f delta v left", remaining, budget)
        guard aiming else { return isEmpty ? "No delta v left" : left }
        if isEmpty { return "No delta v left, this ship can't burn" }
        let spent = String(format: "%.1f", spend)
        if isClamped { return "Burn clamped to all remaining delta v, \(spent). \(left)" }
        return "Burn spends \(spent) delta v. \(left)"
    }
}

extension Timeline {
    /// The log a commit made now would build on: everything logged, unless
    /// the world was rewound, when the abandoned future (inputs at or after
    /// the current step) is dropped by the commit and so isn't counted.
    private var committedInputs: [Impulse] {
        world.step >= horizon ? inputs : inputs.filter { $0.atStep < world.step }
    }

    /// Δv `ship` has spent or reserved: the full Δv of every burn in the
    /// committed log (reserved at commit, so a pending or running burn counts
    /// in full and a crash refunds nothing), plus what history older than the
    /// kept window already spent.
    func fuelSpent(for ship: BodyID) -> Double {
        var spent = retiredFuelSpent[ship] ?? 0
        for input in committedInputs where input.shipID == ship { spent += input.deltaV.length }
        return spent
    }

    /// Δv `ship` can still commit (never negative).
    func fuelRemaining(for ship: BodyID) -> Double {
        max(0, FuelTuning.budget(for: ship) - fuelSpent(for: ship))
    }

    /// The gauge's numbers; `aiming` is the drag's raw (unclamped) Δv.
    func fuelReadout(for ship: BodyID, aiming raw: Vec2? = nil) -> FuelReadout {
        let remaining = fuelRemaining(for: ship)
        var readout = FuelReadout(budget: FuelTuning.budget(for: ship), remaining: remaining)
        if let raw {
            readout.wanted = raw.length.isFinite ? raw.length : 0
            readout.spend = FuelTuning.clamp(raw, toRemaining: remaining).length
        }
        return readout
    }
}
