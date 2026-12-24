import Foundation
import SlingCore

/// What the active camera wants (0024): while something is picked or aimed, the
/// view that holds it and its road, above the pill. No SpriteKit and no game:
/// it is given a box to hold and the camera as it is, and gives the camera for
/// this frame. Places are in the coordinates of the camera's frame.
///
/// It is a held camera, not a nervous one. Nothing moves while the box is in
/// view and not much smaller than it; then one ease to a fresh fit. Whether the
/// box is in view is asked of the camera it is heading for, so a road that
/// wobbles or shortens on the way there changes nothing.
struct CyclerFraming {
    /// Every number of the active camera.
    enum Tuning {
        /// Points between a fitted box and the edges of the room for it, and how
        /// near the edges it may come before it is fitted again.
        static let fitMargin = 28.0, keepMargin = 10.0
        /// A box smaller than this part of its fit is closed in on.
        static let small = 0.45
        /// It never closes in further than this, points per world unit: a short
        /// road keeps its neighbourhood round it.
        static let closest = 1.4
        /// A box smaller than the view is moved this far in from the edges (part
        /// of the room), and no further.
        static let comfort = 0.2
        /// An ease is all but done after this long, s; with a finger pulling;
        /// and either with Reduce Motion on.
        static let ease = 0.7, pullEase = 1.1, reducedEase = 0.4
        /// With a finger pulling, what it pulls may slide this far, points,
        /// before the view widens more than it has to instead,
        static let slide = 40.0
        /// down to this part of the scale that would do.
        static let extraWide = 0.75
    }

    /// The least box round some points.
    struct Box: Equatable {
        private(set) var low = Vec2(.infinity, .infinity), high = Vec2(-.infinity, -.infinity)

        var isEmpty: Bool { low.x > high.x }

        mutating func add(_ p: Vec2, radius: Double = 0) {
            guard p.x.isFinite, p.y.isFinite else { return }
            low = Vec2(min(low.x, p.x - radius), min(low.y, p.y - radius))
            high = Vec2(max(high.x, p.x + radius), max(high.y, p.y + radius))
        }
    }

    /// The part of the screen a box can be seen in, scene points: inside the safe area, above the pill.
    struct Room: Equatable {
        var low: Vec2, high: Vec2

        init(low: Vec2, high: Vec2) { (self.low, self.high) = (low, high) }

        /// `pillTop`: the y of the pill's upper edge.
        init(width: Double, height: Double, top: Double = 0, left: Double = 0, right: Double = 0, pillTop: Double) {
            low = Vec2(-width / 2 + left, pillTop)
            high = Vec2(width / 2 - right, height / 2 - top)
        }

        func inset(_ dx: Double, _ dy: Double) -> Room {
            Room(low: Vec2(low.x + dx, low.y + dy), high: Vec2(high.x - dx, high.y - dy))
        }
        func inset(_ d: Double) -> Room { inset(d, d) }

        var width: Double { max(1, high.x - low.x) }
        var height: Double { max(1, high.y - low.y) }
    }

    /// What there is to hold this frame.
    struct Subject {
        var box = Box()
        /// Where the thing a finger is pulling is; nil without one. The view then only widens.
        var pulled: Vec2?
        /// False: never nearer than the view is.
        var mayCloseIn = true
    }

    /// The camera is this one's to move, and not the player's.
    private(set) var isActive = false
    /// A launch was let go of with nothing left in hand: its road is fitted once.
    private(set) var isLastLook = false
    /// That road's fit is on its way, and is the last.
    private var isFinishing = false
    private var pick: CyclerThing?
    /// Where the camera is heading. Nil: nowhere.
    private(set) var goal: Camera?
    private var isPulling = false
    /// How fast the middle moves, and the world units in a point grow, a second.
    private var velocity = (middle: Vec2.zero, unit: 0.0)
    private let limits: ClosedRange<Double>

    /// `limits`: of the scale, points per world unit.
    init(limits: ClosedRange<Double>) { self.limits = limits }

    // MARK: Whose camera it is

    /// What is in hand, and whether a pull is out of its dead zone. A new pick
    /// or a pull takes the camera; with neither, it stays where it is.
    mutating func attend(pick now: CyclerThing?, isPulling: Bool) {
        if isPulling || (now != nil && now != pick) { isActive = true }
        if isPulling || now != nil { isLastLook = false }
        pick = now
        if now == nil, !isPulling, !isLastLook { isActive = false }
        if isActive { isFinishing = false }
    }

    /// The player's hand has the camera: until the pick is no longer `pick`, or a pull begins.
    mutating func letGo(pick now: CyclerThing?) {
        pick = now
        (isActive, isLastLook) = (false, false)
        stop()
    }

    /// A pull has launched something. If nothing is in hand after it, its road is fitted, once.
    mutating func launched() {
        guard isActive else { return }
        isLastLook = true
    }

    /// The camera's coordinates are other ones now.
    mutating func stop() {
        goal = nil
        velocity = (.zero, 0)
        isFinishing = false
    }

    // MARK: Fits

    /// The scale at which `box` just fits.
    private func fitting(_ box: Box, _ room: Room) -> Double {
        let inside = room.inset(Tuning.fitMargin), size = box.high - box.low
        let scale = min(inside.width / max(size.x, 1e-9), inside.height / max(size.y, 1e-9))
        return min(max(scale, limits.lowerBound), min(Tuning.closest, limits.upperBound))
    }

    static func holds(_ box: Box, _ camera: Camera, in room: Room) -> Bool {
        let low = camera.worldToScreen(box.low), high = camera.worldToScreen(box.high), slack = 1e-6
        return low.x >= room.low.x - slack && low.y >= room.low.y - slack && high.x <= room.high.x + slack && high.y <= room.high.y + slack
    }

