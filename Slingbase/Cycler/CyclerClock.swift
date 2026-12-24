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

    /// The fastest it runs. (A frame's steps are all taken in it.)
    static let fastest = 100.0

    /// A frame of `seconds` (already clamped). Gives the whole steps to take
    /// now and the game seconds that passed.
    mutating func advance(seconds: Double, toward want: Double, dt: Double) -> (steps: Int, gameSeconds: Double) {
        let want = want.isFinite ? min(max(want, 0), Self.fastest) : 1
        rate += (want - rate) * (1 - exp(-seconds / Self.ease))
        let game = seconds * rate
        part += game / dt
        let steps = Int(part)
        part -= Double(steps)
        return (steps, game)
    }
}

extension Int {
    /// `value` to the nearest whole number, for a picture or a few words: kept
    /// within `range`, and its low end for what is no number at all.
    init(showing value: Double, in range: ClosedRange<Int>) {
        self = value >= Double(range.lowerBound) ? value < Double(range.upperBound) ? Int(value.rounded()) : range.upperBound : range.lowerBound
    }
    /// The same, for a number that is read.
    init(showing value: Double) { self.init(showing: value, in: -1_000_000_000_000...1_000_000_000_000) }
}
