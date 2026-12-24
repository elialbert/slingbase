import SlingCore

/// Ore a second a probe takes from something at `distance` going past at
/// `relativeSpeed`: more the nearer and the slower. Matched speeds take four
/// times a fast crossing's.
public func skimFlow(_ c: CyclerConfig, distance: Double, relativeSpeed: Double, reach: Double) -> Double {
    guard distance < reach else { return 0 }
    return c.skimRate * (1 - distance / reach) * min(1, max(0.25, 1.2 - relativeSpeed / c.skimPace))
}

/// What is in a hold.
struct Hold {
    var cargo: Double
    var worth: Double
    let capacity: Double

    /// Does it take ore of this grade? Always while there is room. Full, only
    /// richer ore than it holds on average: that much of what it had is thrown
    /// out for it, so a full probe still gains from a rich rock or a comet.
    func takes(grade: Double) -> Bool { cargo < capacity || grade > worth / cargo + 1e-9 }

    /// Puts ore in: into the room there is, and for the rest in place of as much of what it held.
    mutating func stow(_ ore: Double, grade: Double) {
        let fresh = min(ore, max(0, capacity - cargo))
        if ore > fresh, cargo > 0 { worth -= (ore - fresh) * (worth / cargo) }
        cargo += fresh
        worth += ore * grade
    }
}
