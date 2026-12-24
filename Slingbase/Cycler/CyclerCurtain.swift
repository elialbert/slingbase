/// The light over the whole scene: it goes down as the player holds the button
/// that starts over, and up again if they let go; all the way down on a game
/// that is being left, and up on the one that comes after it.
struct CyclerCurtain {
    enum Act { case playing, leaving, arriving }

    /// A game is dark this long after it is given up, and the next one lit this long after that, s.
    static let fall = 0.7, rise = 1.3
    /// How dark it gets while the button is only being held.
    static let held = 0.6

    private(set) var act = Act.playing
    /// 0: nothing in front of the scene; 1: nothing to be seen.
    private(set) var dark = 0.0

    /// Down over a new game.
    static var down: CyclerCurtain {
        var c = CyclerCurtain()
        (c.act, c.dark) = (.arriving, 1)
        return c
    }

    mutating func leave() { act = .leaving }

    /// The game being left isn't, after all: the light comes back from wherever it was.
    mutating func comeBack() { act = .arriving }

    /// `held`: how far the hold has got, 0...1. True once, as the last light goes from a game being left.
    mutating func frame(_ seconds: Double, held: Double) -> Bool {
        switch act {
        case .playing: dark = Self.held * held
        case .leaving:
            guard dark < 1 else { return false }
            dark = min(1, dark + seconds / Self.fall)
            return dark >= 1
        case .arriving:
            dark = max(0, dark - seconds / Self.rise)
            if dark <= 0 { act = .playing }
        }
        return false
    }
}
