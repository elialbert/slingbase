import CyclerCore
import SlingCore

/// A probe's rank, from all it has ever brought home: the chevrons on its pill.
enum CyclerRank {
    /// What it takes for one, two and three. Against played games, a probe on a
    /// good loop has its first in one or two deliveries, few get two, and three
    /// is rare before the builder.
    static let marks: [Double] = [150, 600, 2000]
    /// A new chevron eases in, with a glint, over this many seconds.
    static let ease = 0.3

    static func of(_ brought: Double) -> Int { marks.count { brought >= $0 } }

    /// For VoiceOver.
    static func words(_ brought: Double) -> String {
        ["no rank yet", "one chevron", "two chevrons", "three chevrons"][of(brought)]
    }
}

/// How far each chevron has come in, for the probe whose pill is up. One
/// gained while the pill is up eases in; those a probe already had are just there.
struct CyclerRankLight {
    private var id: BodyID?
    private var rank = 0, old = 0
    private var since = 0.0

    /// `rising`: how far in the chevrons from `old` up are, 0...1.
    mutating func frame(_ id: BodyID, rank new: Int, time: Double, reducesMotion: Bool) -> (old: Int, rising: Double) {
        if id != self.id {
            (self.id, rank, old, since) = (id, new, new, -.infinity)
        } else if new != rank {
            (old, rank, since) = (min(rank, new), new, time)
        }
        return (old, reducesMotion ? 1 : max(0, min(1, (time - since) / CyclerRank.ease)))
    }
}
