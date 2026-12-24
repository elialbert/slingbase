import Foundation

/// Real time to fixed steps, for cycler: the app's fixed clock (`SimClock`)
/// without a `Timeline` under it, since cycler has no pause, speeds or rewind.
/// What it has instead is a rate that eases, for the slow time under a finger.
struct CyclerClock {
    /// The rate settles to a new one in about this long, s.
    static let ease = 0.12

    /// Game seconds a real second.
    private(set) var rate = 1.0
    /// How far between the last two steps the picture is, 0..<1.
    private(set) var part = 0.0

    /// A frame of `seconds` (already clamped). Gives the whole steps to take
    /// now and the game seconds that passed.
    mutating func advance(seconds: Double, toward want: Double, dt: Double) -> (steps: Int, gameSeconds: Double) {
        rate += (want - rate) * (1 - exp(-seconds / Self.ease))
        let game = seconds * rate
        part += game / dt
        let steps = Int(part)
        part -= Double(steps)
        return (steps, game)
    }
}
