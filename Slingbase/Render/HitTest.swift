import SlingCore

/// Screen-space hit testing for tap selection.
enum HitTest {
    /// A candidate on screen: its id, screen position and drawn radius (points).
    struct Target: Sendable {
        let id: BodyID
        let position: Vec2
        let radius: Double
    }

    /// Extra reach around a drawn object, in points. Generous: a fingertip is
    /// ~44 pt across and small objects are a few points wide.
    static let slop = 22.0

    /// The target whose edge is nearest `point`, if it is within `slop` of
    /// that edge. Ties (overlapping objects) go to the smaller object, so a
    /// ship or moon in front of its planet stays selectable.
    static func pick(_ point: Vec2, among targets: [Target], slop: Double = slop) -> BodyID? {
        var best: (id: BodyID, gap: Double, radius: Double)?
        for t in targets {
            let gap = max(0, (t.position - point).length - t.radius)
            guard gap <= slop else { continue }
            if let b = best {
                if gap < b.gap || (gap == b.gap && t.radius < b.radius) { best = (t.id, gap, t.radius) }
            } else {
                best = (t.id, gap, t.radius)
            }
        }
        return best?.id
    }
}