    /// The middle nearest `want` with `box` inside `room` at `scale`; if it is too big for that, in the middle of it.
    private static func middle(nearest want: Vec2, holding box: Box, in room: Room, scale: Double) -> Vec2 {
        func along(_ want: Double, _ low: Double, _ high: Double, _ from: Double, _ to: Double) -> Double {
            let least = high - to / scale, most = low - from / scale
            return least > most ? (least + most) / 2 : min(max(want, least), most)
        }
        return Vec2(along(want.x, box.low.x, box.high.x, room.low.x, room.high.x),
                    along(want.y, box.low.y, box.high.y, room.low.y, room.high.y))
    }

    /// A fresh fit: a big box in the middle, a small one only well clear of the edges.
    func fit(_ box: Box, from camera: Camera, in room: Room, mayCloseIn: Bool = true) -> Camera {
        let fitted = fitting(box, room), scale = mayCloseIn ? fitted : min(camera.scale, fitted)
        let inside = room.inset(Tuning.fitMargin).inset(Tuning.comfort * room.width, Tuning.comfort * room.height)
        return Camera(center: Self.middle(nearest: camera.center, holding: box, in: inside, scale: scale), scale: scale)
    }

    /// Wide enough for `box`, about the thing at `pulled`, which slides as little as may be. Never nearer than `most`.
    func widened(_ box: Box, about pulled: Vec2, from camera: Camera, most: Double, in room: Room) -> Camera {
        let inside = room.inset(Tuning.fitMargin), at = camera.worldToScreen(pulled), least = min(most, fitting(box, room))
        var scale = least
        func side(_ space: Double, _ reach: Double) {
            if reach > 0 { scale = min(scale, max(0, space + Tuning.slide) / reach) }
        }
        side(inside.high.x - at.x, box.high.x - pulled.x)
        side(at.x - inside.low.x, pulled.x - box.low.x)
        side(inside.high.y - at.y, box.high.y - pulled.y)
        side(at.y - inside.low.y, pulled.y - box.low.y)
        scale = min(least, max(scale, least * Tuning.extraWide, limits.lowerBound))
        return Camera(center: Self.middle(nearest: pulled - at * (1 / scale), holding: box, in: inside, scale: scale), scale: scale)
    }

    // MARK: Frames

    /// A frame, `seconds` long. `subject`: nil when there is nothing to go by
    /// (its road isn't worked out yet, a finger has only just landed): it glides
    /// to a stop. Gives the camera, if it moves.
    mutating func frame(_ seconds: Double, _ camera: Camera, subject: Subject?, in room: Room, reducesMotion: Bool = false) -> Camera? {
        let hasPull = subject?.pulled != nil
        if hasPull, !isPulling {
            // (what it was heading for may be nearer, or slide the thing from under the finger)
            goal = nil
            velocity.unit = max(0, velocity.unit)
        }
        isPulling = hasPull
        if isActive ? subject == nil : !isFinishing { goal = nil }
        if isActive, let subject, !subject.box.isEmpty {
            let box = subject.box, at = goal ?? camera, isHeld = Self.holds(box, at, in: room.inset(Tuning.keepMargin))
            if let pulled = subject.pulled {
                if !isHeld { goal = widened(box, about: pulled, from: camera, most: min(at.scale, camera.scale), in: room) }
            } else {
                if !isHeld || (subject.mayCloseIn && at.scale < Tuning.small * fitting(box, room)) {
                    goal = fit(box, from: camera, in: room, mayCloseIn: subject.mayCloseIn)
                }
                if isLastLook { (isLastLook, isActive, isFinishing) = (false, false, goal != nil) }
            }
        }
        return ease(seconds, camera, reducesMotion)
    }

    /// Critically damped, in the middle and in world units a point: the edges
    /// of the view then move as one, and what is in view at both ends of an
    /// ease is in view all the way. A new goal bends it; it never jumps.
    private mutating func ease(_ seconds: Double, _ camera: Camera, _ reducesMotion: Bool) -> Camera? {
        guard goal != nil || velocity.unit != 0 || velocity.middle != .zero, seconds > 0 else { return nil }
        // (5.8: 98% of the way there)
        let rate = 5.8 / (reducesMotion ? Tuning.reducedEase : isPulling ? Tuning.pullEase : Tuning.ease)
        let unit = 1 / camera.scale, range = (1 / limits.upperBound)...(1 / limits.lowerBound)
        // With nowhere to go, to where it would glide to a stop.
        let to = goal?.center ?? camera.center + velocity.middle * (1 / rate)
        let toUnit = min(max(goal.map { 1 / $0.scale } ?? unit + velocity.unit / rate, range.lowerBound), range.upperBound)
        let decay = exp(-rate * seconds)
        let off = camera.center - to, push = velocity.middle + off * rate
        let offUnit = unit - toUnit, pushUnit = velocity.unit + offUnit * rate
        let middle = to + (off + push * seconds) * decay
        let next = min(max(toUnit + (offUnit + pushUnit * seconds) * decay, range.lowerBound), range.upperBound)
        velocity = ((push - (off + push * seconds) * rate) * decay, (pushUnit - (offUnit + pushUnit * seconds) * rate) * decay)
        // There, to a twentieth of a point, and all but still.
        let isThere = (middle - to).length < 0.05 * next && abs(next - toUnit) < 1e-4 * next
        if isThere, velocity.middle.length < next, abs(velocity.unit) < 2e-3 * next {
            stop()
            return Camera(center: to, scale: 1 / toUnit)
        }
        return Camera(center: middle, scale: 1 / next)
    }
}
